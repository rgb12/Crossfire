ExperienceManager = {}
do
    ExperienceManager.EventHandler = {}

    ---@class UserData
    ---@field name string
    ---@field id number
    ---@field xp number
    ---@field missions_completed number
    ---@field tokens number
    ---@field rank string
    ---@field unclaimed_tokens number
    ---@field unclaimed_xp number
    ---@field stats table|nil
    ---@field ucid string|nil

    --- UCID in multiplayer, player name in single player
    ---@type table<string, UserData>
    ExperienceManager.user_data = {}

    ExperienceManager.airbone_users = {}

    -- [unit_name] = { name = player_name, key = user_key }, resolved on birth
    ExperienceManager.unit_keys = {}

    ---@param unit Unit
    ---@return string|nil
    local function safeUnitName(unit)
        if not unit or not unit.getName then return nil end
        local ok, name = pcall(unit.getName, unit)
        if ok and type(name) == "string" then return name end
        return nil
    end

    --- Scans the connected players for the one using this name (names are unique on the server)
    ---@param player_name string
    ---@return string|nil ucid
    local function findUcid(player_name)
        if type(net) ~= "table" or type(net.get_player_list) ~= "function"
        or type(net.get_player_info) ~= "function" then return nil end

        local ok, list = pcall(net.get_player_list)
        if not ok or type(list) ~= "table" then return nil end

        for _, player_id in pairs(list) do
            local ok_name, name = pcall(net.get_player_info, player_id, 'name')
            if ok_name and name == player_name then
                local ok_ucid, ucid = pcall(net.get_player_info, player_id, 'ucid')
                if ok_ucid and type(ucid) == "string" and ucid ~= "" then return ucid end
                return nil
            end
        end
        return nil
    end

    --- Moves a record saved under the player name (old saves) to the UCID key, once.
    --- Records that already belong to a UCID are never taken over.
    ---@param store table|nil
    ---@param key string ucid
    ---@param player_name string
    local function adoptLegacyRecord(store, key, player_name)
        if type(store) ~= "table" or key == player_name or store[key] ~= nil then return end
        local legacy = store[player_name]
        if type(legacy) ~= "table" or legacy.ucid ~= nil then return end
        store[player_name] = nil
        legacy.ucid = key
        store[key] = legacy
        MissionLogger:info("USER: moved saved data of " .. player_name .. " to their player ID")
    end

    --- Returns the key player data is stored under: the UCID in multiplayer, the name otherwise.
    --- The key is resolved once per unit (on birth) and cached, so later lookups are cheap and
    --- still work after the player has disconnected.
    ---@param player_name string
    ---@param unit Unit the player's unit
    ---@param refresh boolean|nil rescan the player list instead of trusting the cache
    ---@return string|nil
    function ExperienceManager.keyForName(player_name, unit, refresh)
        if type(player_name) ~= "string" or player_name == "" or not unit then return nil end
        local unit_name = safeUnitName(unit)
        local cached = unit_name and ExperienceManager.unit_keys[unit_name]
        if cached and cached.name ~= player_name then cached = nil end
        if cached and not refresh then return cached.key end

        local ucid = findUcid(player_name)
        if not ucid then
            -- single player, or the player is no longer listed (disconnected)
            if cached then return cached.key end
            if ExperienceManager.user_data[player_name] then return player_name end
            local match = nil
            for key, user in pairs(ExperienceManager.user_data) do
                if user.name == player_name and (not match or user.xp > ExperienceManager.user_data[match].xp) then
                    match = key
                end
            end
            return match or player_name
        end

        if unit_name then
            ExperienceManager.unit_keys[unit_name] = { name = player_name, key = ucid }
        end
        adoptLegacyRecord(ExperienceManager.user_data, ucid, player_name)
        adoptLegacyRecord(EWRS and EWRS.saved_settings, ucid, player_name)

        local user = ExperienceManager.user_data[ucid]
        if user then user.name = player_name end
        return ucid
    end

    ---@param unit Unit
    ---@param refresh boolean|nil rescan the player list instead of trusting the cache
    ---@return string|nil
    function ExperienceManager.getUserKey(unit, refresh)
        if not unit or not unit.getPlayerName then return nil end
        return ExperienceManager.keyForName(unit:getPlayerName(), unit, refresh)
    end

    ---@type number
    ExperienceManager.xp_multiplier = 1

    ---@param user_airframe string
    ---@return number mult
    local function fetchAirframeMultiplier(user_airframe)
        -- Airframe xp multiplier
        for airframe,mult in pairs(Config.reward_system.airframe_multiplier) do
            if user_airframe == airframe then
                return mult
            end
        end
        return 1.0
    end

    ---@param airtime number (seconds)
    ---@return number bonus
    local function fetchAirtimeBonus(airtime)
        if airtime <= 20*60 then return 0 end
        if airtime < 30*60 then
            return 200
        elseif airtime < 40*60 then
            return 400
        elseif airtime < 50*60 then
            return 600
        elseif airtime < 60*60 then
            return 900
        end
        return 200 * math.floor(airtime/(600))
    end

    ---@param user_key string
    ---@param at_time number
    ---@return number
    function ExperienceManager:getAirtime(user_key, at_time)
        local airborne_user = ExperienceManager.airbone_users[user_key]
        if not airborne_user then return 0 end
        return math.max(0, at_time - (airborne_user.take_off_time or at_time))
    end


    ExperienceManager.session_tick = {}   -- [user_key] = timer.getTime(), of last playtime flush
    ExperienceManager.lost_this_life = {} -- [user_key] = true, once the airframe is counted as lost
    ExperienceManager.session_unit = {}

    --- Creates the stats table if missing (migrates the old {total=, month=, week=, day=} layout)
    ---@param user UserData
    ---@return table stats
    local function ensureStats(user)
        if type(user.stats) ~= "table" then
            user.stats = {}
        elseif type(user.stats.total) == "table" then
            user.stats = user.stats.total
        end
        return user.stats
    end

    ---@param user UserData
    ---@param stat StatTypes
    ---@param amount number|nil
    function ExperienceManager:addStat(user, stat, amount)
        if not user then return end
        local stats = ensureStats(user)
        stats[stat] = (stats[stat] or 0) + (amount or 1)
    end

    --- Adds time spent in slot since the last flush to PLAYTIME
    ---@param user_key string
    ---@param confirmed boolean|nil true when called from an event proving the player was in the unit until now
    --- (the unit may already be gone on crash/death, so the existence check would drop the time)
    function ExperienceManager:flushPlaytime(user_key, confirmed)
        local tick = ExperienceManager.session_tick[user_key]
        local user = ExperienceManager.user_data[user_key]
        if not tick or not user then return end
        local unit = not confirmed and Unit.getByName(ExperienceManager.session_unit[user_key] or "")
        if not confirmed and not (unit and unit:isExist() and unit:getPlayerName() == user.name) then
            ExperienceManager.session_tick[user_key] = nil
            return
        end
        local now = timer.getTime()
        ExperienceManager:addStat(user, StatTypes.PLAYTIME, math.floor(now - tick))
        ExperienceManager.session_tick[user_key] = now
    end

    function ExperienceManager:flushAllPlaytime()
        for user_key, _ in pairs(ExperienceManager.session_tick) do
            ExperienceManager:flushPlaytime(user_key)
        end
    end

    --- Ends the playtime session and counts the airframe as lost (once per life)
    ---@param user_key string
    ---@param stat StatTypes
    local function onPlayerLost(user_key, stat)
        local user = ExperienceManager.user_data[user_key]
        if not user then return end
        ExperienceManager:flushPlaytime(user_key, true)
        ExperienceManager.session_tick[user_key] = nil
        if not ExperienceManager.lost_this_life[user_key] then
            ExperienceManager.lost_this_life[user_key] = true
            ExperienceManager:addStat(user, stat, 1)
        end
    end

    ---@param seconds number
    ---@return string
    local function formatDuration(seconds)
        local h = math.floor(seconds / 3600)
        local m = math.floor((seconds % 3600) / 60)
        return string.format("%dh%02dm", h, m)
    end

    ---@param user UserData
    ---@return string
    function ExperienceManager:formatStats(user)
        ExperienceManager:flushPlaytime(user.ucid or user.name)
        local stats = ensureStats(user)

        local lines = { "< Statistics >", "" }
        for _, stat in ipairs(StatTypesOrder) do
            local v = stats[stat] or 0
            local text = (stat == StatTypes.PLAYTIME) and formatDuration(v) or tostring(v)
            lines[#lines + 1] = stat .. ": " .. text
        end
        return table.concat(lines, "\n")
    end


    ---@param unit Unit
    ---@param landing_time number
    function ExperienceManager:debrief(unit, landing_time)
        local user = ExperienceManager:fetchUser(unit)
        if not user then return end

        local player_name = unit:getPlayerName()
        local user_key = ExperienceManager.getUserKey(unit)
        if not user_key then return end
        local airtime = ExperienceManager:getAirtime(user_key, landing_time)
        local airtime_xp_bonus = fetchAirtimeBonus(airtime)

        -- next takeoff starts a new airtime count
        ExperienceManager.airbone_users[user_key] = nil

        MissionLogger:info("USER: "..player_name .. " landed, time airborne: "..airtime..",    mission XP: "..user.unclaimed_xp .. "     , airtime bonus XP: "..airtime_xp_bonus)

        if user.unclaimed_xp>0 or airtime_xp_bonus>0 then
            local u_id = unit:getID()
            local claimed_xp = (user.unclaimed_xp+airtime_xp_bonus)*ExperienceManager.xp_multiplier

            -- Airframe xp multiplier
            local airframe_mult = fetchAirframeMultiplier(unit:getTypeName())
            claimed_xp = math.floor(claimed_xp * airframe_mult)

            trigger.action.outTextForUnit(u_id, "Post-Flight Debrief: +".. claimed_xp .. " XP",10)
            trigger.action.outSoundForUnit(u_id,"radio click.ogg")
            ExperienceManager:addXP(user, claimed_xp) -- checks for rank up
            user.unclaimed_xp = 0
        end

        local players = coalition.getPlayers(unit:getCoalition())
        if #players == 1 then
            PersistenceManager:saveMissionToFile()
            PersistenceManager:saveUserDataToFile()
        end
    end

    function ExperienceManager.EventHandler:onEvent(event)

        if (event.id == world.event.S_EVENT_BIRTH or event.id == world.event.S_EVENT_PLAYER_ENTER_UNIT)
        and event.initiator and event.initiator.getPlayerName and event.initiator:getPlayerName() then
            ExperienceManager.getUserKey(event.initiator, true)
        end

        if not Config.reward_system.enable then return end

        -- Stats: airframe lost / player left slot
        if (event.id == world.event.S_EVENT_CRASH or event.id == world.event.S_EVENT_DEAD
        or event.id == world.event.S_EVENT_PILOT_DEAD or event.id == world.event.S_EVENT_EJECTION
        or event.id == world.event.S_EVENT_PLAYER_LEAVE_UNIT)
        and event.initiator and event.initiator.getPlayerName and event.initiator:getPlayerName() then
            local user_key = ExperienceManager.getUserKey(event.initiator)
            if not user_key then
                -- no key, nothing to record
            elseif event.id == world.event.S_EVENT_PLAYER_LEAVE_UNIT and not event.initiator:inAir() then
                ExperienceManager:flushPlaytime(user_key, true)
                ExperienceManager.session_tick[user_key] = nil
            elseif event.id == world.event.S_EVENT_PLAYER_LEAVE_UNIT then
                onPlayerLost(user_key, StatTypes.AIR_LEAVES)
            elseif event.id == world.event.S_EVENT_EJECTION then
                onPlayerLost(user_key, StatTypes.EJECTIONS)
            else
                onPlayerLost(user_key, StatTypes.DEATHS)
            end
        end

        if event.id == world.event.S_EVENT_KILL then
            -- Adds XP to the player who made the kill
            local target = event.target
            local initiator = event.initiator
            if target and initiator and initiator.getPlayerName and initiator:getPlayerName()
            and target.getCoalition and initiator:getCoalition() then

                local user = ExperienceManager:fetchUser(initiator)
                if not user then return end
                if not user.id then return end
                -- Checks if target is not friendly
                if target:getCoalition() == initiator:getCoalition() then
                    trigger.action.outTextForUnit(user.id,"Fatricide, hold fire!",10)
                    ExperienceManager:redXP(user,Config.reward_system.xp_lost_per_kill_fatricide)
                    MissionLogger:info("Fratricide committed!: "..user.name)
                    return
                end

                if target:hasAttribute('Planes') then
                    trigger.action.outTextForUnit(user.id,"Aircraft destroyed, +" .. Config.reward_system.xp_per_aircraft_destroyed .. "XP",5)
                    user.unclaimed_xp = user.unclaimed_xp + Config.reward_system.xp_per_aircraft_destroyed
                    ExperienceManager:addStat(user, StatTypes.AIR_KILLS, 1)
                elseif target:hasAttribute('Helicopters') then
                    trigger.action.outTextForUnit(user.id,"Helicopter destroyed, +" .. Config.reward_system.xp_per_helicopter_destroyed .. "XP",5)
                    user.unclaimed_xp = user.unclaimed_xp + Config.reward_system.xp_per_helicopter_destroyed
                    ExperienceManager:addStat(user, StatTypes.AIR_KILLS, 1)
                elseif target:hasAttribute('Infantry') then
                    trigger.action.outTextForUnit(user.id,"Infantry kill, +" .. Config.reward_system.xp_per_infantry_kill .. "XP",5)
                    user.unclaimed_xp = user.unclaimed_xp + Config.reward_system.xp_per_infantry_kill
                    ExperienceManager:addStat(user, StatTypes.GROUND_KILLS, 1)
                elseif (target:hasAttribute('SAM SR') or target:hasAttribute('SAM TR') or target:hasAttribute('IR Guided SAM')) then
                    trigger.action.outTextForUnit(user.id,"SAM unit kill, +" .. Config.reward_system.xp_per_sam_destroyed .. "XP",5)
                    user.unclaimed_xp = user.unclaimed_xp + Config.reward_system.xp_per_sam_destroyed
                    ExperienceManager:addStat(user, StatTypes.AD_KILLS, 1)
                elseif target:hasAttribute('Ships') then
                    trigger.action.outTextForUnit(user.id,"Ship destroyed, +" .. Config.reward_system.xp_per_ship_sunk .. "XP",5)
                    user.unclaimed_xp = user.unclaimed_xp + Config.reward_system.xp_per_ship_sunk
                    ExperienceManager:addStat(user, StatTypes.SHIP_KILLS, 1)
                elseif target:hasAttribute('Ground Units') then
                    trigger.action.outTextForUnit(user.id,"Vehicle destroyed, +" .. Config.reward_system.xp_per_vehicle_destroyed .. "XP",5)
                    user.unclaimed_xp = user.unclaimed_xp + Config.reward_system.xp_per_vehicle_destroyed
                    ExperienceManager:addStat(user, StatTypes.GROUND_KILLS, 1)
                else return end
            end
        elseif event.id == world.event.S_EVENT_TAKEOFF then
            if event.initiator and event.initiator.getPlayerName and event.initiator:getPlayerName() then
                local player_name=event.initiator:getPlayerName()
                local user_key = ExperienceManager.getUserKey(event.initiator)
                if not user_key then return end
                -- keep take off time if the sortie hasnt ended at a friendly base
                if not ExperienceManager.airbone_users[user_key] then
                    ExperienceManager.airbone_users[user_key] = {
                        take_off_time = timer.getTime()
                    }
                end
                ExperienceManager:addStat(ExperienceManager.user_data[user_key], StatTypes.TAKEOFFS, 1)
                MissionLogger:info("USER: "..player_name .. " took off")
            end
        elseif event.id == world.event.S_EVENT_LAND then
            if event.initiator and event.initiator.getPlayerName and event.initiator:getPlayerName() then

                ExperienceManager:addStat(ExperienceManager.user_data[ExperienceManager.getUserKey(event.initiator)], StatTypes.LANDINGS, 1)

                local unit_name = event.initiator:getName()
                local landing_time = timer.getTime()

                -- Carrier/LHA landings: ships aren't zones, use the landing place instead
                local place = event.place
                if place and place.isExist and place:isExist() and place.getDesc
                and place:getDesc().category == Airbase.Category.SHIP then
                    if place:getCoalition() ~= event.initiator:getCoalition() then return end

                    timer.scheduleFunction(function()
                        local unit_check = Unit.getByName(unit_name)
                        if unit_check and unit_check:isExist() and unit_check:getLife() > 0 then
                            if unit_check:inAir() then return end
                            if not place:isExist() or place:getCoalition() ~= unit_check:getCoalition() then return end

                            -- still on deck
                            if mist.utils.get2DDist(unit_check:getPoint(), place:getPoint()) > 250 then return end

                            ExperienceManager:debrief(unit_check, landing_time)
                        end
                    end, {}, timer.getTime() + Config.reward_system.landing_time)
                    return
                end

                -- Helicopter landings at neutral airbases/FARPs are debriefed by the capture flow in EventHandler
                local landed_zone = utils.getZoneOfUnitFromPosition(event.initiator:getPoint())
                if not landed_zone or landed_zone.side ~= event.initiator:getCoalition()
                    or (landed_zone.zone_type ~= ZoneTypes.AIRBASE and landed_zone.zone_type ~= ZoneTypes.FARP and landed_zone.zone_type ~= ZoneTypes.ROADBASE)
                then return end

                timer.scheduleFunction(function()

                    local unit_check = Unit.getByName(unit_name)
                    if unit_check and unit_check:isExist() and unit_check:getLife() > 0 and unit_check.getCoalition then

                        if unit_check:inAir() then return end

                        if not landed_zone:isPointInsideZone(unit_check:getPoint())
                        or landed_zone.side ~= unit_check:getCoalition() then return end

                        ExperienceManager:debrief(unit_check, landing_time)
                    end
                end, {}, timer.getTime() + Config.reward_system.landing_time)


            end
        elseif event.id == world.event.S_EVENT_EJECTION then
            local payout = Config.reward_system.eject_xp_payout or 0
            if payout > 0 and event.initiator and event.initiator.getPlayerName and event.initiator:getPlayerName()
            and event.initiator.getTypeName then
                local player_name = event.initiator:getPlayerName()
                local player_coalition = event.initiator:getCoalition()
                local user_airframe = event.initiator:getTypeName()

                ExperienceManager.airbone_users[ExperienceManager.getUserKey(event.initiator)] = nil -- no landing reward after eject
                local user = ExperienceManager:fetchUser(event.initiator)
                if user and user.unclaimed_xp > 0 then

                    local awarded = math.floor(user.unclaimed_xp * payout * ExperienceManager.xp_multiplier)
                    local airframe_mult = fetchAirframeMultiplier(user_airframe)
                    awarded = math.floor(awarded * airframe_mult)

                    MissionLogger:info("USER: "..player_name.." ejected, awarding "..payout*100 .."% of unclaimed XP: "..awarded)
                    trigger.action.outTextForCoalition(player_coalition, player_name .. " ejected! +" .. awarded .. " XP (" .. math.floor(payout*100) .. "% of XP)", 10)
                    ExperienceManager:addXP(user, awarded)
                    user.unclaimed_xp = 0

                end
            end
        end

    end

    ---@param unit Unit
    function ExperienceManager:addUser(unit)
        if not Config.reward_system.enable then return end
        if not (unit.getPlayerName and unit:getPlayerName()) then return end

        local user_name = unit:getPlayerName()
        local user_key = ExperienceManager.getUserKey(unit, true)
        if not user_key then return end
        local user_id = unit:getID()

        if not ExperienceManager.user_data[user_key] then
            ExperienceManager.user_data[user_key] = {
                name = user_name,
                ucid = (user_key ~= user_name) and user_key or nil,
                id = user_id,
                xp = 0,
                unclaimed_xp = 0,
                missions_completed = 0,
                tokens = 0,
                unclaimed_tokens = 0,
                rank = Config.reward_system.ranks[1].name,
            }
        else
            -- Update runtime ID when player rejoins
            ExperienceManager.user_data[user_key].id = user_id
        end

        -- new spawn starts a new sortie
        ExperienceManager.airbone_users[user_key] = nil

        -- stats: new life, new playtime session
        ExperienceManager:flushPlaytime(user_key)
        ExperienceManager.session_tick[user_key] = timer.getTime()
        ExperienceManager.session_unit[user_key] = unit:getName()
        ExperienceManager.lost_this_life[user_key] = nil
    end

    ---@param unit Unit
    function ExperienceManager:delUser(unit)
        local user_key = ExperienceManager.getUserKey(unit)
        if not user_key then return end
        ExperienceManager.user_data[user_key] = nil
    end

    ---@param unit Unit
    ---@return UserData|nil
    function ExperienceManager:fetchUser(unit)
        if not Config.reward_system.enable then return nil end
        if not unit or not unit.isExist or not unit:isExist() then return nil end
        if not (unit.getPlayerName and unit:getPlayerName()) then return nil end
        return ExperienceManager.user_data[ExperienceManager.getUserKey(unit)]
    end

    ---@param user UserData
    ---@param amount number
    ---@return boolean
    function ExperienceManager:addXP(user, amount)
        if user and user.id then
            user.xp = user.xp + amount
            if amount > 0 then ExperienceManager:addStat(user, StatTypes.XP_GAINED, amount) end
            -- check for rank up
            local new_rank = ExperienceManager:getRankfromXP(user.xp)
            if new_rank ~= user.rank then
                MissionLogger:info(user.rank.. " -> "..new_rank)
                user.rank = new_rank

                trigger.action.outSoundForUnit(user.id,"rank_up.ogg")
                trigger.action.outTextForUnit(user.id,"Rank Up! New Rank: " .. new_rank.."",10)
            end
            MissionLogger:info(amount.. "XP added for " .. user.name)
            return true
        end
        return false
    end

    --- Remove XP from user
    ---@param user UserData
    ---@param amount number
    ---@return boolean
    function ExperienceManager:redXP(user,amount)
        if user then
            user.xp = math.max(user.xp - amount,0)
            -- check for rank down
            local new_rank = ExperienceManager:getRankfromXP(user.xp)
            MissionLogger:info(user.rank.. " -> "..new_rank)
            if new_rank ~= user.rank then
                user.rank = new_rank
            end
            return true
        end
        return false
    end

    ---@param xp number
    ---@return string
    function ExperienceManager:getRankfromXP(xp)
        local rank_name = Config.reward_system.ranks[1].name
        for i = #Config.reward_system.ranks, 1, -1 do
            local rank = Config.reward_system.ranks[i]
            if xp >= rank.xp_required then
                rank_name = rank.name
                break
            end
        end
        return rank_name
    end

    ---@param rank_name string
    ---@return number
    function ExperienceManager:getRequiredXPfromRank(rank_name)
        for i = #Config.reward_system.ranks, 1, -1 do
            local rank = Config.reward_system.ranks[i]
            if rank.name == rank_name then
                return rank.xp_required
            end
        end
        return 0
    end

    --- Called by PersistenceManager to overwrite/merge loaded data
    function ExperienceManager:restoreUserData(data)
        if not Config.reward_system.enable then return end
        if not data then return end
        -- Merge loaded data. We overwrite existing keys (UCID, or player name in old saves/single player).
        local count = 0
        for playerName, userData in pairs(data) do
            ExperienceManager.user_data[playerName] = userData
            ExperienceManager.user_data[playerName].unclaimed_xp = 0
            ExperienceManager.user_data[playerName].unclaimed_tokens = 0
            -- ID will be updated when player joins (addUser)
            ExperienceManager.user_data[playerName].id = nil
            count = count + 1
        end
        MissionLogger:info("User data restored for " .. count .. " users.")
    end

end
