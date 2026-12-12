--[[
    Special forces teams: insert, watch, extract.

    A helicopter pilot runs a team through four steps with one command
    (Logistics > Special Forces > Next step). The command does the step that fits
    where the helicopter is standing:
      1. Load a team: on the ground in a friendly supply zone (airbase, FARP,
         roadbase or logistics zone). Costs `req_supplies` from that zone.
      2. Insert it: on the ground outside any zone, within `insert_range` of the
         edge of an enemy zone. The team watches the nearest enemy zone.
      3. Extract it: on the ground within `pickup_range` of the team.
      4. Deliver it: on the ground in any friendly zone.

    A team that watched for `observe_time` and is delivered alive brings back a
    report: the zone becomes discovered for its side (stats.*_discovered_zones)
    and every group and structure of the zone is marked on the F10 map for
    `intel_duration`. Extracted early, it brings nothing but a small XP reward,
    and only if it stayed at least `min_field_time` (a team cannot be picked up
    before then unless a patrol is hunting it).

    While in the field a team can, on request from any friendly aircraft within
    `task_range`: mark the zone's most valuable target with smoke and a map mark,
    lase it for `lase_duration`, or sabotage one of the zone's minor structures
    (once). The ammo depot and the comms tower are out of its reach: they are the
    targets of Strike operations and of the CTLD sabotage squad.

    The longer a team stays, the likelier it is found, and sabotage makes it
    likelier. A found team is hunted by a small enemy patrol that drives out of
    the zone. Destroy the patrol or extract the team: when the patrol gets within
    `patrol_reach` the team is lost. The patrol is removed when the team leaves
    the field or the zone changes hands. A team left in the field walks out on
    its own (no report) after `max_field_time`, or `zone_lost_time` after its
    zone left enemy hands, so an abandoned team does not hold a slot for good.

    Teams are not saved by PersistenceManager: a mission restart ends them.
]]

---@class SpecialForcesTeam
---@field id number
---@field side coalition.side
---@field group string group name of the team on the ground
---@field target string name of the watched zone
---@field p vec3 where the team stands
---@field since number time the team was put down
---@field risk_since number time the risk count started (reset when a patrol is destroyed)
---@field by string player who inserted the team
---@field patrol string|nil group name of the enemy patrol hunting the team
---@field spot table|nil laser spot
---@field ir table|nil infrared pointer
---@field lase_until number|nil
---@field task_at number|nil time of the last mark or lase
---@field sabotaged boolean|nil
---@field ready boolean|nil report ready (announced)
---@field idle_since number|nil time the watched zone left enemy hands

---@class SpecialForcesCargo
---@field side coalition.side
---@field player string
---@field team number|nil id of an extracted team, nil for a fresh team not yet inserted
---@field target string|nil
---@field watched boolean|nil
---@field field_time number|nil seconds the team spent in the field

