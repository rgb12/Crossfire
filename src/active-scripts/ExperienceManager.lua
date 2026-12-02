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
    ---@field stats table|nil {total={}, month={period=..}, week={period=..}, day={period=..}}, keys = StatTypes

    ---@type UserData[]
    ExperienceManager.user_data = {}

    ExperienceManager.airbone_users = {}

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

    ---@param player_name string
    ---@param at_time number
    ---@return number
    function ExperienceManager:getAirtime(player_name, at_time)
        local airborne_user = ExperienceManager.airbone_users[player_name]
        if not airborne_user then return 0 end
        return math.max(0, at_time - (airborne_user.take_off_time or at_time))
    end


    ExperienceManager.session_tick = {}   -- [player_name] = timer.getTime(), of last playtime flush
    ExperienceManager.lost_this_life = {} -- [player_name] = true, once the airframe is counted as lost
    ExperienceManager.session_unit = {}

    --- Current period indices (UTC), nil when os is sanitized (no real date available)
    ---@return table|nil
    local function currentPeriods()
        if not (os and os.time and os.date) then return nil end
        local day = math.floor(os.time() / 86400)
        local d = os.date("!*t")
        return { day = day, week = math.floor((day + 3) / 7), month = d.year * 12 + d.month }
    end

    --- Creates missing tables and resets month/week/day buckets whose period changed
    ---@param user UserData
    ---@return table|nil periods
    local function rollStats(user)
        user.stats = user.stats or {}
        user.stats.total = user.stats.total or {}
        local periods = currentPeriods()
        if periods then
            for _, period in ipairs({ "month", "week", "day" }) do
                if not user.stats[period] or user.stats[period].period ~= periods[period] then
                    user.stats[period] = { period = periods[period] }
                end
            end
        end
        return periods
    end

    ---@param user UserData
    ---@param stat StatTypes
    ---@param amount number|nil
    function ExperienceManager:addStat(user, stat, amount)
        if not user then return end
        amount = amount or 1
        local buckets = { "total" } -- revert to total if os not available
        if rollStats(user) then buckets = { "total", "month", "week", "day" } end
        for _, b in ipairs(buckets) do
            user.stats[b][stat] = (user.stats[b][stat] or 0) + amount
        end
    end

    --- Adds time spent in slot since the last flush to PLAYTIME
    ---@param player_name string
    ---@param confirmed boolean|nil true when called from an event proving the player was in the unit until now
    --- (the unit may already be gone on crash/death, so the existence check would drop the time)
    function ExperienceManager:flushPlaytime(player_name, confirmed)
        local tick = ExperienceManager.session_tick[player_name]
        local user = ExperienceManager.user_data[player_name]
        if not tick or not user then return end
        local unit = not confirmed and Unit.getByName(ExperienceManager.session_unit[player_name] or "")
        if not confirmed and not (unit and unit:isExist() and unit:getPlayerName() == player_name) then
            ExperienceManager.session_tick[player_name] = nil
            return
        end
        local now = timer.getTime()
        ExperienceManager:addStat(user, StatTypes.PLAYTIME, math.floor(now - tick))
        ExperienceManager.session_tick[player_name] = now
    end

    function ExperienceManager:flushAllPlaytime()
        for player_name, _ in pairs(ExperienceManager.session_tick) do
            ExperienceManager:flushPlaytime(player_name)
        end
    end

    --- Ends the playtime session and counts the airframe as lost (once per life)
    ---@param player_name string
    ---@param stat StatTypes
    local function onPlayerLost(player_name, stat)
        local user = ExperienceManager.user_data[player_name]
        if not user then return end
        ExperienceManager:flushPlaytime(player_name, true)
        ExperienceManager.session_tick[player_name] = nil
        if not ExperienceManager.lost_this_life[player_name] then
            ExperienceManager.lost_this_life[player_name] = true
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
        ExperienceManager:flushPlaytime(user.name)
        local buckets, headers = { "total" }, { "TOTAL" }
        if rollStats(user) then
            buckets, headers = { "total", "month", "week", "day" }, { "TOTAL", "MONTH", "WEEK", "DAY" }
        end

        local lines = { "< Statistics >", "", string.format("%-18s", "") }
        for _, h in ipairs(headers) do lines[3] = lines[3] .. string.format("%10s", h) end

        for _, stat in ipairs(StatTypesOrder) do
            local line = string.format("%-18s", stat)
            for _, b in ipairs(buckets) do
                local v = user.stats[b][stat] or 0
                local text = (stat == StatTypes.PLAYTIME) and formatDuration(v) or tostring(v)
                line = line .. string.format("%10s", text)
            end
            lines[#lines + 1] = line
        end
        return table.concat(lines, "\n")
    end


    ---@param unit Unit
    ---@param landing_time number
    function ExperienceManager:debrief(unit, landing_time)
        local user = ExperienceManager:fetchUser(unit)
        if not user then return end

        local player_name = unit:getPlayerName()
        local airtime = ExperienceManager:getAirtime(player_name, landing_time)
        local airtime_xp_bonus = fetchAirtimeBonus(airtime)

        -- next takeoff starts a new airtime count
        ExperienceManager.airbone_users[player_name] = nil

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
        if not Config.reward_system.enable then return end

        -- Stats: airframe lost / player left slot
        if (event.id == world.event.S_EVENT_CRASH or event.id == world.event.S_EVENT_DEAD
        or event.id == world.event.S_EVENT_PILOT_DEAD or event.id == world.event.S_EVENT_EJECTION
        or event.id == world.event.S_EVENT_PLAYER_LEAVE_UNIT)
        and event.initiator and event.initiator.getPlayerName and event.initiator:getPlayerName() then
            local player_name = event.initiator:getPlayerName()
            if event.id == world.event.S_EVENT_PLAYER_LEAVE_UNIT and not event.initiator:inAir() then
                ExperienceManager:flushPlaytime(player_name, true)
                ExperienceManager.session_tick[player_name] = nil
            elseif event.id == world.event.S_EVENT_PLAYER_LEAVE_UNIT then
                onPlayerLost(player_name, StatTypes.AIR_LEAVES)
            elseif event.id == world.event.S_EVENT_EJECTION then
                onPlayerLost(player_name, StatTypes.EJECTIONS)
            else
                onPlayerLost(player_name, StatTypes.DEATHS)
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
                -- keep take off time if the sortie hasnt ended at a friendly base
                if not ExperienceManager.airbone_users[player_name] then
                    ExperienceManager.airbone_users[player_name] = {
                        take_off_time = timer.getTime()
                    }
                end
                ExperienceManager:addStat(ExperienceManager.user_data[player_name], StatTypes.TAKEOFFS, 1)
                MissionLogger:info("USER: "..player_name .. " took off")
            end
        elseif event.id == world.event.S_EVENT_LAND then
            if event.initiator and event.initiator.getPlayerName and event.initiator:getPlayerName() then

                ExperienceManager:addStat(ExperienceManager.user_data[event.initiator:getPlayerName()], StatTypes.LANDINGS, 1)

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
                or (landed_zone.zone_type ~= ZoneTypes.AIRBASE and landed_zone.zone_type ~= ZoneTypes.FARP) then return end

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

                ExperienceManager.airbone_users[player_name] = nil -- no landing reward after eject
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
        local user_id = unit:getID()

        if not ExperienceManager.user_data[user_name] then
            ExperienceManager.user_data[user_name] = {
                name = user_name,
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
            ExperienceManager.user_data[user_name].id = user_id
        end

        -- new spawn starts a new sortie
        ExperienceManager.airbone_users[user_name] = nil

        -- stats: new life, new playtime session
        ExperienceManager:flushPlaytime(user_name)
        ExperienceManager.session_tick[user_name] = timer.getTime()
        ExperienceManager.session_unit[user_name] = unit:getName()
        ExperienceManager.lost_this_life[user_name] = nil
    end

    ---@param unit Unit
    function ExperienceManager:delUser(unit)
        if not (unit.getPlayerName and unit:getPlayerName()) then return end
        local user_name = unit:getPlayerName()
        ExperienceManager.user_data[user_name] = nil
    end

    ---@param unit Unit
    ---@return UserData|nil
    function ExperienceManager:fetchUser(unit)
        if not Config.reward_system.enable then return nil end
        if not unit or not unit.isExist or not unit:isExist() then return nil end
        if not (unit.getPlayerName and unit:getPlayerName()) then return nil end
        local user_name = unit:getPlayerName()
        return ExperienceManager.user_data[user_name]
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
        -- Merge loaded data. We overwrite existing keys.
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