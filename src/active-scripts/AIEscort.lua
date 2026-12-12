--[[
    AI escort for players

    A pair of AI aircraft joins a player and flies the DCS Escort task on the player's group:
    * automatically, when the player accepts an operation that is at risk from enemy fighters
      (an enemy airbase with a working runway or an enemy CAP/intercept flight near the target,
      or an enemy flight hunting the player);
    * on request, from F10 > Request Tasking > Request AI Escort, for the aircraft types listed in
      Config.ai_escort.request_types (attack aircraft, helicopters, transports).

    Fixed-wing players get two fighters of the side's CAP template, launched from the parking of
    the closest friendly airbase that has the aircraft, their payload and the supplies
    (TaskManager:spawnAIFlightFromParking and its air-spawn fallback). Helicopter players get two
    attack helicopters instead: fighters cannot fly a helicopter's height and speed. They start in
    the air next to the closest friendly airbase that has them in its warehouse.

    The pair launches once the player is airborne, stays until the operation ends, the player
    leaves or stays on the ground, or Config.ai_escort.max_duration, then flies home and is
    removed: fighters by EnrouteManager's landed/stuck despawn, helicopters here.

    Escort operations (players escorting AI flights or other players, OperationManager) are a
    separate thing: no AI pair is ever sent for an Escort operation, and the automatic pair waits
    Config.ai_escort.human_grace seconds so that a pilot can take the Escort operation offered
    for the player's operation first.
]]

---@class AIEscortSlot
---@field side coalition.side
---@field leader string player name
---@field leader_unit string unit name of the player
---@field manual boolean requested from the F10 menu (not sent for an operation)
---@field op Operation|nil operation the pair was sent for (automatic escort)
---@field mgr OperationManager|nil
---@field helo boolean the pair is helicopters
---@field launch_at number earliest launch time
---@field group_name string|nil the pair, once spawned
---@field base_name string|nil zone name of the airbase that sent it
---@field type_name string|nil aircraft type of the pair
---@field launched_at number|nil
---@field pair_airborne boolean|nil the pair has been in the air at least once
---@field state string|nil "escorting", "holding" (ordered), "ground_hold" (player on the ground), "helping"
---@field ground_since number|nil player on the ground since
---@field closed boolean|nil