SpecialForces = {
    ---@type table<number, SpecialForcesTeam>
    teams = {},
    -- teams carried by a helicopter, keyed by unit name
    ---@type table<string, SpecialForcesCargo>
    aboard = {},
    -- F10 marks with an expiry: { id = mark id, until_t = time }
    marks = {},
    next_id = 1,
}
do
    local BLUE, RED = coalition.side.BLUE, coalition.side.RED

    -- Fallbacks for a config.json written before these options existed.
    local DEFAULTS = {
        enabled = true,
        blue = true,
        red = true,
        req_supplies = 100,
        team_size = 2,
        max_teams = 2,
        insert_range = 5000,
        pickup_range = 300,
        min_field_time = 5*60,
        observe_time = 20*60,
        max_field_time = 90*60,
        zone_lost_time = 10*60,
        intel_duration = 6*60*60,
        mark_duration = 15*60,
        task_range = 30000,
        task_cooldown = 120,
        lase_duration = 5*60,
        laser_code = 1688,
        risk_base = 0.005,
        risk_per_minute = 0.001,
        risk_sabotage = 0.15,
        patrol_size = 2,
        patrol_speed = 8,
        patrol_reach = 300,
        xp_report = 400,
        xp_early = 100,
        tick = 20,
    }

    ---@param key string
    local function cfg(key)
        local c = Config.special_forces
        local v
        if type(c) == "table" then v = c[key] end
        if v == nil then v = DEFAULTS[key] end
        return v
    end

    ---@param key string
    ---@return number
    local function num(key)
        return tonumber(cfg(key)) or DEFAULTS[key]
    end

    local function now() return timer.getTime() end

    local function enemyOf(side)
        if side == BLUE then return RED end
        if side == RED then return BLUE end
        return nil
    end

    local function sideEnabled(side)
        if side == BLUE then return cfg("blue") ~= false end
        if side == RED then return cfg("red") ~= false end
        return false
    end

    local function minutes(seconds) return math.max(1, math.floor(seconds / 60 + 0.5)) end

    local function tell(side, text, seconds)
        trigger.action.outTextForCoalition(side, text, seconds or 15)
        trigger.action.outSoundForCoalition(side, "radio_txrx.ogg")
    end

    local function playerOf(unit)
        if not (unit and unit.getPlayerName) then return nil end
        local name = unit:getPlayerName()
        if type(name) == "string" and name ~= "" then return name end
        return nil
    end

    ---@param p vec3
    ---@return vec3
    local function ground(p)
        return { x = p.x, y = land.getHeight({ x = p.x, y = p.z }), z = p.z }
    end

    --- Distance from a point to the edge of a zone (negative inside a circle zone).
    ---@param zone ZoneHandler
    ---@param p vec3
    local function edgeDistance(zone, p)
        local r = tonumber(zone.zone.radius) or 0
        if zone:isQuad() and zone.zone.vertices then
            r = 0
            for _, v in ipairs(zone.zone.vertices) do
                r = math.max(r, mist.utils.get2DDist(v, zone.zone.point))
            end
        end
        return mist.utils.get2DDist(p, zone.zone.point) - r
    end

    ---@return ZoneHandler|nil zone, number|nil distance to its edge
    local function nearestEnemyZone(side, p)
        local best, best_d
        for _, zone in ipairs(zones or {}) do
            if zone.side == enemyOf(side) and zone.zone then
                local d = edgeDistance(zone, p)
                if not best_d or d < best_d then best, best_d = zone, d end
            end
        end
        return best, best_d
    end

    local function fieldCount(side)
        local n = 0
        for _, team in pairs(SpecialForces.teams) do
            if team.side == side then n = n + 1 end
        end
        return n
    end

    local function leadOf(group_name)
        local g = group_name and Group.getByName(group_name)
        if not (g and g:isExist()) then return nil end
        local u = g:getUnit(1)
        if u and u:isExist() then return u end
        return nil
    end

    local function removeGroup(group_name)
        local g = group_name and Group.getByName(group_name)
        if g and g:isExist() then g:destroy() end
    end

    local function addMark(text, p, side, duration)
        local id = nextMarkId()
        trigger.action.markToCoalition(id, text, p, side, true)
        table.insert(SpecialForces.marks, { id = id, until_t = now() + duration })
    end

    --- A ground unit type for the side from the era system, or the fallback.
    ---@param side coalition.side
    ---@param role string
    ---@param fallback string
    local function pickType(side, role, fallback)
        local selector = Config.era_system and Config.era_system.coalition_selector
        local pool = selector and selector[side] or {}
        local candidates = {}
        for _, country_id in ipairs(pool) do
            for _, entry in ipairs(EraSystem.getGroundUnits({ role = role, country = country_id })) do
                candidates[#candidates + 1] = entry.type
            end
        end
        if #candidates == 0 then return fallback end
        return candidates[math.random(#candidates)]
    end

    ---@param side coalition.side
    ---@param name string
    ---@param types string[]
    ---@param p vec3 spawn point
    ---@param route_to vec3|nil drive there off road
    ---@param speed number|nil (m/s)
    ---@return Group|nil
    local function spawnGround(side, name, types, p, route_to, speed)
        local units = {}
        for i, type_name in ipairs(types) do
            units[i] = {
                name = name .. " " .. i,
                type = type_name,
                x = p.x + (i - 1) * 6,
                y = p.z + (i - 1) * 4,
                heading = 0,
                skill = Config.ground_units_skill or "High",
                playerCanDrive = false,
            }
        end
        local points = { { x = p.x, y = p.z, type = "Turning Point", action = "Off Road", speed = speed or 0 } }
        if route_to then
            points[2] = { x = route_to.x, y = route_to.z, type = "Turning Point", action = "Off Road", speed = speed or 0 }
        end
        local country_id = side == BLUE and country.id.CJTF_BLUE or country.id.CJTF_RED
        local ok, g = pcall(coalition.addGroup, country_id, Group.Category.GROUND, {
            name = name, task = "Ground Nothing", visible = false, units = units, route = { points = points },
        })
        if ok and g then return g end
        MissionLogger:error("SpecialForces: could not spawn " .. name .. ": " .. tostring(g))
        return nil
    end

    --- Only helicopters that can carry CTLD troops carry teams.
    ---@param unit Unit
    ---@return boolean
    function SpecialForces.canCarry(unit)
        if not (unit and unit.isExist and unit:isExist()) then return false end
        if not unit:hasAttribute("Helicopters") then return false end
        local limit = ctld and ctld.getAircraftLimit and ctld.getAircraftLimit(unit)
        return limit ~= nil and (tonumber(limit.max_troops) or 0) > 0
    end

    --- Troop seats taken by a special forces team aboard the unit (0 if none).
    --- CTLD's troop limit check adds this, so CTLD troops and a team share the seats.
    ---@param unit Unit
    ---@return number
    function SpecialForces.seatsUsed(unit)
        if not (unit and unit.getName) then return 0 end
        if not SpecialForces.aboard[unit:getName()] then return 0 end
        return math.max(1, num("team_size"))
    end

    --- Troop seats left once the CTLD troops on board are counted.
    ---@param unit Unit
    local function freeSeats(unit)
        local limit = ctld.getAircraftLimit(unit)
        local used = SpecialForces.seatsUsed(unit)
        local user = ctld.users and ctld.users[unit:getID()]
        for _, part in ipairs(user and user.parts or {}) do
            if part.type == ctld.AssetTypes.TROOPS then used = used + (part.troop_slots or 1) end
        end
        return (limit and limit.max_troops or 0) - used
    end

    local function stopLaser(team)
        if team.spot then team.spot:destroy() team.spot = nil end
        if team.ir then team.ir:destroy() team.ir = nil end
        team.lase_until = nil
    end

    --- Takes a team out of the field: its group, its laser and the patrol hunting it.
    local function removeTeam(team)
        stopLaser(team)
        removeGroup(team.group)
        removeGroup(team.patrol)
        team.patrol = nil
        SpecialForces.teams[team.id] = nil
    end

    ---------------------------------------------------------------------------
    -- The four steps
    ---------------------------------------------------------------------------
    local function load(unit, player)
        local side = unit:getCoalition()
        local supplies_zone = utils.fetchSuppliesZoneFromUnit(unit)
        if not supplies_zone then
            return nil, "land in a friendly airbase, FARP, roadbase or logistics zone to load a team"
        end
        local team_size = num("team_size")
        if freeSeats(unit) < team_size then
            return nil, string.format("a team needs %d free troop seats", team_size)
        end
        local cost = num("req_supplies")
        local local_supplies = supplies_zone.local_supplies or 0
        if local_supplies < cost then
            return nil, string.format("not enough supplies at %s (%d/%d)", supplies_zone.name, local_supplies, cost)
        end
        supplies_zone.local_supplies = local_supplies - cost
        SpecialForces.aboard[unit:getName()] = { side = side, player = player }
        MissionLogger:info("SpecialForces: " .. player .. " loaded a team at " .. supplies_zone.name)
        return string.format("A special forces team is aboard (%d supplies). Land outside any zone, within %.1f km of an enemy zone, and select Next step to put it down.",
            cost, num("insert_range") / 1000)
    end

    local function insert(unit, player, zone)
        local side, p = unit:getCoalition(), unit:getPoint()
        local max_teams = num("max_teams")
        if fieldCount(side) >= max_teams then
            return nil, string.format("your side already has %d teams in the field, extract one first", max_teams)
        end
        local id = SpecialForces.next_id
        SpecialForces.next_id = id + 1
        local name = "SF Team " .. id
        local at = ground({ x = p.x + 25, y = 0, z = p.z + 25 })
        local types = {}
        for i = 1, math.max(1, num("team_size")) do
            types[i] = pickType(side, "INFANTRY", side == BLUE and "Soldier M4" or "Infantry AK")
        end
        local g = spawnGround(side, name, types, at)
        if not g then return nil, "the team could not be put down here" end
        -- Being found is decided by the risk roll in SpecialForces.tick: enemy units do not see the
        -- team, and the team does not give itself away by shooting.
        local controller = g:getController()
        if controller then
            controller:setCommand({ id = "SetInvisible", params = { value = true } })
            controller:setOption(AI.Option.Ground.id.ROE, AI.Option.Ground.val.ROE.WEAPON_HOLD)
        end
        SpecialForces.aboard[unit:getName()] = nil
        SpecialForces.teams[id] = {
            id = id, side = side, group = name, target = zone.name, p = at,
            since = now(), risk_since = now(), by = player,
        }
        MissionLogger:info(string.format("SpecialForces: team %d put down by %s to watch %s", id, player, zone.name))
        tell(side, string.format("Special forces team %d is on the ground watching %s. Its report is ready in %d minutes, then it must be flown out.",
            id, zone.name, minutes(num("observe_time"))), 15)
        return string.format("Team %d is out and watching %s. Come back for it in %d minutes, or sooner if it is found.",
            id, zone.name, minutes(num("observe_time")))
    end

    local function extract(unit, player, team)
        local field_time = now() - team.since
        local min_time = num("min_field_time")
        -- A team just put down is still moving into position. It can be pulled out at
        -- once only when a patrol is after it.
        if field_time < min_time and not team.patrol then
            return nil, string.format("team %d is moving into position, it can be picked up in %d seconds",
                team.id, math.ceil(min_time - field_time))
        end
        local team_size = math.max(1, num("team_size"))
        if freeSeats(unit) < team_size then
            return nil, string.format("team %d needs %d free troop seats", team.id, team_size)
        end
        local watched = field_time >= num("observe_time")
        removeTeam(team)
        SpecialForces.aboard[unit:getName()] = {
            side = team.side, player = player, team = team.id, target = team.target, watched = watched,
            field_time = field_time,
        }
        MissionLogger:info(string.format("SpecialForces: team %d extracted by %s (%s)", team.id, player, watched and "report" or "early"))
        if watched then
            return string.format("Team %d is aboard with its report on %s. Deliver it to a friendly zone.", team.id, team.target)
        end
        return string.format("Team %d is aboard. It was pulled out early and has no report. Deliver it to a friendly zone.", team.id)
    end

    --- What stands in a zone, one entry per group and per structure.
    ---@param zone ZoneHandler
    ---@return table[] { text = string, p = vec3 }
    function SpecialForces.layout(zone)
        local out = {}
        for _, group_name in ipairs(zone.linked_groups or {}) do
            local g = Group.getByName(group_name)
            if g and g:isExist() then
                local counts, order, at = {}, {}, nil
                for _, u in ipairs(g:getUnits() or {}) do
                    if u and u:isExist() then
                        local type_name = u:getTypeName()
                        if not counts[type_name] then
                            counts[type_name] = 0
                            order[#order + 1] = type_name
                        end
                        counts[type_name] = counts[type_name] + 1
                        at = at or u:getPoint()
                    end
                end
                local parts = {}
                for _, type_name in ipairs(order) do parts[#parts + 1] = counts[type_name] .. "x " .. type_name end
                if at then out[#out + 1] = { text = table.concat(parts, ", "), p = at } end
            end
        end
        for _, static_name in ipairs(zone.linked_statics or {}) do
            local s = StaticObject.getByName(static_name)
            if s and s:isExist() then
                local label = s:getTypeName()
                if static_name == zone.linked_ammo_depot then label = "Ammo depot"
                elseif static_name == zone.linked_comms_tower then label = "Comms tower" end
                out[#out + 1] = { text = label, p = s:getPoint() }
            end
        end
        return out
    end

    local function deliver(unit, cargo, here)
        SpecialForces.aboard[unit:getName()] = nil
        local side = unit:getCoalition()
        local target = cargo.target and ZoneHandler.getFromName(cargo.target)
        local has_report = cargo.watched and target and target.side == enemyOf(side)
        local xp = has_report and num("xp_report") or num("xp_early")
        -- no early reward for a team that hardly left the helicopter
        if not has_report and (cargo.field_time or 0) < num("min_field_time") then xp = 0 end

        local text
        if has_report then
            local discovered = side == BLUE and stats.blue_discovered_zones or stats.red_discovered_zones
            if type(discovered) == "table" and not utils.tableContains(discovered, target.name) then
                table.insert(discovered, target.name)
                target:drawF10()
                CommandHandler.requestMenuRefresh(side)
            end
            local layout = SpecialForces.layout(target)
            for _, entry in ipairs(layout) do
                addMark("SF " .. target.name .. ": " .. entry.text, entry.p, side, num("intel_duration"))
            end
            local hours = num("intel_duration") / 3600
            tell(side, string.format("Special forces report on %s: %d positions are marked on the F10 map for %s hours.",
                target.name, #layout, (hours == math.floor(hours)) and string.format("%d", hours) or string.format("%.1f", hours)), 20)
            text = string.format("Team %d is home with its report on %s.", cargo.team, target.name)
            MissionLogger:info(string.format("SpecialForces: team %d delivered at %s, report on %s (%d marks)", cargo.team, here.name, target.name, #layout))
        elseif cargo.watched then
            text = string.format("Team %d is home. %s is no longer held by the enemy, its report is out of date.", cargo.team, tostring(cargo.target))
        else
            text = string.format("Team %d is home. It was pulled out before its %d minutes were up: no report.", cargo.team, minutes(num("observe_time")))
        end

        local user = xp > 0 and ExperienceManager:fetchUser(unit) or nil
        if user then
            user.unclaimed_xp = user.unclaimed_xp + xp
            text = text .. string.format("\n+%d XP\nReturn to base to claim your rewards.", xp)
        end
        return text
    end

    --- Does the step that fits where the helicopter stands. Returns the text to
    --- show, or nil and the reason the step cannot be done.
    ---@param unit Unit
    ---@return string|nil text, string|nil reason
    function SpecialForces.step(unit)
        if not cfg("enabled") then return nil, "special forces teams are disabled" end
        if not (unit and unit.isExist and unit:isExist()) then return nil, "no aircraft" end
        local player, side = playerOf(unit), unit:getCoalition()
        if not player then return nil, "this is for pilots" end
        if not sideEnabled(side) then return nil, "your side has no special forces teams" end
        if not SpecialForces.canCarry(unit) then return nil, "special forces teams fly in troop-carrying helicopters" end

        local p = unit:getPoint()
        local cargo = SpecialForces.aboard[unit:getName()]
        local near, near_d
        for _, team in pairs(SpecialForces.teams) do
            if team.side == side then
                local d = mist.utils.get2DDist(team.p, p)
                if not near_d or d < near_d then near, near_d = team, d end
            end
        end
        local pickup_range = num("pickup_range")
        local insert_km = num("insert_range") / 1000

        if unit:inAir() then
            if cargo and cargo.team then return string.format("Team %d is aboard. Land in a friendly zone to deliver it.", cargo.team) end
            if cargo then return string.format("A team is aboard. Land outside any zone, within %.1f km of an enemy zone, to put it down.", insert_km) end
            if near then
                return string.format("Team %d watches %s, %.1f km from you. Land within %d m of it to pick it up.", near.id, near.target, near_d / 1000, pickup_range)
            end
            return "No team aboard. Land in a friendly supply zone to load one."
        end

        local here = utils.getZoneOfUnitFromPosition(p)
        if cargo and cargo.team then
            if here and here.side == side then return deliver(unit, cargo, here) end
            return nil, "land in a friendly zone to deliver the team"
        end
        if cargo then
            if here then return nil, string.format("a team is aboard, put it down outside any zone within %.1f km of an enemy zone", insert_km) end
            local zone, d = nearestEnemyZone(side, p)
            if not zone or d > num("insert_range") then
                return nil, string.format("too far from an enemy zone, put the team down within %.1f km of one", insert_km)
            end
            return insert(unit, player, zone)
        end
        if near and near_d <= pickup_range then return extract(unit, player, near) end
        if here and here.side == side then return load(unit, player) end
        if near then return nil, string.format("team %d is %.1f km from here, land within %d m of it", near.id, near_d / 1000, pickup_range) end
        return nil, "land in a friendly supply zone to load a team"
    end

    ---------------------------------------------------------------------------
    -- Tasks in the field
    ---------------------------------------------------------------------------
    local TARGET_VALUE = {
        { "SAM TR", 6 }, { "SAM SR", 6 }, { "SAM LL", 5 }, { "AAA", 3 },
        { "Tanks", 4 }, { "Artillery", 3 }, { "Armored vehicles", 2 },
    }

    ---@param zone ZoneHandler
    ---@return Unit|nil
    local function bestTarget(zone)
        local best, best_v
        for _, group_name in ipairs(zone.linked_groups or {}) do
            local g = Group.getByName(group_name)
            if g and g:isExist() then
                for _, u in ipairs(g:getUnits() or {}) do
                    if u and u:isExist() then
                        local v = 1
                        for _, e in ipairs(TARGET_VALUE) do
                            if u:hasAttribute(e[1]) then v = math.max(v, e[2]) end
                        end
                        if not best_v or v > best_v then best, best_v = u, v end
                    end
                end
            end
        end
        return best
    end

    --- A minor structure of the zone a team can sabotage: not the ammo depot, not
    --- the comms tower, not a roadbase windsock.
    ---@param zone ZoneHandler
    ---@return StaticObject|nil
    local function sabotageTarget(zone)
        for _, static_name in ipairs(zone.linked_statics or {}) do
            if static_name ~= zone.linked_ammo_depot and static_name ~= zone.linked_comms_tower
            and not utils.startsWith(static_name, "Windsock_") then
                local s = StaticObject.getByName(static_name)
                if s and s:isExist() and s:getLife() >= 1 then return s end
            end
        end
        return nil
    end

    --- Asks the nearest friendly team in the field to mark, lase or sabotage.
    ---@param unit Unit
    ---@param what "mark"|"lase"|"sabotage"
    ---@return string|nil text, string|nil reason
    function SpecialForces.task(unit, what)
        if not cfg("enabled") then return nil, "special forces teams are disabled" end
        if not (unit and unit.isExist and unit:isExist()) then return nil, "no aircraft" end
        local side, p = unit:getCoalition(), unit:getPoint()
        local team, team_d
        for _, t in pairs(SpecialForces.teams) do
            if t.side == side then
                local d = mist.utils.get2DDist(t.p, p)
                if d <= num("task_range") and (not team_d or d < team_d) then team, team_d = t, d end
            end
        end
        if not team then return nil, string.format("none of our teams is in the field within %d km of you", math.floor(num("task_range") / 1000)) end
        local zone = ZoneHandler.getFromName(team.target)
        if not zone or zone.side ~= enemyOf(side) then return nil, "the team's zone is no longer held by the enemy" end

        if what == "sabotage" then
            if team.sabotaged then return nil, string.format("team %d has already sabotaged a structure", team.id) end
            local s = sabotageTarget(zone)
            if not s then return nil, zone.name .. " has no minor structure a team can reach (the ammo depot and comms tower are too well guarded)" end
            team.sabotaged = true
            local type_name = s:getTypeName()
            trigger.action.explosion(s:getPoint(), 100)
            MissionLogger:info(string.format("SpecialForces: team %d sabotaged %s at %s", team.id, type_name, zone.name))
            return string.format("Team %d has sabotaged a %s at %s. It is easier to find now.", team.id, type_name, zone.name)
        end

        local cooldown = num("task_cooldown")
        if team.task_at and now() - team.task_at < cooldown then
            return nil, string.format("team %d can do that again in %d seconds", team.id, math.ceil(cooldown - (now() - team.task_at)))
        end
        local target = bestTarget(zone)
        if not target then return nil, "the team sees nothing worth marking in " .. zone.name end
        team.task_at = now()
        local tp = target:getPoint()

        if what == "lase" then
            stopLaser(team)
            local lead = leadOf(team.group)
            if not lead then return nil, "the team does not answer" end
            local code = num("laser_code")
            team.spot = Spot.createLaser(lead, { x = 0, y = 2, z = 0 }, tp, code)
            team.ir = Spot.createInfraRed(lead, { x = 0, y = 2, z = 0 }, tp)
            team.lase_until = now() + num("lase_duration")
            return string.format("Team %d is lasing a %s at %s, code %d, for %d minutes.", team.id, target:getTypeName(), zone.name, code, minutes(num("lase_duration")))
        end

        trigger.action.smoke(ground(tp), trigger.smokeColor.Red)
        addMark("SF team " .. team.id .. ": " .. target:getTypeName(), tp, side, num("mark_duration"))
        return string.format("Team %d has marked a %s at %s with red smoke and a map mark.", team.id, target:getTypeName(), zone.name)
    end

    ---------------------------------------------------------------------------
    -- Being found
    ---------------------------------------------------------------------------
    local function lose(team, why)
        removeTeam(team)
        MissionLogger:info(string.format("SpecialForces: team %d lost: %s", team.id, why))
        tell(team.side, string.format("Special forces team %d near %s is lost: %s.", team.id, team.target, why), 15)
    end

    --- A team left in the field makes its own way out: no report, no reward.
    local function walkOut(team, why)
        removeTeam(team)
        MissionLogger:info(string.format("SpecialForces: team %d walked out: %s", team.id, why))
        tell(team.side, string.format("Special forces team %d near %s %s and is making its own way out. No report.",
            team.id, team.target, why), 15)
    end

    local function sendPatrol(team, zone)
        local name = "SF Patrol " .. team.id
        local to = team.p
        local from = zone.zone.point
        -- start a little out of the zone centre, towards the team
        local dist = mist.utils.get2DDist(from, to)
        if dist > 400 then
            from = { x = from.x + (to.x - from.x) * 200 / dist, y = 0, z = from.z + (to.z - from.z) * 200 / dist }
        end
        local types = {}
        for i = 1, math.max(1, num("patrol_size")) do
            types[i] = pickType(zone.side, "APC", zone.side == RED and "BTR-80" or "M1043 HMMWV Armament")
        end
        local speed = num("patrol_speed")
        if not spawnGround(zone.side, name, types, from, to, speed) then return end
        team.patrol = name
        local eta = minutes(mist.utils.get2DDist(from, to) / math.max(1, speed))
        MissionLogger:info(string.format("SpecialForces: team %d found, patrol from %s, about %d min", team.id, zone.name, eta))
        tell(team.side, string.format("Special forces team %d near %s has been found. An enemy patrol is on its way, about %d minutes out. Destroy the patrol or fly the team out.",
            team.id, team.target, eta), 20)
    end

    function SpecialForces.tick()
        local t = now()
        -- expired marks come off the map
        for i = #SpecialForces.marks, 1, -1 do
            if t >= SpecialForces.marks[i].until_t then
                trigger.action.removeMark(SpecialForces.marks[i].id)
                table.remove(SpecialForces.marks, i)
            end
        end

        local dt = SpecialForces.last_tick and math.max(0, t - SpecialForces.last_tick) or 0
        SpecialForces.last_tick = t

        local max_field_time = num("max_field_time")
        local zone_lost_time = num("zone_lost_time")
        for _, team in pairs(SpecialForces.teams) do
            local zone = ZoneHandler.getFromName(team.target)
            if team.lase_until and t >= team.lase_until then stopLaser(team) end
            if not leadOf(team.group) then
                lose(team, "it was killed")
            elseif max_field_time > 0 and t - team.since >= max_field_time then
                walkOut(team, "waited too long for a pickup")
            elseif not zone or zone.side ~= enemyOf(team.side) then
                -- the zone changed hands: nothing left to watch and nothing to fear
                if team.patrol then
                    removeGroup(team.patrol)
                    team.patrol = nil
                end
                team.idle_since = team.idle_since or t
                if zone_lost_time > 0 and t - team.idle_since >= zone_lost_time then
                    walkOut(team, "has nothing left to watch")
                end
            else
                team.idle_since = nil
                if not team.ready and t - team.since >= num("observe_time") then
                    team.ready = true
                    tell(team.side, string.format("Special forces team %d has its report on %s. Fly it out.", team.id, team.target), 15)
                end
                if team.patrol then
                    local lead = leadOf(team.patrol)
                    if not lead then
                        team.patrol, team.risk_since = nil, t
                        tell(team.side, string.format("The patrol hunting team %d is destroyed. The team is safe for now.", team.id), 15)
                    elseif mist.utils.get2DDist(lead:getPoint(), team.p) <= num("patrol_reach") then
                        lose(team, "the patrol reached it")
                    end
                elseif dt > 0 then
                    local mins = (t - team.risk_since) / 60
                    local per_minute = num("risk_base") + num("risk_per_minute") * mins + (team.sabotaged and num("risk_sabotage") or 0)
                    if math.random() < per_minute * dt / 60 then sendPatrol(team, zone) end
                end
            end
        end

        -- a helicopter that is gone, or changed hands, takes its team with it
        for unit_name, cargo in pairs(SpecialForces.aboard) do
            local u = Unit.getByName(unit_name)
            if not (u and u:isExist() and playerOf(u) == cargo.player) then
                SpecialForces.aboard[unit_name] = nil
                if cargo.team then
                    tell(cargo.side, string.format("Special forces team %d went down with its helicopter.", cargo.team), 15)
                end
            end
        end
    end

    ---@param side coalition.side
    ---@return string
    function SpecialForces.status(side)
        local ids = {}
        for id, team in pairs(SpecialForces.teams) do
            if team.side == side then ids[#ids + 1] = id end
        end
        table.sort(ids)
        if #ids == 0 then return "No special forces team is in the field." end
        local lines = { "Special forces teams:" }
        for _, id in ipairs(ids) do
            local team = SpecialForces.teams[id]
            local left = num("observe_time") - (now() - team.since)
            local state = left > 0 and string.format("report in %d min", math.ceil(left / 60)) or "report ready, fly it out"
            local where = ""
            local ok, mgrs = pcall(function()
                local lat, lon = coord.LOtoLL(team.p)
                return mist.tostringMGRS(coord.LLtoMGRS(lat, lon), 4)
            end)
            if ok and type(mgrs) == "string" then where = " at " .. mgrs end
            local max_field_time = num("max_field_time")
            local leaves = ""
            if max_field_time > 0 then
                leaves = string.format(", walks out in %d min", math.max(0, math.ceil((max_field_time - (now() - team.since)) / 60)))
            end
            lines[#lines + 1] = string.format("  Team %d watching %s%s: %s%s%s", id, team.target, where, state, leaves,
                team.patrol and ", FOUND, a patrol is on its way" or "")
        end
        return table.concat(lines, "\n")
    end

    ---------------------------------------------------------------------------
    -- F10 menu
    ---------------------------------------------------------------------------
    --- Adds the Special Forces submenu to a group's Logistics menu. The submenu is
    --- a child of the tracked Logistics root, so it goes when that root is cleared.
    --- Any aircraft can ask a team to mark, lase or sabotage; only troop-carrying
    --- helicopters get the Next step command.
    ---@param gr_id number
    ---@param parent table Logistics menu path
    ---@param unit Unit
    function SpecialForces.addMenu(gr_id, parent, unit)
        if not cfg("enabled") then return end
        if not (unit and unit:isExist() and sideEnabled(unit:getCoalition())) then return end

        local unit_name = unit:getName()
        local side = unit:getCoalition()
        local function run(fn, ...)
            local u = Unit.getByName(unit_name)
            local ok, text, reason = pcall(fn, u, ...)
            if not ok then
                MissionLogger:error("SpecialForces: " .. tostring(text))
                text = "Unable, try again later."
            elseif not text then
                text = "Unable, " .. tostring(reason) .. "."
            end
            trigger.action.outTextForGroup(gr_id, text, 20)
            trigger.action.outSoundForGroup(gr_id, "radio_txrx.ogg")
        end

        local sf_menu = missionCommands.addSubMenuForGroup(gr_id, "Special Forces", parent)
        if SpecialForces.canCarry(unit) then
            missionCommands.addCommandForGroup(gr_id, "Next step (load, insert, extract, deliver)", sf_menu, function() run(SpecialForces.step) end)
        end
        missionCommands.addCommandForGroup(gr_id, "Team: mark a target", sf_menu, function() run(SpecialForces.task, "mark") end)
        missionCommands.addCommandForGroup(gr_id, "Team: lase a target (" .. num("laser_code") .. ")", sf_menu, function() run(SpecialForces.task, "lase") end)
        missionCommands.addCommandForGroup(gr_id, "Team: sabotage a structure", sf_menu, function() run(SpecialForces.task, "sabotage") end)
        missionCommands.addCommandForGroup(gr_id, "Teams in the field", sf_menu, function()
            trigger.action.outTextForGroup(gr_id, SpecialForces.status(side), 20)
            trigger.action.outSoundForGroup(gr_id, "Radio squelch.ogg")
        end)
    end

    timer.scheduleFunction(function(_, t)
        local ok, err = pcall(SpecialForces.tick)
        if not ok then MissionLogger:error("SpecialForces tick: " .. tostring(err)) end
        return t + math.max(5, num("tick"))
    end, nil, timer.getTime() + 60)
end