---@class AIEscort
AIEscort = {}
do
    ---@type AIEscortSlot[]
    AIEscort.slots = {}
    -- pairs sent home and not removed yet: { group_name, base_name, side, helo, since, ground_since }
    AIEscort.returning = {}

    -- operations already looked at (weak keys: finished operations are forgotten)
    local seen_ops = setmetatable({}, { __mode = "k" })

    local TICK_INTERVAL = 10 -- seconds, avoids multiples of 15
    local AIR_TARGETS = { "Planes", "Helicopters" }
    local ANY_MISSILE = 268402688

    -- Fallbacks for a config.json written before these options existed
    local DEFAULTS = {
        auto = true,
        request = true,
        request_types = {
            "A-10A", "A-10C", "A-10C_2", "Su-25", "Su-25T", "AV8BNA", "C-130J-30",
            "UH-1H", "Mi-8MT", "Mi-24P", "CH-47Fbl1", "UH-60L", "AH-64D_BLK_II", "Ka-50", "Ka-50_3",
            "SA342L", "SA342M", "SA342Mistral", "SA342Minigun", "OH58D",
        },
        skip_operation_types = { "CAP", "Intercept" },
        enemy_airbase_distance = 100 * 1000,
        enemy_cap_distance = 80 * 1000,
        human_grace = 90,
        cost_key = "CAP",
        keep_supplies_share = 0.5,
        max_source_distance = 200 * 1000,
        max_active_per_side = 2,
        max_duration = 45 * 60,
        ground_release = 10 * 60,
        return_timeout = 30 * 60,
        orders_menu = true,
        pos = { x = -300, y = 150, z = 400 },
        engage_dist = 60 * 1000,
        targets = AIR_TARGETS,
        helo = {
            enable = true,
            max_source_distance = 60 * 1000,
            blue = {
                [Eras.MODERN] = {
                    type = "AH-64D_BLK_II", fuel = 1140, flare = 60, chaff = 30,
                    pylons = { "{88D18A5E-99C8-4B04-B40B-1C02F2018B6E}", "{M261_M151_M433}", "{M261_M151_M433}", "{88D18A5E-99C8-4B04-B40B-1C02F2018B6E}" },
                },
                [Eras.LATECOLDWAR] = { type = "AH-64A", fuel = 1140, flare = 30, chaff = 30, pylons = {} },
            },
            red = {
                [Eras.MODERN] = {
                    type = "Ka-50_3", fuel = 1450, flare = 128, chaff = 0,
                    pylons = { "{A6FD14D3-6D30-4C85-88A7-8D17BEE120E2}", "{6A4B9E69-64FE-439a-9163-3A87FB6A4D81}", "{6A4B9E69-64FE-439a-9163-3A87FB6A4D81}", "{A6FD14D3-6D30-4C85-88A7-8D17BEE120E2}" },
                },
                [Eras.LATECOLDWAR] = { type = "Mi-24P", fuel = 1500, flare = 192, chaff = 0, pylons = {} },
            },
            pos = { x = -150, y = 20, z = 120 },
            targets = { "Helicopters", "Air Defence" },
            engage_dist = 8000,
            height = 60,
            speed = 55,
            assist_radius = 3500,
            assist_targets = { "Ground Units", "Air Defence" },
        },
    }

    ---@param key string
    local function cfg(key)
        local c = Config and Config.ai_escort
        if type(c) == "table" and c[key] ~= nil then return c[key] end
        return DEFAULTS[key]
    end

    ---@param key string
    local function heloCfg(key)
        local h = cfg("helo")
        if type(h) == "table" and h[key] ~= nil then return h[key] end
        return DEFAULTS.helo[key]
    end

    ---@param slot AIEscortSlot
    ---@param key string
    local function pairCfg(slot, key)
        if slot.helo then return heloCfg(key) end
        return cfg(key)
    end

    local function now() return timer.getTime() end

    local function alive(obj)
        return obj ~= nil and obj.isExist ~= nil and obj:isExist()
    end

    local function km(m) return math.floor((m or 0) / 1000 + 0.5) end

    local function log(text)
        MissionLogger:info("[AIEscort] " .. tostring(text))
    end

    ---@param unit Unit
    ---@return boolean
    local function isHelicopter(unit)
        if unit.hasAttribute and unit:hasAttribute("Helicopters") then return true end
        local desc = unit.getDesc and unit:getDesc()
        return desc ~= nil and desc.category == Unit.Category.HELICOPTER
    end

    ---@param unit Unit
    ---@param text string
    ---@param seconds number|nil
    ---@param sound string|nil
    local function tell(unit, text, seconds, sound)
        if not alive(unit) then return end
        local unit_id = unit:getID()
        trigger.action.outTextForUnit(unit_id, text, seconds or 10)
        trigger.action.outSoundForUnit(unit_id, sound or "Radio squelch.ogg")
    end

    ---The player's unit, if the same player is still in it.
    ---@param slot AIEscortSlot
    ---@return Unit|nil
    local function leaderUnit(slot)
        local unit = Unit.getByName(slot.leader_unit)
        if alive(unit) and unit:getPlayerName() == slot.leader then return unit end
        return nil
    end

    ---@param player_name string
    ---@return AIEscortSlot|nil
    function AIEscort.slotOfPlayer(player_name)
        for _, slot in ipairs(AIEscort.slots) do
            if slot.leader == player_name then return slot end
        end
        return nil
    end

    ---Pairs of a side in the air or on their way: launched (or launching), and sent home but not
    ---removed yet, so that ordering a pair home and requesting a new one cannot exceed the limit.
    ---@param side coalition.side
    ---@return number
    function AIEscort.activeCount(side)
        local n = 0
        for _, slot in ipairs(AIEscort.slots) do
            if slot.side == side and slot.group_name then n = n + 1 end
        end
        for _, r in ipairs(AIEscort.returning) do
            if r.side == side then n = n + 1 end
        end
        return n
    end

    ---Supplies the escort costs (Config.supplies.tasking_costs[cost_key]).
    ---@return number
    function AIEscort.cost()
        local costs = Config.supplies and Config.supplies.tasking_costs
        return (costs and costs[cfg("cost_key")]) or (costs and costs.CAP) or 800
    end

    ---The side's escort helicopter for the selected era(s), or nil when none is defined or its type
    ---does not belong to the era (the player then gets the fighters). helo.blue / helo.red are
    ---keyed by era; a single definition (with a type) is accepted too.
    ---@param side coalition.side
    ---@return table|nil helicopter definition of the side
    local function heloDef(side)
        local defs = heloCfg(side == coalition.side.RED and "red" or "blue")
        if type(defs) ~= "table" then return nil end
        local era_aircraft = EraSystem.getEraAircraft()
        local function usable(def)
            return type(def) == "table" and def.type ~= nil and era_aircraft[def.type] == true
        end
        if defs.type then return usable(defs) and defs or nil end
        -- the newest selected era first
        local eras = EraSystem.getSelectedEras()
        for i = #eras, 1, -1 do
            if usable(defs[eras[i]]) then return defs[eras[i]] end
        end
        return nil
    end

    ---Helicopter players get the helicopter pair when one is defined for their side and era.
    ---@param unit Unit
    ---@return boolean
    local function wantsHelo(unit)
        return isHelicopter(unit) and heloCfg("enable") ~= false and heloDef(unit:getCoalition()) ~= nil
    end

    ---@param zone ZoneHandler
    ---@return number
    local function suppliesCap(zone)
        local caps = Config.supplies and Config.supplies.supplies_cap
        return (caps and caps[zone.level or 1]) or 0
    end

    --------------------------------------------------------------------------------------------
    -- Risk
    --------------------------------------------------------------------------------------------

    ---Is the player in reach of enemy fighters on this operation?
    ---@param mgr OperationManager
    ---@param op Operation
    ---@param unit Unit
    ---@return boolean, string|nil reason
    function AIEscort.atRisk(mgr, op, unit)
        if op.type == OperationTypes.ESCORT then return false end
        if utils.tableContains(cfg("skip_operation_types") or {}, op.type) then return false end

        local target_point = mgr:getOperationTargetPoint(op)
        if not target_point then return false end
        local enemy = utils.getEnemyCoalition(mgr.side)

        local cap_dist = cfg("enemy_cap_distance")
        for _, task_type in ipairs({ AITaskTypes.CAP, AITaskTypes.INTERCEPT }) do
            for _, enroute in ipairs(EnrouteManager:findByTaskType(task_type, enemy)) do
                local pos = Group.getByName(enroute.group_name) and mist.getLeadPos(enroute.group_name)
                if pos and mist.utils.get2DDist(pos, target_point) <= cap_dist then
                    return true, "enemy fighters are operating near the target"
                end
            end
        end

        local player_name = unit:getPlayerName()
        if player_name and AICommander and AICommander.isPlayerHunted and AICommander:isPlayerHunted(player_name) then
            return true, "enemy fighters are hunting you"
        end

        local airbase_dist = cfg("enemy_airbase_distance")
        for _, zone in ipairs(zones or {}) do
            if zone.side == enemy and zone.zone_type == ZoneTypes.AIRBASE and zone.zone
            and TaskManager:isAirbaseRunwayOperational(zone) then
                local dist = mist.utils.get2DDist(zone.zone.point, target_point)
                if dist <= airbase_dist then
                    return true, string.format("the enemy airbase %s is %d km from the target", zone.name, km(dist))
                end
            end
        end
        return false
    end

    --------------------------------------------------------------------------------------------
    -- Source airbase
    --------------------------------------------------------------------------------------------

    ---Why this airbase cannot send the pair, or nil if it can.
    ---@param zone ZoneHandler
    ---@param side coalition.side
    ---@param helo boolean
    ---@param keep_share number share of the supplies cap the airbase keeps
    ---@return string|nil
    local function sourceProblem(zone, side, helo, keep_share)
        local airbase = Airbase.getByName(zone.airbase_name)
        if not airbase or airbase:getCoalition() ~= side then return "airbase unavailable" end
        if zone.ammo_depot_intact ~= true then return "no operational Ammunition Depot" end

        local cost = AIEscort.cost()
        local supplies = zone.local_supplies or 0
        if supplies < cost then
            return string.format("not enough supplies (%d/%d)", math.floor(supplies), cost)
        end
        if keep_share > 0 and supplies - cost < keep_share * suppliesCap(zone) then
            return string.format("supplies too low, the airbase keeps %d%% in reserve", math.floor(keep_share * 100 + 0.5))
        end
        if TaskManager:checkIfMaxTasksReached(zone, side, AITaskTypes.AI_ESCORT) then
            return "airbase cannot handle more tasks at the moment"
        end

        local aircraft_type
        if helo then
            local def = heloDef(side)
            aircraft_type = def and def.type
        else
            if not TaskManager:isAirbaseRunwayOperational(zone) then return "runway inoperable" end
            aircraft_type = WarehouseManager:getAircraftTypeForTask(side, AITaskTypes.CAP)
        end
        if not aircraft_type then return "no escort aircraft defined for your side" end

        local warehouse = airbase:getWarehouse()
        local count = warehouse and warehouse:getItemCount(aircraft_type) or 0
        if math.max(count - WarehouseManager:getAircraftReserveThreshold(), 0) < 2 then
            return "not enough " .. aircraft_type .. " in stock"
        end
        if not helo and not WarehouseManager:checkIfAIPayloadInStock(airbase, AITaskTypes.CAP) then
            return "fighter payload not in warehouse"
        end
        return nil
    end

    ---The closest friendly airbase that can send the pair.
    ---@param side coalition.side
    ---@param point vec3
    ---@param helo boolean
    ---@param keep_share number
    ---@return ZoneHandler|nil, string|nil why_not
    function AIEscort.findSource(side, point, helo, keep_share)
        -- helicopters are slow: they come from closer airbases only
        local max_dist = helo and heloCfg("max_source_distance") or cfg("max_source_distance")
        local candidates = {}
        for _, zone in ipairs(zones or {}) do
            if zone.side == side and zone.zone_type == ZoneTypes.AIRBASE and zone.airbase_name and zone.zone then
                local dist = mist.utils.get2DDist(point, zone.zone.point)
                if dist <= max_dist then
                    table.insert(candidates, { zone = zone, dist = dist })
                end
            end
        end
        table.sort(candidates, function(a, b) return a.dist < b.dist end)

        local first_why = nil
        for _, candidate in ipairs(candidates) do
            local why = sourceProblem(candidate.zone, side, helo, keep_share)
            if not why then return candidate.zone, nil end
            first_why = first_why or (candidate.zone.name .. ": " .. why)
        end
        return nil, first_why or string.format("no friendly airbase within %d km", km(max_dist))
    end

    --------------------------------------------------------------------------------------------
    -- Tasks
    --------------------------------------------------------------------------------------------

    ---@param tasks table[]
    ---@param waypoint boolean|nil waypoint tasks are always a ComboTask
    local function combo(tasks, waypoint)
        for i, task in ipairs(tasks) do
            task.number, task.auto, task.enabled = i, false, true
        end
        if #tasks == 1 and not waypoint then return tasks[1] end
        return { id = "ComboTask", params = { tasks = tasks } }
    end

    ---@param slot AIEscortSlot
    ---@param leader Unit
    local function escortTask(slot, leader)
        return {
            id = "Escort",
            params = {
                groupId = leader:getGroup():getID(),
                pos = pairCfg(slot, "pos"),
                lastWptIndexFlag = false,
                engagementDistMax = pairCfg(slot, "engage_dist"),
                targetTypes = pairCfg(slot, "targets"),
            }
        }
    end

    ---@param slot AIEscortSlot
    local function engageAirTask(slot)
        return {
            id = "EngageTargets",
            params = { maxDist = pairCfg(slot, "engage_dist"), targetTypes = pairCfg(slot, "targets"), priority = 0 }
        }
    end

    ---Escort until the time on station is over, then the rest of the route (home).
    ---@param slot AIEscortSlot
    ---@param leader Unit
    local function timedEscortTask(slot, leader)
        local remaining = math.max(60, cfg("max_duration") - (now() - (slot.launched_at or now())))
        return {
            id = "ControlledTask",
            params = { task = escortTask(slot, leader), stopCondition = { duration = remaining } }
        }
    end

    ---Landing waypoint at the airbase that sent the pair.
    ---@param base_name string|nil
    ---@param speed number
    local function landingPoint(base_name, speed)
        local zone = base_name and ZoneHandler.getFromName(base_name)
        local airbase = zone and zone.airbase_name and Airbase.getByName(zone.airbase_name)
        local point = (airbase and airbase:getPoint()) or (zone and zone.zone and zone.zone.point)
        if not point then return nil end
        return {
            type = AI.Task.WaypointType.LAND,
            action = "Landing",
            airdromeId = airbase and airbase:getID() or nil,
            x = point.x,
            y = point.z,
            alt = 0,
            alt_type = AI.Task.AltitudeType.RADIO,
            speed = speed,
        }
    end

    ---@param ctrl Controller
    ---@param helo boolean
    local function setPairOptions(ctrl, helo)
        if helo then
            ctrl:setOption(AI.Option.Air.id.ROE, AI.Option.Air.val.ROE.OPEN_FIRE)
        else
            ctrl:setOption(AI.Option.Air.id.PROHIBIT_AG, true)
            ctrl:setOption(AI.Option.Air.id.ROE, AI.Option.Air.val.ROE.WEAPON_FREE)
            ctrl:setOption(AI.Option.Air.id.JETT_TANKS_IF_EMPTY, true)
            ctrl:setOption(AI.Option.Air.id.PROHIBIT_JETT, true)
            ctrl:setOption(AI.Option.Air.id.MISSILE_ATTACK, AI.Option.Air.val.MISSILE_ATTACK.HALF_WAY_RMAX_NEZ)
            -- home when out of air-to-air missiles
            ctrl:setOption(AI.Option.Air.id.RTB_ON_OUT_OF_AMMO, ANY_MISSILE)
        end
        ctrl:setOption(AI.Option.Air.id.REACTION_ON_THREAT, AI.Option.Air.val.REACTION_ON_THREAT.EVADE_FIRE)
        ctrl:setOption(AI.Option.Air.id.RTB_ON_BINGO, true)
    end

    ---Fighters out of parking: take off, climb out, escort the player, land at home.
    ---@param slot AIEscortSlot
    local function taskFighters(slot)
        if slot.closed then return end
        local grp = slot.group_name and Group.getByName(slot.group_name)
        local leader = leaderUnit(slot)
        if not (alive(grp) and leader) then return end
        local lead = grp:getUnit(1)
        if not alive(lead) then return end

        local pos = lead:getPoint()
        local lp = leader:getPoint()
        local points = {}
        if lead:inAir() then
            -- air-spawned (no parking): straight to the escort
            table.insert(points, {
                type = AI.Task.WaypointType.TURNING_POINT,
                action = AI.Task.WaypointType.TURNING_POINT,
                x = pos.x, y = pos.z, alt = pos.y, alt_type = AI.Task.AltitudeType.BARO, speed = 220,
                task = combo({ timedEscortTask(slot, leader) }, true),
            })
        else
            table.insert(points, {
                type = AI.Task.WaypointType.TAKEOFF,
                action = AI.Task.TurnMethod.FIN_POINT,
                x = pos.x, y = pos.z, alt_type = AI.Task.AltitudeType.RADIO,
            })
            -- climb out 5 km towards the player, the escort starts there
            local dx, dz = lp.x - pos.x, lp.z - pos.z
            local len = math.max(1, math.sqrt(dx * dx + dz * dz))
            table.insert(points, {
                type = AI.Task.WaypointType.TURNING_POINT,
                action = AI.Task.WaypointType.TURNING_POINT,
                x = pos.x + dx / len * 5000, y = pos.z + dz / len * 5000,
                alt = 1500, alt_type = AI.Task.AltitudeType.RADIO, speed = 220,
                task = combo({ timedEscortTask(slot, leader) }, true),
            })
        end
        local land_point = landingPoint(slot.base_name, 220)
        if land_point then table.insert(points, land_point) end

        local ctrl = grp:getController()
        ctrl:setTask({ id = "Mission", params = { route = { airborne = true, points = points } } })
        setPairOptions(ctrl, false)
        slot.state = "escorting"
    end

    --------------------------------------------------------------------------------------------
    -- Spawning
    --------------------------------------------------------------------------------------------

    ---@param slot AIEscortSlot
    ---@param base ZoneHandler
    ---@return string|nil group name
    local function spawnFighters(slot, base)
        local template_name = TaskManager.findGroupName(AITaskTypes.CAP, slot.side)
        local airbase = Airbase.getByName(base.airbase_name)
        if not (template_name and airbase) then return nil end
        local aircraft_type = WarehouseManager:getAircraftTypeForTask(slot.side, AITaskTypes.CAP)

        -- Also called by the air-spawn fallback with the replacement group
        local function register(grp)
            EnrouteManager:add({
                to_zone = base,
                from_zone = base,
                side = slot.side,
                group_name = grp.name,
                ai_task_type = AITaskTypes.AI_ESCORT,
                aircraft_type = aircraft_type,
                aircraft_count = 2,
            })
            if slot.closed then
                -- the escort ended before the replacement appeared
                AIEscort.sendHome(grp.name, base.name, false, true)
                return
            end
            slot.group_name = grp.name
            timer.scheduleFunction(function()
                local ok, err = pcall(taskFighters, slot)
                if not ok then log("tasking failed: " .. tostring(err)) end
            end, nil, now() + 12)
        end

        local grp = TaskManager:spawnAIFlightFromParking(template_name, airbase, register)
        if not grp then return nil end
        register(grp)
        slot.type_name = aircraft_type
        return grp.name
    end

    local helo_serial = 0

    ---Attack helicopters started in the air next to the airbase.
    ---@param slot AIEscortSlot
    ---@param base ZoneHandler
    ---@param leader Unit
    ---@return string|nil group name
    local function spawnHelicopters(slot, base, leader)
        local def = heloDef(slot.side)
        local airbase = Airbase.getByName(base.airbase_name)
        if not (def and airbase) then return nil end

        local bp = airbase:getPoint()
        local lp = leader:getPoint()
        local dx, dz = lp.x - bp.x, lp.z - bp.z
        local len = math.max(1, math.sqrt(dx * dx + dz * dz))
        local ux, uz = dx / len, dz / len
        local start = { x = bp.x + ux * 800, z = bp.z + uz * 800 }
        local heading = math.atan2(uz, ux)
        if heading < 0 then heading = heading + 2 * math.pi end
        local height, speed = heloCfg("height"), heloCfg("speed")

        helo_serial = helo_serial + 1
        local name = string.format("AI Escort %s %d-%d", utils.coalitionToString(slot.side), math.floor(now()), helo_serial)

        local pylons = {}
        for i, clsid in ipairs(def.pylons or {}) do pylons[i] = { CLSID = clsid } end
        local units = {}
        for i = 1, 2 do
            units[i] = {
                type = def.type,
                name = name .. " unit" .. i,
                skill = "High",
                x = start.x + (i - 1) * 40,
                y = start.z + (i - 1) * 40,
                alt = height,
                alt_type = "RADIO",
                speed = speed,
                heading = heading,
                payload = { pylons = pylons, fuel = def.fuel or 1000, flare = def.flare or 0, chaff = def.chaff or 0, gun = 100 },
            }
        end

        local points = {
            {
                type = AI.Task.WaypointType.TURNING_POINT,
                action = AI.Task.WaypointType.TURNING_POINT,
                x = start.x, y = start.z, alt = height, alt_type = "RADIO", speed = speed,
                task = combo({ timedEscortTask(slot, leader) }, true),
            },
        }
        local land_point = landingPoint(base.name, speed)
        if land_point then table.insert(points, land_point) end

        local spawned = mist.dynAdd({
            name = name,
            task = "CAS",
            category = Group.Category.HELICOPTER,
            country = leader:getCountry(),
            units = units,
            route = { points = points },
        })
        if not spawned then return nil end

        -- Air starts do not draw on the warehouse: take the two airframes off it
        local warehouse = airbase:getWarehouse()
        if warehouse then warehouse:removeItem(def.type, 2) end

        EnrouteManager:add({
            to_zone = base,
            from_zone = base,
            side = slot.side,
            group_name = spawned.name,
            ai_task_type = AITaskTypes.AI_ESCORT,
            aircraft_type = def.type,
            aircraft_count = 2,
        })
        timer.scheduleFunction(function()
            local grp = Group.getByName(spawned.name)
            if alive(grp) then pcall(setPairOptions, grp:getController(), true) end
        end, nil, now() + 2)

        slot.type_name = def.type
        slot.state = "escorting"
        return spawned.name
    end

    --------------------------------------------------------------------------------------------
    -- Menu
    --------------------------------------------------------------------------------------------

    local ORDERS = {
        { "Status", "status" },
        { "Rejoin", "rejoin" },
        { "Hold here", "hold" },
        { "Help with my target", "assist" },
        { "Go home", "home" },
    }

    ---The orders live in F10 > Request Tasking (rebuilt here when the pair launches or leaves), so the
    ---menu is tracked and cleaned up with the rest of the tasking menu.
    ---@param slot AIEscortSlot
    local function refreshTaskingMenu(slot)
        local leader = leaderUnit(slot)
        local grp = leader and leader:getGroup()
        if grp then CommandHandler.initTaskingRequests(grp) end
    end

    --------------------------------------------------------------------------------------------
    -- Slots
    --------------------------------------------------------------------------------------------

    ---@param unit Unit
    ---@param manual boolean
    ---@return AIEscortSlot
    local function newSlot(unit, manual)
        ---@type AIEscortSlot
        local slot = {
            side = unit:getCoalition(),
            leader = unit:getPlayerName(),
            leader_unit = unit:getName(),
            manual = manual,
            helo = wantsHelo(unit),
            launch_at = now(),
        }
        table.insert(AIEscort.slots, slot)
        return slot
    end

    ---A pair goes home and is removed there. scrap: a pair that never left the ramp is removed at once.
    ---@param group_name string
    ---@param base_name string|nil
    ---@param helo boolean
    ---@param scrap boolean
    function AIEscort.sendHome(group_name, base_name, helo, scrap)
        local grp = Group.getByName(group_name)
        if not (alive(grp) and grp:getSize() > 0) then
            EnrouteManager:remove(group_name)
            return
        end
        local lead = grp:getUnit(1)
        if scrap and not helo and not lead:inAir() then
            -- still on the ramp: give back the airframes, the CAP payload DCS took at the parking
            -- spawn and the supplies, and remove it
            local zone = base_name and ZoneHandler.getFromName(base_name)
            local airbase = zone and zone.airbase_name and Airbase.getByName(zone.airbase_name)
            local warehouse = airbase and airbase:getWarehouse()
            if warehouse then
                warehouse:addItem(lead:getTypeName(), grp:getSize())
                local payload = WarehouseManager:getAIPayload(grp:getCoalition(), AITaskTypes.CAP)
                for wpn_id, amount in pairs(payload or {}) do
                    if WarehouseManager.isWarehouseTrackable(wpn_id) then warehouse:addItem(wpn_id, amount) end
                end
            end
            if zone then
                local cap = suppliesCap(zone)
                local supplies = (zone.local_supplies or 0) + AIEscort.cost()
                zone.local_supplies = cap > 0 and math.min(supplies, cap) or supplies
            end
            EnrouteManager:remove(group_name)
            grp:destroy()
            log(group_name .. " removed before take-off")
            return
        end

        local pos = lead:getPoint()
        local ground = land.getHeight({ x = pos.x, y = pos.z })
        local speed = helo and heloCfg("speed") or 220
        local alt = helo and (ground + heloCfg("height")) or math.max(pos.y, ground + 1500)
        local points = {
            {
                type = AI.Task.WaypointType.TURNING_POINT,
                action = AI.Task.WaypointType.TURNING_POINT,
                x = pos.x, y = pos.z, alt = alt, alt_type = AI.Task.AltitudeType.BARO, speed = speed,
            },
        }
        local land_point = landingPoint(base_name, speed)
        if land_point then table.insert(points, land_point) end
        local ok, err = pcall(function()
            grp:getController():setTask({ id = "Mission", params = { route = { airborne = true, points = points } } })
        end)
        if not ok then
            log("could not send " .. group_name .. " home: " .. tostring(err))
            EnrouteManager:remove(group_name)
            grp:destroy()
            return
        end
        table.insert(AIEscort.returning, {
            group_name = group_name, base_name = base_name, side = grp:getCoalition(), helo = helo, since = now(),
        })
    end

    ---@param slot AIEscortSlot
    ---@param why string|nil told to the player
    function AIEscort.closeSlot(slot, why)
        if slot.closed then return end
        slot.closed = true
        for i = #AIEscort.slots, 1, -1 do
            if AIEscort.slots[i] == slot then table.remove(AIEscort.slots, i) end
        end
        if slot.group_name then
            AIEscort.sendHome(slot.group_name, slot.base_name, slot.helo, not slot.pair_airborne)
        end
        -- a launched pair had replaced the request entry with the orders: put the request back
        if slot.launched_at then refreshTaskingMenu(slot) end
        if why then
            local leader = leaderUnit(slot)
            if leader then tell(leader, "AI escort: " .. why .. ".", 10) end
        end
        log(string.format("escort of %s closed (%s)", tostring(slot.leader), tostring(why or "player gone")))
    end

    ---@param slot AIEscortSlot
    ---@param why string
    local function refuse(slot, why)
        local leader = leaderUnit(slot)
        if leader then
            if slot.manual then
                tell(leader, "Request rejected, AI escort unavailable: " .. why .. ".", 10)
            else
                tell(leader, "No AI escort: " .. why .. ".", 10)
            end
        end
        log(string.format("escort for %s refused: %s", tostring(slot.leader), why))
        slot.closed = true
        for i = #AIEscort.slots, 1, -1 do
            if AIEscort.slots[i] == slot then table.remove(AIEscort.slots, i) end
        end
        return false
    end

    ---A pilot took the Escort operation offered for this player's operation.
    ---@param slot AIEscortSlot
    ---@return boolean
    local function pilotEscorting(slot)
        if not (slot.op and slot.mgr) then return false end
        for _, op in ipairs(slot.mgr.active_operations) do
            if op.type == OperationTypes.ESCORT and op.escort_source == "PLAYER"
            and op.escorted_op_code == slot.op.code and op.status == OperationStatus.ACTIVE then
                return true
            end
        end
        return false
    end

    ---Pay for, spawn and task the pair. The player must be airborne.
    ---@param slot AIEscortSlot
    ---@return boolean
    function AIEscort.launch(slot)
        local leader = leaderUnit(slot)
        if not leader then return false end

        if AIEscort.activeCount(slot.side) >= cfg("max_active_per_side") then
            return refuse(slot, "all the escort pairs of your side are already out")
        end
        if slot.helo and not EraSystem.isHelicopterEraCapable() then
            return refuse(slot, "no escort helicopters in this era")
        end
        if not slot.helo and not EraSystem.isTaskTypeAllowed(AITaskTypes.CAP) then
            return refuse(slot, "no escort fighters in this era")
        end

        local keep_share = slot.manual and 0 or cfg("keep_supplies_share")
        local base, why = AIEscort.findSource(slot.side, leader:getPoint(), slot.helo, keep_share)
        if not base then return refuse(slot, why) end

        slot.base_name = base.name
        slot.launched_at = now()
        local group_name
        if slot.helo then
            group_name = spawnHelicopters(slot, base, leader)
            slot.pair_airborne = group_name ~= nil
        else
            group_name = spawnFighters(slot, base)
        end
        if not group_name then
            slot.base_name, slot.launched_at = nil, nil
            return refuse(slot, "the flight could not be spawned at " .. base.name)
        end
        slot.group_name = group_name

        local cost = AIEscort.cost()
        base.local_supplies = math.max((base.local_supplies or 0) - cost, 0)

        refreshTaskingMenu(slot)
        local what = slot.helo and "helicopters" or "fighters"
        local text = string.format("AI escort: two %s %s launched from %s (%d supplies used). They join you and stay %s.",
            tostring(slot.type_name or ""), what, base.name, cost,
            slot.op and "until your operation ends" or string.format("up to %d minutes", math.floor(cfg("max_duration") / 60)))
        if cfg("orders_menu") ~= false then text = text .. "\nOrders: F10 > Request Tasking > AI Escort Orders." end
        tell(leader, text, 15, "radio_beep3.ogg")
        log(string.format("%s (%s x2) for %s from %s, %d supplies", group_name, tostring(slot.type_name), slot.leader, base.name, cost))
        return true
    end

    --------------------------------------------------------------------------------------------
    -- Orders
    --------------------------------------------------------------------------------------------

    ---@param slot AIEscortSlot
    ---@param grp Group
    ---@param state string
    local function orbitHere(slot, grp, state)
        local lead = grp:getUnit(1)
        local pos = lead:getPoint()
        local ground = land.getHeight({ x = pos.x, y = pos.z })
        local alt = slot.helo and (ground + heloCfg("height")) or math.max(pos.y, ground + 1500)
        local orbit = {
            id = "Orbit",
            params = { pattern = "Circle", point = { x = pos.x, y = pos.z }, speed = slot.helo and 35 or 200, altitude = alt }
        }
        grp:getController():setTask(combo({ engageAirTask(slot), orbit }))
        slot.state = state
    end

    ---@param slot AIEscortSlot
    ---@param grp Group
    ---@param leader Unit
    local function rejoin(slot, grp, leader)
        local ctrl = grp:getController()
        setPairOptions(ctrl, slot.helo)
        ctrl:setTask(escortTask(slot, leader))
        slot.state = "escorting"
    end

    local STATE_TEXT = {
        escorting = "escorting you",
        holding = "holding",
        ground_hold = "holding overhead while you are on the ground",
        helping = "with you, weapons free",
    }

    ---An order from the F10 menu.
    ---@param slot AIEscortSlot
    ---@param order string "status", "rejoin", "hold", "assist", "home"
    function AIEscort.order(slot, order)
        local leader = leaderUnit(slot)
        if not leader then return end
        local grp = slot.group_name and Group.getByName(slot.group_name)
        if slot.closed or not alive(grp) then
            tell(leader, "You have no AI escort.", 6)
            return
        end

        if order == "status" then
            local lead = grp:getUnit(1)
            local dist = alive(lead) and mist.utils.get2DDist(lead:getPoint(), leader:getPoint()) or 0
            local left = math.max(0, cfg("max_duration") - (now() - slot.launched_at))
            local state = slot.pair_airborne and (STATE_TEXT[slot.state] or "escorting you") or "starting up"
            tell(leader, string.format("AI escort: %d x %s from %s, %s, %d km from you, %d minutes left.",
                grp:getSize(), tostring(slot.type_name), tostring(slot.base_name), state, km(dist), math.floor(left / 60)), 12)
            return
        end
        if order == "home" then
            AIEscort.closeSlot(slot, "heading home")
            return
        end
        if not slot.pair_airborne then
            tell(leader, "AI escort: still starting up, they join you as soon as they are airborne.", 8)
            return
        end

        if order == "rejoin" then
            rejoin(slot, grp, leader)
            tell(leader, "AI escort: rejoining.", 6)
        elseif order == "hold" then
            orbitHere(slot, grp, "holding")
            tell(leader, "AI escort: holding here and keeping the sky clear. Order them to rejoin when you need them.", 8)
        elseif order == "assist" then
            local ctrl = grp:getController()
            ctrl:setOption(AI.Option.Air.id.ROE, AI.Option.Air.val.ROE.WEAPON_FREE)
            local tasks = { engageAirTask(slot) }
            local answer = "AI escort: with you, weapons free."
            local target_point = slot.op and slot.mgr and slot.mgr:getOperationTargetPoint(slot.op)
            if not slot.helo then
                answer = "AI escort: with you to the target, weapons free. We carry air-to-air only: the ground targets are yours."
            elseif target_point then
                local ground_types = heloCfg("assist_targets")
                table.insert(tasks, {
                    id = "EngageTargetsInZone",
                    params = {
                        point = { x = target_point.x, y = target_point.z },
                        zoneRadius = heloCfg("assist_radius"),
                        targetTypes = ground_types,
                        priority = 1,
                    }
                })
                answer = "AI escort: with you to the target, weapons free on what stands there."
            end
            table.insert(tasks, escortTask(slot, leader))
            ctrl:setTask(combo(tasks))
            slot.state = "helping"
            tell(leader, answer, 8)
        end
    end

    --------------------------------------------------------------------------------------------
    -- Requests
    --------------------------------------------------------------------------------------------

    ---@param unit Unit
    ---@return boolean
    function AIEscort.canRequest(unit)
        if not alive(unit) or cfg("request") == false then return false end
        return utils.tableContains(cfg("request_types") or {}, unit:getTypeName())
    end

    ---F10 > Request Tasking entry for this player, or nil (CommandHandler.initTaskingRequests):
    ---the escort's orders while a pair is out, the request otherwise.
    ---@param unit Unit
    ---@return table|nil
    function AIEscort.taskingMenuItem(unit)
        local slot = alive(unit) and unit:getPlayerName() and AIEscort.slotOfPlayer(unit:getPlayerName())
        if slot and slot.group_name and cfg("orders_menu") ~= false then
            local orders = {}
            for _, entry in ipairs(ORDERS) do
                table.insert(orders, {
                    name = entry[1],
                    func = function()
                        local ok, err = pcall(AIEscort.order, slot, entry[2])
                        if not ok then log("order failed: " .. tostring(err)) end
                    end,
                })
            end
            return { name = "AI Escort Orders", submenu = orders }
        end
        if not AIEscort.canRequest(unit) then return nil end
        return {
            name = "Request AI Escort (" .. AIEscort.cost() .. ")",
            func = function()
                local ok, err = pcall(AIEscort.request, unit)
                if not ok then log("request failed: " .. tostring(err)) end
            end,
            arg = nil,
        }
    end

    ---@param unit Unit
    function AIEscort.request(unit)
        if not alive(unit) or not unit:getPlayerName() then return end
        local gr_id = unit:getGroup():getID()
        local side = unit:getCoalition()
        local function reject(text)
            trigger.action.outTextForGroup(gr_id, "Request rejected, " .. text, 10)
            trigger.action.outSoundForGroup(gr_id, "Radio squelch.ogg")
        end

        if not AIEscort.canRequest(unit) then return reject("no AI escort for your aircraft type.") end
        if AIEscort.slotOfPlayer(unit:getPlayerName()) then return reject("you already have an AI escort.") end
        if AIEscort.activeCount(side) >= cfg("max_active_per_side") then
            return reject("all the escort pairs of your side are already out.")
        end

        local required = (Config.tasking_requirements and Config.tasking_requirements.comms_zones_required_for_cap) or 0
        local comms = (side == coalition.side.BLUE and stats.blue_comms_antennas or stats.red_comms_antennas) or 0
        if comms < required then
            return reject("AI escort requires " .. comms .. "/" .. required .. " active COMMS towers.")
        end

        local helo = wantsHelo(unit)
        if helo and not EraSystem.isHelicopterEraCapable() then return reject("no escort helicopters in this era.") end
        if not helo and not EraSystem.isTaskTypeAllowed(AITaskTypes.CAP) then return reject("no escort fighters in this era.") end

        local base, why = AIEscort.findSource(side, unit:getPoint(), helo, 0)
        if not base then return reject(why .. ".") end

        local slot = newSlot(unit, true)
        if unit:inAir() then
            AIEscort.launch(slot)
        else
            trigger.action.outTextForGroup(gr_id, string.format(
                "Request accepted, an AI escort pair launches from %s once you are airborne (%d supplies).", base.name, AIEscort.cost()), 10)
            trigger.action.outSoundForGroup(gr_id, "Radio squelch.ogg")
        end
    end

    --------------------------------------------------------------------------------------------
    -- Automatic escort
    --------------------------------------------------------------------------------------------

    ---A player operation just became active.
    ---@param mgr OperationManager
    ---@param op Operation
    function AIEscort.onOperationStarted(mgr, op)
        if op.type == OperationTypes.ESCORT then return end
        local unit = op.assigned_unit_name and Unit.getByName(op.assigned_unit_name)
        if not alive(unit) or not unit:getPlayerName() then return end
        if AIEscort.slotOfPlayer(unit:getPlayerName()) then return end

        local risky, reason = AIEscort.atRisk(mgr, op, unit)
        if not risky then return end

        local helo = wantsHelo(unit)
        local base, why = AIEscort.findSource(mgr.side, unit:getPoint(), helo, cfg("keep_supplies_share"))
        if not base then
            tell(unit, "AI ESCORT: " .. reason .. ".\nNo AI escort available: " .. why .. ".", 15)
            return
        end

        local slot = newSlot(unit, false)
        slot.op, slot.mgr = op, mgr
        local grace = 0
        if mgr.isEscortableTaskType and mgr:isEscortableTaskType(op.type) then
            grace = cfg("human_grace")
        end
        slot.launch_at = now() + grace

        local lines = { "AI ESCORT: " .. reason .. "." }
        table.insert(lines, string.format("Two %s from %s join you once you are airborne (%d supplies).",
            helo and "attack helicopters" or "fighters", base.name, AIEscort.cost()))
        if grace > 0 then
            table.insert(lines, "If a pilot takes the Escort operation for you first, the AI pair stays home.")
        end
        tell(unit, table.concat(lines, "\n"), 15, "radio_beep3.ogg")
        log(string.format("escort slot for %s on %s: %s", slot.leader, tostring(op.operation_name), reason))
    end

    local function scanOperations()
        if cfg("auto") == false then return end
        for _, mgr in ipairs((OperationManager and OperationManager.instances) or {}) do
            for _, op in ipairs(mgr.active_operations or {}) do
                if not seen_ops[op] then
                    seen_ops[op] = true
                    if op.status == OperationStatus.ACTIVE then
                        local ok, err = pcall(AIEscort.onOperationStarted, mgr, op)
                        if not ok then log("operation check failed: " .. tostring(err)) end
                    end
                end
            end
        end
    end

    --------------------------------------------------------------------------------------------
    -- Tick
    --------------------------------------------------------------------------------------------

    ---@param slot AIEscortSlot
    function AIEscort.updateSlot(slot)
        local leader = leaderUnit(slot)
        if not leader then
            AIEscort.closeSlot(slot, nil)
            return
        end
        if slot.op and not (slot.mgr:isOperationActive(slot.op) and slot.op.status == OperationStatus.ACTIVE) then
            AIEscort.closeSlot(slot, slot.group_name and "your operation has ended, the pair is heading home" or nil)
            return
        end

        if not slot.group_name then
            -- waiting for the player to get airborne
            if now() >= slot.launch_at and leader:inAir() then
                if pilotEscorting(slot) then
                    refuse(slot, "a pilot is escorting you")
                    return
                end
                AIEscort.launch(slot)
            end
            return
        end

        local grp = Group.getByName(slot.group_name)
        if not (alive(grp) and grp:getSize() > 0) then
            -- the parking spawn may still be falling back to an air start
            if now() - (slot.launched_at or 0) < 10 then return end
            slot.group_name = nil
            tell(leader, "AI escort: your escort pair is gone.", 10)
            AIEscort.closeSlot(slot, nil)
            return
        end

        local lead = grp:getUnit(1)
        if alive(lead) and lead:inAir() then slot.pair_airborne = true end

        if now() - slot.launched_at >= cfg("max_duration") then
            AIEscort.closeSlot(slot, "time on station is over, the pair is heading home")
            return
        end

        if not leader:inAir() then
            slot.ground_since = slot.ground_since or now()
            if now() - slot.ground_since >= cfg("ground_release") then
                AIEscort.closeSlot(slot, "you stayed on the ground, the pair is heading home")
                return
            end
            -- stay off the runway: orbit overhead until the player is airborne again
            if slot.pair_airborne and slot.state ~= "holding" and slot.state ~= "ground_hold" then
                orbitHere(slot, grp, "ground_hold")
                tell(leader, "AI escort: holding overhead while you are on the ground.", 8)
            end
        else
            slot.ground_since = nil
            if slot.state == "ground_hold" then
                rejoin(slot, grp, leader)
                tell(leader, "AI escort: rejoining.", 6)
            end
        end
    end

    local function updateReturning()
        local t = now()
        for i = #AIEscort.returning, 1, -1 do
            local r = AIEscort.returning[i]
            local grp = Group.getByName(r.group_name)
            if not (alive(grp) and grp:getSize() > 0) then
                EnrouteManager:remove(r.group_name)
                table.remove(AIEscort.returning, i)
            elseif t - r.since >= cfg("return_timeout") then
                log(r.group_name .. " did not make it home in time, removed")
                EnrouteManager:remove(r.group_name)
                grp:destroy()
                table.remove(AIEscort.returning, i)
            elseif r.helo then
                -- fixed-wing pairs are removed by EnrouteManager once landed; helicopters here
                local lead = grp:getUnit(1)
                if alive(lead) and not lead:inAir() then
                    r.ground_since = r.ground_since or t
                    if t - r.ground_since >= 20 then
                        EnrouteManager:remove(r.group_name)
                        grp:destroy()
                        table.remove(AIEscort.returning, i)
                    end
                else
                    r.ground_since = nil
                end
            end
        end
    end

    function AIEscort.tick()
        scanOperations()
        for i = #AIEscort.slots, 1, -1 do
            local slot = AIEscort.slots[i]
            if slot then
                local ok, err = pcall(AIEscort.updateSlot, slot)
                if not ok then
                    log("update failed: " .. tostring(err))
                    local closed, close_err = pcall(AIEscort.closeSlot, slot, nil)
                    if not closed then
                        log("close failed: " .. tostring(close_err))
                        -- drop it anyway so that it stops counting against the side limit
                        slot.closed = true
                        for j = #AIEscort.slots, 1, -1 do
                            if AIEscort.slots[j] == slot then table.remove(AIEscort.slots, j) end
                        end
                    end
                end
            end
        end
        local ok, err = pcall(updateReturning)
        if not ok then log("return check failed: " .. tostring(err)) end
    end

    timer.scheduleFunction(function(_, t)
        local ok, err = pcall(AIEscort.tick)
        if not ok then log("tick failed: " .. tostring(err)) end
        return t + TICK_INTERVAL
    end, nil, timer.getTime() + 31)
end
