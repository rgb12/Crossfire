ctld = {}

ctld.load_cooldown_seconds = 1  -- Cooldown between load commands per player
ctld.player_cooldowns = {}  -- store for player cooldowns

---@enum AssetTypes
ctld.AssetTypes = {
    TROOPS = "Troops",
    CARGO_CRATES = "CARGO_CRATES",
    VEHICLES = "Vehicles",
    SAM = "SAM",
    STATIC = "STATIC"
}

---@class acft_limits
---@field aircraft_type string
---@field max_parts number
---@field max_troops number
---@field weight_limit number

---@type acft_limits[]
ctld.aircraft_limits = {
    {aircraft_type = "UH-1H",       max_parts = 2,  max_troops = 8, weight_limit = 2000},
    {aircraft_type = "Mi-8MT",      max_parts = 3,  max_troops = 12, weight_limit = 2000},
    {aircraft_type = "Mi-24P",     max_parts = 2,  max_troops = 8, weight_limit = 2500},
    {aircraft_type = "CH-47Fbl1",   max_parts = 6,  max_troops = 30, weight_limit = 10000},
    {aircraft_type = "C-130J-30",   max_parts = 12, max_troops = 60, weight_limit = 20000},
    {aircraft_type = "SA342L",     max_parts = 1,  max_troops = 4, weight_limit = 800},
    {aircraft_type = "SA342M",     max_parts = 1,  max_troops = 4, weight_limit = 800},
    {aircraft_type = "SA342Mistral",max_parts = 1,  max_troops = 4, weight_limit = 800},
    {aircraft_type = "SA342Minigun",max_parts = 1,  max_troops = 4, weight_limit = 800},
    {aircraft_type = "UH-60L",      max_parts = 2,  max_troops = 8, weight_limit = 2000},
}

---@class Asset
---@field unit_name string|nil
---@field group_name string|nil
---@field asset_name string
---@field type AssetTypes
---@field point vec3
---@field coalition any
---@field is_group boolean|nil
---@field unit_count number|nil
---@field category string|nil
---@field shape_name string|nil

---@class SupplyContainer
---@field id number
---@field number number shown to players as "Container #1"
---@field part part
---@field supplies number
---@field side coalition.side side that last put it down
---@field name string|nil
---@field point vec3|nil
---@field heading number|nil
---@field bought_point vec3|nil
---@field is_on_ground boolean
---@field carrier_id number|nil unit id of the aircraft carrying it
---@field missing_checks number
---@field spawned_time number mission time its DCS object was created
---@field unloaded_checks number|nil set once it has been in a C-130

---@type SupplyContainer[]
ctld.supply_containers = {}

---@type table<string,number>
ctld.c130_spawn_times = {}

---@type table<number,number[]>
ctld.container_mark_ids = {}

---@type table<number,string>
ctld.drawn_container_piles = {}

---@type Asset[]
ctld.placed_assets = {} -- store for persistence, save function will check all units and statics are alive before saving



-- Tracks operation load actions by unit id.
-- [unit_id] = { [part_name] = count }
---@class AirliftOperationTracking
---@field operation_type OperationTypes,
---@field load_zone_name string
---@field target_zone_name string
---@field manifest Manifest
---@field loaded_parts table<string,number>

---@type table<number,AirliftOperationTracking>
ctld.airlift_operation_tracking = {}

---@class OperationContext
---@field operation_id string|nil
---@field operation_type OperationTypes|nil
---@field load_zone_name string|nil
---@field target_zone_name string|nil

---@type table<number,OperationContext>
ctld.operation_contexts = {}

---@class OperationAsset
---@field unit_name string
---@field part_name string
---@field object_type string
---@field point vec3|nil
---@field coalition any|nil
---@field operation_id string|nil

---@type table<string,OperationAsset[]>
ctld.operation_assets = {}

---@class ConstructedFARP
---@field farp_name string
---@field point vec3
---@field coalition any
---@field linked_zone ZoneHandler|nil
---@field display_name string|nil
---@field mark_id any|nil
---@field linked_group string|nil FARP defence vehicle group spawned on construction

---@type ConstructedFARP[]
ctld.FARPs = {} -- store for persistence


ctld.dynamic_cargo_capable_units = {
    -- "CH-47Fbl1",
    -- "UH-1H",
    -- "Mi-8MT",
    -- "Mi-24P",
    "C-130J-30"
}

---@class ctld_user
---@field parts part[]
---@field unit Unit
---@field is_dynamic_cargo boolean

---@type ctld_user[]
ctld.users = {}


ctld.nextGroupId = 1
ctld.getNextGroupId = function()
    ctld.nextGroupId = ctld.nextGroupId + 1
    return ctld.nextGroupId
end


---@class part
---@field name string
---@field desc string
---@field weight number
---@field type string
---@field crates_required number|nil
---@field group_requirement string|nil
---@field can_move boolean|nil
---@field req_supplies number|nil
---@field supply_amount number|nil
---@field squad_id string|nil
---@field troop_slots number|nil
---@field cargo_slots number|nil
---@field static_type string|nil
---@field container SupplyContainer|nil

---@type part[]
ctld.parts = {
    {name = "Hawk ln",          desc = "HAWK Launcher",       weight = 2000, type = ctld.AssetTypes.SAM, group_requirement = "Hawk Battery", req_supplies = 100},
    {name = "Hawk tr",          desc = "HAWK Track Radar",    weight = 500, type = ctld.AssetTypes.SAM, group_requirement = "Hawk Battery", req_supplies = 400},
    {name = "Hawk sr",          desc = "HAWK Search Radar",   weight = 500, type = ctld.AssetTypes.SAM, group_requirement = "Hawk Battery", req_supplies = 400},
    {name = "Hawk pcp",         desc = "HAWK PCP",            weight = 200, type = ctld.AssetTypes.SAM, group_requirement = "Hawk Battery", req_supplies = 100},
    {name = "Hawk cwar",        desc = "HAWK CWAR",           weight = 200, type = ctld.AssetTypes.SAM, group_requirement = "Hawk Battery", req_supplies = 100},


    {name = "NASAMS_LN_C",          desc = "NASAMS Launcher 120C",       weight = 2000, type = ctld.AssetTypes.SAM, group_requirement = "NASAMS System", req_supplies = 100},
    {name = "NASAMS_Radar_MPQ64F1",          desc = "NASAMS Search/Track Radar",    weight = 500, type = ctld.AssetTypes.SAM, group_requirement = "NASAMS System", req_supplies = 400},
    {name = "NASAMS_Command_Post",          desc = "NASAMS Command Post",   weight = 500, type = ctld.AssetTypes.SAM, group_requirement = "NASAMS System", req_supplies = 50},

    {name = "Patriot ln", desc = "Patriot Launcher",    weight = 2000, type = ctld.AssetTypes.SAM, group_requirement = "Patriot Battery", req_supplies = 150},
    {name = "Patriot str", desc = "Patriot Radar", weight = 1000, type = ctld.AssetTypes.SAM, group_requirement = "Patriot Battery", req_supplies = 600},
    {name = "Patriot ECS", desc = "Patriot ECS", weight = 500, type = ctld.AssetTypes.SAM, group_requirement = "Patriot Battery", req_supplies = 150},
    {name = "Patriot AMG", desc = "Patriot AMG (optional)", weight = 500, type = ctld.AssetTypes.SAM, group_requirement = "Patriot Battery", req_supplies = 150},


    {name = "Soldier stinger",  desc = "Stinger",     weight = 100, type = ctld.AssetTypes.TROOPS, req_supplies = 5},
    {name = "Soldier M4 GRG", desc = "Soldier", weight = 100, type = ctld.AssetTypes.TROOPS, req_supplies = 5},
    {name = "Soldier M249", desc = "Soldier M249", weight = 100, type = ctld.AssetTypes.TROOPS, req_supplies = 5},
    {name = "Paratrooper RPG-16", desc = "Paratrooper RPG-16", weight = 100, type = ctld.AssetTypes.TROOPS, req_supplies = 5},


    {name = "M1097 Avenger", desc="M1097 Avenger", weight = 3900, type = ctld.AssetTypes.SAM, crates_required = 2, can_move = true, req_supplies = 300},
    {name = "Roland ADS", desc="Roland ADS", weight = 5000, type = ctld.AssetTypes.SAM, crates_required = 2, can_move = true, req_supplies = 400},
    {name = "Gepard", desc="Gepard AAA", weight = 5000, type = ctld.AssetTypes.SAM, crates_required = 2, can_move = true, req_supplies = 400},
    {name = "HEMTT_C-RAM_Phalanx", desc="LPWS C-RAM", weight = 7000, type = ctld.AssetTypes.SAM, crates_required = 3, can_move = true, req_supplies = 600},

    {name = "M1043 HMMWV Armament", desc="Humvee - MG", weight = 2000, type = ctld.AssetTypes.VEHICLES, can_move = true, req_supplies = 150},
    {name = "M1045 HMMWV TOW", desc="Humvee - TOW", weight = 2000, type = ctld.AssetTypes.VEHICLES, can_move = true, req_supplies = 200},
    {name = "MaxxPro_MRAP", desc="Light Tank - MRAP", weight = 14500, type = ctld.AssetTypes.VEHICLES, can_move = true, req_supplies = 300, crates_required = 2},

    {name = "LAV-25", desc="Med Tank - LAV-25", weight = 12800, type = ctld.AssetTypes.VEHICLES, can_move = true, req_supplies = 100, crates_required = 3},

    {name = "M-1 Abrams", desc="Heavy Tank - Abrams", weight = 10000, type = ctld.AssetTypes.VEHICLES, crates_required = 4, can_move = true, req_supplies = 150},

    {name = "Hummer", desc="Hummer - JTAC", weight = 1000, type = ctld.AssetTypes.VEHICLES, req_supplies = 50},
    {name = "M 818", desc="M-818 Ammo Truck", weight = 1000, type = ctld.AssetTypes.VEHICLES, req_supplies = 80},
    {name = "M978 HEMTT Tanker", desc="M978 HEMTT Tanker", weight = 1000, type = ctld.AssetTypes.VEHICLES, req_supplies = 80},

    {name = "FPS-117", desc="EWR Radar", weight = 10000, type = ctld.AssetTypes.VEHICLES, crates_required = 5, req_supplies = 800},

    {name = "MLRS", desc="MLRS", weight = 1000, type = ctld.AssetTypes.VEHICLES, can_move = true, req_supplies = 100},
    {name = "SpGH_Dana", desc="SpGH DANA", weight = 1000, type = ctld.AssetTypes.VEHICLES, can_move = true, req_supplies = 100},


    {name = "container_cargo",  desc = "Cargo Container",               weight = 1000, type = ctld.AssetTypes.CARGO_CRATES, req_supplies = 5},
    {name = "iso_container",    desc = "Large Container",     weight = 4000, type = ctld.AssetTypes.CARGO_CRATES, req_supplies = 5},
    {name = "iso_container_small",desc = "Small Container",   weight = 2000, type = ctld.AssetTypes.CARGO_CRATES, req_supplies = 5},
    {name = "M92_10Ft_Container",desc = "Clean Container",    weight = 1500, type = ctld.AssetTypes.CARGO_CRATES, req_supplies = 5},
    {name = "gbu_43b_airdrop",  desc = "MOAB",                 weight = 9000, type = ctld.AssetTypes.CARGO_CRATES},
    {name = "cds_barrels",     desc = "CDS Barrels",        weight = 200, type = ctld.AssetTypes.CARGO_CRATES, req_supplies = 5},
    --{name = "cds_crate",       desc = "CDS Crate",           weight = 200, type = ctld.AssetTypes.CARGO_CRATES},
}

InfantrySquads = {} do

    InfantrySquads.PREFIX = "squad_"   -- spawned group name prefix

    ---@type table<string, SquadState>
    InfantrySquads.active = {}

    ---@enum SquadIds
    InfantrySquads.SquadIds = {
        MORTAR   = "mortar",
        ENGINEER = "engineer",
        SABOTAGE = "sabotage",
    }

    ---@enum SquadRoles
    InfantrySquads.SquadRoles = {
        INFANTRY    = "INFANTRY",
        INFANTRY_AT = "INFANTRY_AT",
        MORTAR      = "MORTAR",
    }

    ---@enum Behaviours
    InfantrySquads.Behaviours = {
        MORTAR   = "mortar",
        ENGINEER = "engineer",
        SABOTAGE = "sabotage",
    }

    --- Static definition of a squad type (shape of each SQUAD_DEFS entry).
    ---@class SquadDef
    ---@field id SquadIds
    ---@field desc string
    ---@field roles SquadRoles[]
    ---@field behaviour Behaviours

    ---@class SquadConfig
    ---@field req_supplies number|nil
    ---@field troop_slots number|nil
    ---@field soldiers number|nil
    ---@field range number|nil
    ---@field fire_interval number|nil
    ---@field ammo number|nil
    ---@field production_ration number|nil
    ---@field duration number|nil
    ---@field can_destroy_comms boolean|nil

    ---@class SquadState
    ---@field squad_id SquadIds
    ---@field behaviour Behaviours
    ---@field side coalition.side
    ---@field group_name string
    ---@field zone_name string|nil
    ---@field ammo number|nil mortar rounds remaining
    ---@field next_fire number|nil for the next mortar shot
    ---@field expire_at number|nil

    InfantrySquads.SQUAD_DEFS = {
        {
            id = InfantrySquads.SquadIds.MORTAR,
            desc = "Mortar Team",
            roles = { InfantrySquads.SquadRoles.MORTAR, InfantrySquads.SquadRoles.INFANTRY, InfantrySquads.SquadRoles.INFANTRY, InfantrySquads.SquadRoles.INFANTRY },
            behaviour = InfantrySquads.Behaviours.MORTAR,
        },
        {
            id = InfantrySquads.SquadIds.ENGINEER,
            desc = "Engineers",
            roles = { InfantrySquads.SquadRoles.INFANTRY },
            behaviour = InfantrySquads.Behaviours.ENGINEER,
        },
        {
            id = InfantrySquads.SquadIds.SABOTAGE,
            desc = "Sabotage Squad",
            roles = { InfantrySquads.SquadRoles.INFANTRY_AT, InfantrySquads.SquadRoles.INFANTRY },
            behaviour = InfantrySquads.Behaviours.SABOTAGE,
        },
    }

    ---@param squad_id SquadIds
    ---@return SquadDef|nil def
    function InfantrySquads.getDef(squad_id)
        for _, def in ipairs(InfantrySquads.SQUAD_DEFS) do
            if def.id == squad_id then return def end
        end
        return nil
    end

    ---@param squad_id SquadIds
    ---@return SquadConfig cfg per-squad config block (Config.squads[squad_id]) or {}
    function InfantrySquads.cfg(squad_id)
        local squads = Config.squads or {}
        local block = squads[squad_id]
        if type(block) == "table" then return block end
        return {}
    end

    --- Country pool of the given coalition (from the era system selector).
    ---@param side coalition.side
    ---@return number[]
    local function countryPool(side)
        local selector = Config.era_system and Config.era_system.coalition_selector
        if selector and selector[side] then return selector[side] end
        return {}
    end

    ---@param role string
    ---@param pool number[]
    ---@return string|nil dcs_type
    local function pickTypeForRole(role, pool)
        local candidates = {}
        for _, country_id in ipairs(pool) do
            local entries = EraSystem.getGroundUnits({ role = role, country = country_id })
            for _, entry in ipairs(entries) do
                candidates[entry.type] = true
            end
        end
        local list = {}
        for dcs_type in pairs(candidates) do list[#list + 1] = dcs_type end
        if #list == 0 then return nil end
        return list[math.random(#list)]
    end

    --- True if every role the squad needs can be filled for this side+era.
    ---@param def table squad definition
    ---@param side coalition.side
    ---@return boolean
    function InfantrySquads.isAvailable(def, side)
        if not (Config.squads and Config.squads.enabled) then return false end
        local pool = countryPool(side)
        if #pool == 0 then return false end
        local seen = {}
        for _, role in ipairs(def.roles) do
            if not seen[role] then
                seen[role] = true
                if not pickTypeForRole(role, pool) then return false end
            end
        end
        return true
    end

    ---@param def table
    ---@param side coalition.side
    ---@return string[]|nil dcs_types (one per soldier) or nil if a role is unfillable
    function InfantrySquads.composeTypes(def, side)
        local cfg = InfantrySquads.cfg(def.id)
        local soldiers = cfg.soldiers or #def.roles
        local pool = countryPool(side)
        local types = {}
        for i = 1, soldiers do
            local role = def.roles[((i - 1) % #def.roles) + 1]
            local dcs_type = pickTypeForRole(role, pool)
            if not dcs_type then return nil end
            types[#types + 1] = dcs_type
        end
        return types
    end

    ---@param def table
    ---@param side coalition.side
    ---@param point vec3
    ---@return boolean ok, ZoneHandler|nil zone, string|nil err
    function InfantrySquads.validateDeploy(def, side, point)
        local b = def.behaviour

        if b == "engineer" then
            -- Must be inside a friendly LOGISTICS zone.
            for _, zone in ipairs(zones) do
                if zone.side == side and zone.zone_type == ZoneTypes.LOGISTICS
                and zone:isPointInsideZone(point) then
                    return true, zone, nil
                end
            end
            return false, nil, "Engineers must be deployed inside a coalition logistics zone."

        elseif b == "sabotage" then
            -- Within configured range of an ENEMY zone
            local cfg = InfantrySquads.cfg(def.id)
            local range = cfg.range or 2000
            local best, best_d
            for _, zone in ipairs(zones) do
                if zone.side ~= side and zone.side ~= coalition.side.NEUTRAL
                and (zone.zone_type == ZoneTypes.AIRBASE
                    or zone.zone_type == ZoneTypes.FARP
                    or zone.zone_type == ZoneTypes.LOGISTICS) then
                    local d = mist.utils.get2DDist(point, zone.zone.point)
                    if d <= range and (not best_d or d < best_d) then
                        best, best_d = zone, d
                    end
                end
            end
            if best then return true, best, nil end
            return false, nil, string.format(
                "Sabotage team must be deployed within %d m of an enemy supply zone (Airbase, FARP or Logistics).", range)
        end

        -- mortar: must have an enemy target in range. Checked here too (not just on
        -- CTLD unload) because dynamic cargo squads are carried natively and only
        -- pass through activation.
        local ok, err = InfantrySquads.checkDeployPoint(def, side, point)
        if not ok then return false, nil, err end
        return true, nil, nil
    end

    ---@param group_name string
    ---@return string|nil squad_id
    function InfantrySquads.squadIdFromGroupName(group_name)
        local marker = InfantrySquads.PREFIX
        local s = string.find(group_name, marker, 1, true)
        if not s then return nil end
        local rest = string.sub(group_name, s + #marker)        -- "<id>_<gid>"
        local id = string.match(rest, "^(%a+)_%d+$")
        return id
    end

    --- Heading (radians) from `point` toward the nearest enemy zone, or nil if none.
    ---@param point vec3
    ---@param side coalition.side
    ---@return number|nil heading_radians
    function InfantrySquads._headingToNearestEnemyZone(point, side)
        local enemy = utils.getEnemyCoalition(side)
        local target, best_d
        for _, zone in ipairs(zones) do
            if zone.side == enemy then
                local d = mist.utils.get2DDist(point, zone.zone.point)
                if not best_d or d < best_d then target, best_d = zone, d end
            end
        end
        if not target then return nil end
        ---@diagnostic disable-next-line: deprecated
        return math.atan2(target.zone.point.z - point.z, target.zone.point.x - point.x)
    end

    ---@param def SquadDef squad definition
    ---@param unit Unit deploying carrier
    ---@return string|nil group_name, string|nil err
    function InfantrySquads.spawnInactive(def, unit)
        local side = unit:getCoalition()
        local types = InfantrySquads.composeTypes(def, side)
        if not types or #types == 0 then
            return nil, "No era-eligible units to form this squad."
        end

        local base = ctld.getPointAt12Oclock(unit, ctld.getSecureDistanceFromUnit(unit))
        if unit:getTypeName() == "C-130J-30" then
            base = ctld.getPointAt6Oclock(unit, ctld.getSecureDistanceFromUnit(unit))
        end

        local heading = mist.getHeading(unit) or 0
        if def.behaviour == InfantrySquads.Behaviours.MORTAR then
            local h = InfantrySquads._headingToNearestEnemyZone(base, side)
            if h then heading = h end
        end

        local group_name = Config.ctld.packed_asset_prefix .. InfantrySquads.PREFIX
            .. def.id .. "_" .. ctld.getNextGroupId()

        local units_spec = {}
        for i, dcs_type in ipairs(types) do
            local u_id = mist.getNextUnitId()
            local a = (i / #types) * 2 * math.pi
            units_spec[i] = {
                type = dcs_type,
                unitId = u_id,
                name = group_name .. "_u" .. i .. "_" .. u_id,
                x = base.x + 6 * math.cos(a),
                y = base.z + 6 * math.sin(a),
                heading = heading,
            }
        end

        local spawned = mist.dynAdd({
            units = units_spec,
            groupName = group_name,
            country = unit:getCountry(),
            category = Group.Category.GROUND,
        })
        if not spawned then return nil, "Failed to spawn squad." end

        local op_context = ctld.fetchOperationContextForUnit(unit)
        if op_context and op_context.operation_id then
            ctld.registerOperationAsset(op_context.operation_id, {
                unit_name = group_name,
                part_name = def.id,
                point = base,
                object_type = "group",
                coalition = side,
            })
        end

        return group_name, nil
    end

    ---@param group_name string
    ---@return boolean ok, string|nil message
    function InfantrySquads.activate(group_name)
        if InfantrySquads.active[group_name] then
            return false, "Squad already active."
        end
        local gr = Group.getByName(group_name)
        if not (gr and gr:isExist() and gr:getSize() > 0) then
            return false, "Squad group not found."
        end
        local squad_id = InfantrySquads.squadIdFromGroupName(group_name)
        local def = squad_id and InfantrySquads.getDef(squad_id) or nil
        if not def then return false, "Unknown squad type." end

        local side = gr:getUnit(1):getCoalition()
        local lead = mist.getLeadPos(group_name)
        if not lead then return false, "Squad position unavailable." end

        local ok, zone, err = InfantrySquads.validateDeploy(def, side, lead)
        if not ok then return false, err end

        InfantrySquads.startBehaviour(def, group_name, side, zone)
        return true, def.desc .. " active."
    end

    ----------------------------------------------------------------------------
    -- Behaviours
    ----------------------------------------------------------------------------
    ---@param def SquadDef
    ---@param group_name string
    ---@param side coalition.side
    ---@param zone ZoneHandler|nil resolved at deploy time (engineer/sabotage)
    function InfantrySquads.startBehaviour(def, group_name, side, zone)
        local b = def.behaviour
        local cfg = InfantrySquads.cfg(def.id)
        ---@type SquadState
        local state = {
            squad_id = def.id,
            behaviour = b,
            side = side,
            group_name = group_name,
            zone_name = zone and zone.name or nil,
        }

        if b == "mortar" then
            state.ammo = cfg.ammo or 20

        elseif b == "engineer" then
            if zone then
                zone.production_ration = cfg.production_ration or 1.5
                zone.production_ration_until = timer.getTime() + (cfg.duration or 3*60*60)
                zone.name_suffix = " (+)"
                if zone.drawF10 then zone:drawF10() end
                -- Engineers disband when their work period ends (see tick).
                state.expire_at = zone.production_ration_until
                trigger.action.outTextForCoalition(side,
                    string.format("Engineers deployed at %s, supply production increased.", zone.name), 10)
            end

        elseif b == "sabotage" then
            if zone then
                zone.production_ration = cfg.production_ration or 0.5
                zone.production_ration_until = timer.getTime() + (cfg.duration or 3*60*60)
                zone.name_suffix = " (-)"
                if zone.drawF10 then zone:drawF10() end
                -- Sabotage team disbands when its disruption period ends (see tick).
                state.expire_at = zone.production_ration_until
                trigger.action.outTextForCoalition(side,
                    string.format("Sabotage team active near %s: enemy production disrupted.", zone.name), 10)
                if cfg.can_destroy_comms ~= false then
                    InfantrySquads._sabotageComms(zone, side)
                end
            end
        end

        InfantrySquads.active[group_name] = state
        InfantrySquads.ensureTicker()
    end

    ---@param zone ZoneHandler
    ---@param side coalition.side
    function InfantrySquads._sabotageComms(zone, side)
        local tower_name = zone.linked_comms_tower
        if not tower_name then return end
        local tower = StaticObject.getByName(tower_name)
        if tower and tower:isExist() then
            trigger.action.explosion(tower:getPoint(), 500)
            trigger.action.outTextForCoalition(side,
                string.format("Sabotage team destroyed the COMMS tower at %s.", zone.name), 10)
        end
    end

    function InfantrySquads.ensureTicker()
        if InfantrySquads._ticking then return end
        InfantrySquads._ticking = true
        local interval = (Config.squads and Config.squads.behaviour_tick) or 30
        timer.scheduleFunction(function()
            InfantrySquads.tick()
            if next(InfantrySquads.active) == nil then
                InfantrySquads._ticking = false
                return nil
            end
            return timer.getTime() + interval
        end, {}, timer.getTime() + interval)
    end

    function InfantrySquads.tick()
        local now = timer.getTime()
        for group_name, state in pairs(InfantrySquads.active) do
            local gr = Group.getByName(group_name)
            if not (gr and gr:isExist() and gr:getSize() > 0) then
                -- Squad destroyed/removed: clear any production modifier it set.
                if state.zone_name and (state.behaviour == "engineer" or state.behaviour == "sabotage") then
                    local zone = ZoneHandler.getFromName(state.zone_name)
                    if zone then
                        zone.production_ration = nil
                        zone.production_ration_until = nil
                        zone.name_suffix = nil
                        if zone.drawF10 then zone:drawF10() end
                    end
                end
                InfantrySquads.active[group_name] = nil
            elseif state.expire_at and now >= state.expire_at then
                -- Engineer/sabotage squads disband once their timed effect ends:
                -- clear the zone's production modifier and destroy the group.
                if state.zone_name then
                    local zone = ZoneHandler.getFromName(state.zone_name)
                    if zone then
                        zone.production_ration = nil
                        zone.production_ration_until = nil
                        zone.name_suffix = nil
                        if zone.drawF10 then zone:drawF10() end
                        local done_msg = (state.behaviour == "sabotage")
                            and "Sabotage team near %s has withdrawn; production restored."
                            or "Engineers at %s have completed their task."
                        trigger.action.outTextForCoalition(state.side,
                            string.format(done_msg, zone.name), 10)
                    end
                end
                gr:destroy()
                InfantrySquads.active[group_name] = nil
            elseif state.behaviour == "mortar" then
                InfantrySquads._mortarTick(group_name, state)
            -- engineer/sabotage effects are timed (expire_at, handled above); they
            -- need no per-tick work.
            end
        end
    end

    --- Collect live unit/static target points belonging to a zone.
    ---@param zone ZoneHandler
    ---@return vec3[]
    local function zoneTargetPoints(zone)
        local pts = {}
        for _, gname in ipairs(zone.linked_groups or {}) do
            local g = Group.getByName(gname)
            if g and g:isExist() and g:getSize() > 0 then
                local u = g:getUnit(1)
                if u and u:isExist() then pts[#pts + 1] = u:getPoint() end
            end
        end
        for _, sname in ipairs(zone.linked_statics or {}) do
            local s = StaticObject.getByName(sname)
            if s and s:isExist() then pts[#pts + 1] = s:getPoint() end
        end
        return pts
    end

    ---@param point vec3 mortar position
    ---@param side coalition.side mortar coalition
    ---@return vec3|nil target_point in-range target, or nil
    ---@return ZoneHandler|nil target_zone closest enemy zone, or nil if none
    ---@return number|nil nearest_d distance to that zone's nearest object (in range or not)
    function InfantrySquads.findMortarTarget(point, side)
        local range = InfantrySquads.cfg(InfantrySquads.SquadIds.MORTAR).range or 5000
        local enemy = utils.getEnemyCoalition(side)

        local target_zone, best_zone_d
        for _, zone in ipairs(zones) do
            if zone.side == enemy then
                local d = mist.utils.get2DDist(point, zone.zone.point)
                if not best_zone_d or d < best_zone_d then target_zone, best_zone_d = zone, d end
            end
        end
        if not target_zone then return nil, nil, nil end

        local nearest_p, nearest_d
        for _, p in ipairs(zoneTargetPoints(target_zone)) do
            local d = mist.utils.get2DDist(point, p)
            if not nearest_d or d < nearest_d then nearest_p, nearest_d = p, d end
        end
        if nearest_d and nearest_d <= range then return nearest_p, target_zone, nearest_d end
        return nil, target_zone, nearest_d
    end

    --- Pre-deploy check: refuses spots where the squad's behaviour could never trigger.
    ---@param def SquadDef
    ---@param side coalition.side
    ---@param point vec3
    ---@return boolean ok, string|nil err
    function InfantrySquads.checkDeployPoint(def, side, point)
        if def.behaviour ~= InfantrySquads.Behaviours.MORTAR then return true, nil end

        local target, zone, nearest_d = InfantrySquads.findMortarTarget(point, side)
        if target then return true, nil end

        local range = InfantrySquads.cfg(def.id).range or 5000
        if not zone then
            return false, "no enemy zone to engage."
        elseif not nearest_d then
            return false, "the nearest enemy zone has no targets left."
        end
        return false, string.format("nearest target is %.1f km away, mortar range is %.1f km.",
            nearest_d / 1000, range / 1000)
    end


    ---@param group_name string
    ---@param state SquadState
    function InfantrySquads._mortarTick(group_name, state)
        if (state.ammo or 0) <= 0 then return end
        local cfg = InfantrySquads.cfg(InfantrySquads.SquadIds.MORTAR)

        -- Respect the mortar's own fire interval (the behaviour ticker may run more
        -- often than the configured cadence).
        local now = timer.getTime()
        if state.next_fire and now < state.next_fire then return end

        local gr = Group.getByName(group_name)
        if not (gr and gr:isExist()) then return end
        local ctrl = gr:getController()
        if not ctrl then return end
        local lead = mist.getLeadPos(group_name)
        if not lead then return end

        -- One target per shot: nearest in-range object of the closest enemy zone.
        local target_point = InfantrySquads.findMortarTarget(lead, state.side)
        if not target_point then return end

        ctrl:pushTask({
            id = "FireAtPoint",
            params = {
                point = mist.utils.makeVec2(target_point),
                radius = 10,
                expendQty = 1,
                expendQtyEnabled = true,
            },
        })
        state.ammo = state.ammo - 1
        state.next_fire = now + (cfg.fire_interval or 30)
    end

    ---@param part part squad part (must have part.squad_id)
    ---@param unit Unit carrier (used to read the current logistics zone level, if any)
    ---@return string label
    function InfantrySquads.menuLabel(part, unit)
        local base = part.desc .. " (" .. (part.req_supplies or 0) .. ")"
        local def = part.squad_id and InfantrySquads.getDef(part.squad_id) or nil
        if not (def and def.behaviour == InfantrySquads.Behaviours.ENGINEER) then
            return base
        end

        local cfg = InfantrySquads.cfg(def.id)
        local ration = cfg.production_ration or 1.5
        local duration_min = math.floor((cfg.duration or 3*60*60) / 60)

        local level = 1
        local zone = utils.getZoneOfUnitFromPosition(unit:getPoint())
        if zone and zone.zone_type == ZoneTypes.LOGISTICS then level = zone.level or 1 end
        local base_rate = utils.getSupplyProduction({zone_type = ZoneTypes.LOGISTICS, level = level})
        local extra = math.floor((ration - 1) * base_rate + 0.5)

        return string.format("%s +%d/min for %dmin", base, extra, duration_min)
    end

    function InfantrySquads.registerParts()
        if not (Config.squads and Config.squads.enabled) then return end
        for _, def in ipairs(InfantrySquads.SQUAD_DEFS) do
            local cfg = InfantrySquads.cfg(def.id)
            local soldiers = cfg.soldiers or #def.roles
            table.insert(ctld.parts, {
                name = InfantrySquads.PREFIX .. def.id,   -- identifier (not a DCS type)
                desc = def.desc,
                weight = 100 * soldiers,
                type = ctld.AssetTypes.TROOPS,
                req_supplies = cfg.req_supplies or 0,
                squad_id = def.id,
                troop_slots = cfg.troop_slots or soldiers,
            })
        end
    end
end

InfantrySquads.registerParts()


---@param group Group
function ctld.initF10RadioMenu(group)
    local gr_id = group:getID()
    local unit = group:getUnit(1)
    if not unit then return end

    local aircraft_limit = ctld.getAircraftLimit(unit)
    if aircraft_limit then
        local root_menu = missionCommands.addSubMenuForGroup(gr_id, "CTLD", nil)
        CommandHandler.addToMenuTracking(gr_id, root_menu, "ctld_menu")
        local load_submenu = missionCommands.addSubMenuForGroup(gr_id, "Load", root_menu)

        local load_troops_submenu = missionCommands.addSubMenuForGroup(gr_id, "Troops", load_submenu)

        local load_CARGO_CRATES_submenu = missionCommands.addSubMenuForGroup(gr_id, "Crates", load_submenu)
        local load_vehicles_submenu = missionCommands.addSubMenuForGroup(gr_id, "Vehicles", load_submenu)
        local load_sam_submenu = missionCommands.addSubMenuForGroup(gr_id, "SAM", load_submenu)


        missionCommands.addCommandForGroup(gr_id, "Unload", root_menu, function ()
            ctld.unload(unit)
        end)

        missionCommands.addCommandForGroup(gr_id, "Unpack", root_menu, function ()
            ctld.unpack(unit)
        end)

        missionCommands.addCommandForGroup(gr_id, "Pick Up Container", root_menu, function ()
            ctld.pickUpContainer(unit)
        end)

        missionCommands.addCommandForGroup(gr_id, "Store Container", root_menu, function ()
            ctld.storeContainer(unit)
        end)

        missionCommands.addCommandForGroup(gr_id, "Unit Attack", root_menu, function ()
            ctld.unitAttack(unit)
        end)

        missionCommands.addCommandForGroup(gr_id, "Construct FARP", root_menu, function ()
            -- Check if nearby supply containers can be consumed to assemble a FARP.
            ctld.tryConstructFARP(unit)
        end)

        missionCommands.addCommandForGroup(gr_id, "List Loaded Cargo", root_menu, function ()
            ctld.listOnboardCargo(unit)
        end)

         local troop_commands = {}
        local cargo_crate_commands = {}
        local vehicle_commands = {}
        local sam_commands = {}

        local unit_side = unit:getCoalition()

        for _, part in ipairs(ctld.parts) do
            if part.type == ctld.AssetTypes.TROOPS then
                -- Squad parts are only offered when their required roles can be
                -- filled for this carrier's coalition under the active eras.
                local skip = false
                if part.squad_id then
                    local def = InfantrySquads.getDef(part.squad_id)
                    if not (def and InfantrySquads.isAvailable(def, unit_side)) then
                        skip = true
                    end
                end
                if not skip then
                    local label = part.squad_id
                        and InfantrySquads.menuLabel(part, unit)
                        or (part.desc .. " ("..(part.req_supplies or 0)..")")
                    table.insert(troop_commands, {
                        name = label,
                        func = function ()
                            ctld.load(part, unit)
                        end,
                        arg = nil
                    })
                end
            elseif part.type == ctld.AssetTypes.CARGO_CRATES then
                table.insert(cargo_crate_commands, {
                    name = part.desc .. " ("..(part.req_supplies or 0)..")",
                    func = function ()
                        ctld.load(part, unit)
                    end,
                    arg = nil
                })
            elseif part.type == ctld.AssetTypes.VEHICLES then
                table.insert(vehicle_commands, {
                    name = part.desc .. " ("..(part.req_supplies or 0)..")",
                    func = function ()
                        ctld.load(part, unit)
                    end,
                    arg = nil
                })
            elseif part.type == ctld.AssetTypes.SAM then
                table.insert(sam_commands, {
                    name = part.desc .. " ("..(part.req_supplies or 0)..")",
                    func = function ()
                        ctld.load(part, unit)
                    end,
                    arg = nil
                })
            end
        end

        CommandHandler.buildPagedMenuForGroup(gr_id, load_troops_submenu, troop_commands, 1)
        CommandHandler.buildPagedMenuForGroup(gr_id, load_CARGO_CRATES_submenu, cargo_crate_commands, 1)
        CommandHandler.buildPagedMenuForGroup(gr_id, load_vehicles_submenu, vehicle_commands, 1)
        CommandHandler.buildPagedMenuForGroup(gr_id, load_sam_submenu, sam_commands, 1)
    end

end


---@param part part
---@param unit Unit
function ctld.load(part, unit)
    -- If the unit is dynamic cargo capable, then spawn a cargo crate nearby, otherwise store in ctld.users
    local unit_id = unit:getID()


    local airlift_operation = ctld.airlift_operation_tracking[unit_id]

    if unit:inAir() then
        trigger.action.outTextForUnit(unit_id,"Cannot load while airborne.", 5)
        trigger.action.outSoundForUnit(unit_id, "transmission1.ogg")
        return
    end

    local unit_pos = unit:getPoint()
    local load_zone = nil
    local nearby_containers = {}
    local no_load_zone_text = ""
    if airlift_operation then
        load_zone = utils.getZoneOfUnitFromPosition(unit_pos)
        no_load_zone_text = "Cannot load: Not in a valid load zone."
    else
        load_zone = utils.fetchClosestStorageZone(unit_pos, unit:getCoalition())
        nearby_containers = ctld.findNearbyContainers(unit_pos, Config.ctld.supply_containers.range)
        no_load_zone_text = "Cannot load: No operational supply storage or container in range."
    end

    if not load_zone and #nearby_containers == 0 then
        trigger.action.outTextForUnit(unit_id, no_load_zone_text, 5)
        trigger.action.outSoundForUnit(unit_id, "transmission1.ogg")
        return
    end

    if ctld.player_cooldowns[unit_id] == nil then
        ctld.player_cooldowns[unit_id] = 0
    end

    local current_time = timer.getTime()
    if current_time < ctld.player_cooldowns[unit_id] then
        local wait_time = math.ceil(ctld.player_cooldowns[unit_id] - current_time)
        trigger.action.outTextForUnit(unit_id, "Cannot load: Wait "..wait_time.." seconds before loading again.", 5)
        trigger.action.outSoundForUnit(unit_id, "transmission1.ogg")
        return
    end
    ctld.player_cooldowns[unit_id] = current_time + ctld.load_cooldown_seconds

    local user = ctld.users[unit_id]
    if user == nil then
        ctld.users[unit_id] = {
            parts = {},
            unit = unit,
            is_dynamic_cargo = ctld.isDynamicCargoCapable(unit)
        }
        user = ctld.users[unit_id]
    end
    if not user then return end
    -- Checks weight and max parts / troops limits
    local aircraft_limit = ctld.getAircraftLimit(unit)
    if not aircraft_limit then
        trigger.action.outTextForUnit(unit_id, "Aircraft type not supported.", 5)
        trigger.action.outSoundForUnit(unit_id, "transmission1.ogg")
        return
    end

    if airlift_operation then
        if airlift_operation.load_zone_name and load_zone and load_zone.name ~= airlift_operation.load_zone_name then
            trigger.action.outTextForUnit(unit_id, "Airlift load must be performed at " .. airlift_operation.load_zone_name, 8)
            trigger.action.outSoundForUnit(unit_id, "transmission1.ogg")
            return
        end

        local manifest = airlift_operation.manifest
        if not manifest or #manifest == 0 then
            trigger.action.outTextForUnit(unit_id, "Airlift manifest is unavailable.", 8)
            trigger.action.outSoundForUnit(unit_id, "transmission1.ogg")
            return
        end

        local is_requested_part = false
        local requested_quantity = 0
        for _, req in ipairs(manifest) do
            if req.part_name == part.name then
                is_requested_part = true
                requested_quantity = req.quantity or 0
                break
            end
        end

        if not is_requested_part then
            trigger.action.outTextForUnit(unit_id, "Airlift does not request " .. part.desc .. ".", 8)
            trigger.action.outSoundForUnit(unit_id, "transmission1.ogg")
            return
        end

        if (airlift_operation.loaded_parts[part.name] or 0) >= requested_quantity then
            trigger.action.outTextForUnit(unit_id, "Airlift already has enough " .. part.desc .. " loaded.", 8)
            trigger.action.outSoundForUnit(unit_id, "transmission1.ogg")
            return
        end
    end

    local required_supplies = part.req_supplies or 0

    if not airlift_operation then
        -- check local supplies
        local supply_source_name = "the nearby containers"
        local supply_count = ctld.countContainerSupplies(nearby_containers)
        if load_zone then
            local zone_supplies = load_zone.local_supplies or 0
            if zone_supplies >= required_supplies or zone_supplies >= supply_count then
                supply_source_name = load_zone.name
                supply_count = zone_supplies
                nearby_containers = {}
            end
        end

        if supply_count < required_supplies then
            trigger.action.outTextForUnit(unit_id, "Cannot load: Not enough supplies at "..supply_source_name.." for "..part.desc..". Requires "..required_supplies.." supplies.", 10)
            trigger.action.outSoundForUnit(unit_id, "transmission1.ogg")
            return
        end

        if part.supply_amount and #ctld.supply_containers >= Config.ctld.supply_containers.max_containers then
            trigger.action.outTextForUnit(unit_id, "Cannot load: Maximum supply containers reached ("..Config.ctld.supply_containers.max_containers..").", 10)
            trigger.action.outSoundForUnit(unit_id, "transmission1.ogg")
            return
        end

        -- check max parts
        if part.type == ctld.AssetTypes.CARGO_CRATES or part.type == ctld.AssetTypes.VEHICLES or part.type == ctld.AssetTypes.SAM then
            if not (part.supply_amount and user.is_dynamic_cargo) and not ctld.hasFreeSlots(part, unit, user.parts) then
                return
            end
        elseif part.type == ctld.AssetTypes.TROOPS then
            -- Each troop part consumes its troop_slots (squads consume several;
            -- regular troops default to 1).
            local current_troops = 0
            for _, p in ipairs(user.parts) do
                if p.type == ctld.AssetTypes.TROOPS then
                    current_troops = current_troops + (p.troop_slots or 1)
                end
            end
            local part_slots = part.troop_slots or 1
            if (current_troops + part_slots) > aircraft_limit.max_troops then
                trigger.action.outTextForUnit(unit_id,"Negative, cannot load troop: "..part.desc..". Max troops limit reached ("..aircraft_limit.max_troops..").", 5)
                trigger.action.outSoundForUnit(unit_id, "transmission1.ogg")
                return
            end
        end
    end

    -- Checks weight limit
    if ctld.isOverweight(part, unit, user.parts) then
        return
    end

    if user.is_dynamic_cargo and not part.squad_id and not part.supply_amount and ctld.isAssetLimitReached(unit) then
        return
    end

    -- Check if MOAB in stock
     -- Checks if MOAB in warehouse
    if part.name == CargoCrates.MOAB then
        local airbase = utils.getZoneOfUnitFromPosition(unit:getPoint())
        if not airbase or not airbase.airbase_name then
            trigger.action.outTextForUnit(unit_id, "Negative, unable to determine airbase for MOAB deployment.", 10)
            trigger.action.outSoundForUnit(unit_id, "transmission1.ogg")
            return
        end
        local in_stock = false
        ab = Airbase.getByName(airbase.airbase_name)
        if ab then
            local warehouse = ab:getWarehouse()
                local moab_count = warehouse:getItemCount(Stocks.Equipment.GBU_43)
                if moab_count and moab_count > 0 then
                    in_stock = true
                    warehouse:removeItem(Stocks.Equipment.GBU_43, 1)
                end
        end
        if not in_stock then
            trigger.action.outTextForUnit(unit_id, "Negative, no MOABs available in warehouse for deployment.", 10)
            trigger.action.outSoundForUnit(unit_id, "transmission1.ogg")
            return
        end
    end

    -- Add part to user's cargo
    if not airlift_operation then
        if #nearby_containers > 0 then
            ctld.spendContainerSupplies(nearby_containers, required_supplies)
        elseif load_zone then
            load_zone.local_supplies = math.max((load_zone.local_supplies or 0) - required_supplies,0)
        end
    end

    if part.supply_amount then
        local container = ctld.createSupplyContainer(part, part.supply_amount, unit:getCoalition())
        container.bought_point = unit_pos

        if user.is_dynamic_cargo then
            ctld.spawnSupplyContainer(container, ctld.getCargoSpawnPoint(unit))
            trigger.action.outTextForUnit(unit_id, string.format("%s #%d weighing %d kg has been brought out and is at your 6 o'clock", part.desc, container.number, part.weight), 5)
        else
            ctld.loadContainer(container, unit, user)
            trigger.action.outTextForUnit(unit_id, string.format("Loaded: %s #%d", part.desc, container.number), 5)
        end
        trigger.action.outSoundForUnit(unit_id, "transmission1.ogg")
        return
    end

    if not user.is_dynamic_cargo then
        table.insert(user.parts, part)
    end

    if airlift_operation then
        airlift_operation.loaded_parts[part.name] = (airlift_operation.loaded_parts[part.name] or 0) + 1
    end

    if user.is_dynamic_cargo then

        if part.squad_id then
            -- Squads deploy as a multi-soldier group (inactive until unpacked).
            local def = InfantrySquads.getDef(part.squad_id)
            if def then InfantrySquads.spawnInactive(def, unit) end
            trigger.action.outTextForUnit(unit_id, def and (def.desc .. " deployed (Unpack to activate).") or "Squad deployed.", 6)
            trigger.action.outSoundForUnit(unit_id, "transmission1.ogg")
        elseif part.type == ctld.AssetTypes.TROOPS then
            ctld.spawnTroop(unit, part)
            trigger.action.outTextForUnit(unit_id, "Troop deployed.", 5)
            trigger.action.outSoundForUnit(unit_id, "transmission1.ogg")
        elseif part.type == ctld.AssetTypes.CARGO_CRATES or part.type == ctld.AssetTypes.VEHICLES or part.type == ctld.AssetTypes.SAM then
            -- spawn cargo crate nearby
            ctld.spawnCargoCrate(unit, part)
            trigger.action.outTextForUnit(unit_id, string.format("A %s crate weighing %d kg has been brought out and is at your 12 or 6 o'clock", part.desc, part.weight), 5)
            trigger.action.outSoundForUnit(unit_id, "transmission1.ogg")
        end
    else
        trigger.action.outTextForUnit(unit_id, "Loaded: "..part.desc, 5)
        trigger.action.outSoundForUnit(unit_id, "transmission1.ogg")
    end
end

---@param unit Unit
function ctld.unpack(unit)
    MissionLogger:info("Unpacking")
    local unit_id = unit:getID()
    local unit_pos = unit:getPoint()
    local unpack_heading = mist.getHeading(unit, true) or 0

    local operation_context = ctld.fetchOperationContextForUnit(unit)
    if operation_context and operation_context.operation_type == OperationTypes.STRATEGIC_AIRLIFT then
        trigger.action.outTextForUnit(unit_id, "Cannot unpack during Strategic Airlift operations.", 5)
        trigger.action.outSoundForUnit(unit_id, "transmission1.ogg")
        return
    end

    if unit:inAir() then
        trigger.action.outTextForUnit(unit_id,"Cannot unpack while airborne.", 5)
        trigger.action.outSoundForUnit(unit_id, "transmission1.ogg")
        return
    end

    if utils.getZoneOfUnitFromPosition(unit_pos) and not Config.ctld.allow_unpacking_in_zones then
        trigger.action.outTextForUnit(unit_id,"Cannot unpack in this area.", 5)
        trigger.action.outSoundForUnit(unit_id, "transmission1.ogg")
        return
    end


    if Config.squads and Config.squads.enabled then
        local squad_vol = {
            id = world.VolumeType.SPHERE,
            params = { point = unit_pos, radius = Config.ctld.search_radius }
        }
        local found_squad_group, found_dist
        world.searchObjects(Object.Category.UNIT, squad_vol, function(obj)
            if obj and obj:isExist() and obj.getGroup and obj:getCoalition() == unit:getCoalition() then
                local g = obj:getGroup()
                if g and g:isExist() then
                    local gname = g:getName()
                    if InfantrySquads.squadIdFromGroupName(gname)
                    and not InfantrySquads.active[gname] then
                        local d = mist.utils.get2DDist(unit_pos, obj:getPoint())
                        if not found_dist or d < found_dist then
                            found_squad_group, found_dist = gname, d
                        end
                    end
                end
            end
            return true
        end)
        if found_squad_group then
            local ok, msg = InfantrySquads.activate(found_squad_group)
            trigger.action.outTextForUnit(unit_id, ok and msg or ("Cannot activate squad: "..(msg or "unknown error")), 8)
            trigger.action.outSoundForUnit(unit_id, "transmission1.ogg")
            return
        end
    end

    -- search for crates nearby and unpack them
    local vol = {
        id = world.VolumeType.SPHERE,
        params = {
            point = unit_pos,
            radius = Config.ctld.search_radius
        }
    }

    -- Finds nearby unpacked and packed assets
    local unpacked_assets_nearby = {}
    local packed_assets_nearby = {}
    -- Crates still in a cargo bay would all spawn on the same spot behind the aircraft: they must be unloaded first
    local check_cargo_bay = ctld.isDynamicCargoCapable(unit)
    local skipped_bay_crates = 0
    world.searchObjects({Object.Category.CARGO, Object.Category.STATIC, Object.Category.UNIT}, vol, function(obj)
        if obj and obj:isExist() and obj.getName then
            local cargo_name = obj:getName()
            if ctld.getContainerFromName(cargo_name) then
                return true
            end

            if obj:getCoalition() ~= unit:getCoalition() then
                return true
            end

            local point = obj:getPoint()
            if land.getSurfaceType({x = point.x, y = point.z}) == land.SurfaceType.WATER then
                return true
            end

            if ctld.isUnpackedAsset(cargo_name) then
                table.insert(unpacked_assets_nearby, obj)
                return true
            end
            if ctld.isPackedAsset(cargo_name) then
                if check_cargo_bay and ctld.isObjectInUnitCargoBay(obj, unit) then
                    skipped_bay_crates = skipped_bay_crates + 1
                    return true
                end
                table.insert(packed_assets_nearby, obj)
                return true
            end
        end
        return true
    end)

    if skipped_bay_crates > 0 then
        trigger.action.outTextForUnit(unit_id,
            string.format("%d crate(s) still in the cargo bay: unload them before unpacking.", skipped_bay_crates), 5)
        trigger.action.outSoundForUnit(unit_id, "transmission1.ogg")
    end

    -- Find the assets part descriptions for unpacked assets
    local unpacked_parts = {}
    for _, asset in ipairs(unpacked_assets_nearby) do
        local asset_name = asset:getName()
        local part_name = ctld.getUnpackedPartName(asset_name)
        if part_name then
            for _, part in ipairs(ctld.parts) do
                if part.name == part_name then
                    table.insert(unpacked_parts, {part = part, obj = asset})
                    break
                end
            end
        end
    end

    -- Find the assets part descriptions for packed assets
    local packed_parts = {}
    for _, asset in ipairs(packed_assets_nearby) do
        local asset_name = asset:getName()
        local part_name = ctld.getPackedPartName(asset_name)
        if part_name then
            for _, part in ipairs(ctld.parts) do
                if part.name == part_name then
                    table.insert(packed_parts, {part = part, obj = asset})
                    break
                end
            end
        end
    end

    if #packed_parts == 0 then
        if skipped_bay_crates == 0 then
            trigger.action.outTextForUnit(unit_id, "Nothing to unpack.", 5)
            trigger.action.outSoundForUnit(unit_id, "transmission1.ogg")
        end
        return
    end

    -- Group packed parts by part name to check for crate requirements
    local packed_parts_by_name = {}
    for _, part_data in ipairs(packed_parts) do
        local part_name = part_data.part.name
        if not packed_parts_by_name[part_name] then
            packed_parts_by_name[part_name] = {objs = {}, part = part_data.part}
        end
        table.insert(packed_parts_by_name[part_name].objs, part_data.obj)
    end

    local op_context = ctld.fetchOperationContextForUnit(unit)

    -- First pass: Collect all SAM units to be created, grouped by group_requirement
    local sam_groups_to_spawn = {}  -- {group_requirement = {units = {...}, existing_group = group_obj}}
    local vehicles_to_spawn = {}  -- Regular vehicles spawn immediately

    -- Collect all units to unpack
    for part_name, crate_data in pairs(packed_parts_by_name) do
        ---@type part
        local part = crate_data.part
        local crates_required = part.crates_required or 1
        local available_crates = #crate_data.objs

        if available_crates < crates_required then
            trigger.action.outTextForUnit(unit_id,
                string.format("Negative, %s requires %d crates, only %d available.", part.desc, crates_required, available_crates), 5)
            trigger.action.outSoundForUnit(unit_id, "transmission1.ogg")
        else
            -- Calculate how many units we can spawn
            local units_to_create = math.floor(available_crates / crates_required)

            for i = 1, units_to_create do
                local crate_idx = (i - 1) * crates_required + 1
                local crate_obj = crate_data.objs[crate_idx]
                local pos = crate_obj:getPoint()

                if part.type == ctld.AssetTypes.VEHICLES then
                    -- Store vehicle to spawn immediately
                    table.insert(vehicles_to_spawn, {
                        part = part,
                        pos = pos,
                        crate_idx = crate_idx,
                        crates_required = crates_required,
                        crate_objs = crate_data.objs
                    })

                elseif part.type == ctld.AssetTypes.SAM then

                    local group_req = part.group_requirement or part.name

                    -- Initialize SAM group if not exists
                    if not sam_groups_to_spawn[group_req] then
                        sam_groups_to_spawn[group_req] = {
                            units = {},
                            existing_group = nil,
                            group_requirement = group_req
                        }

                        -- Check for existing unpacked SAM group with same requirement
                        for _, existing_asset in ipairs(unpacked_parts) do
                            if existing_asset.part.type == ctld.AssetTypes.SAM and
                               existing_asset.part.group_requirement == group_req then
                                local existing_unit = existing_asset.obj
                                if existing_unit and existing_unit:isExist() then
                                    sam_groups_to_spawn[group_req].existing_group = existing_unit:getGroup()
                                    break
                                end
                            end
                        end
                    end

                    -- Add unit to spawn list
                    local u_id = mist.getNextUnitId()
                    local unit_table = {
                        type = part.name,
                        unitId = u_id,
                        name = Config.ctld.unpacked_asset_prefix..part.name.."_"..u_id,
                        x = pos.x,
                        y = pos.z,
                        heading = unpack_heading,
                    }
                    table.insert(sam_groups_to_spawn[group_req].units, {
                        unit_data = unit_table,
                        part = part,
                        pos = pos,
                        crate_idx = crate_idx,
                        crates_required = crates_required,
                        crate_objs = crate_data.objs
                    })
                end
            end
        end
    end

    -- Spawn vehicles immediately
    for _, vehicle_data in ipairs(vehicles_to_spawn) do
        local u_id = mist.getNextUnitId()
        local unit_table = {
            type = vehicle_data.part.name,
            unitId = u_id,
            name = Config.ctld.unpacked_asset_prefix..vehicle_data.part.name .. "_" .. u_id,
            x = vehicle_data.pos.x,
            y = vehicle_data.pos.z,
            heading = unpack_heading,
        }
        local group_name = "ctld_gr_"..mist.getNextGroupId()
        local spawned_group = mist.dynAdd({
            units = {unit_table},
            groupName = group_name,
            country = unit:getCountry(),
            category = Group.Category.GROUND,
        })

        if spawned_group then
            if op_context and op_context.operation_id then
                ctld.registerOperationAsset(op_context.operation_id, {
                    unit_name = unit_table.name,
                    part_name = vehicle_data.part.name,
                    point = vehicle_data.pos,
                    object_type = "unit",
                    coalition = unit:getCoalition()
                })
            else
                table.insert(ctld.placed_assets, {
                    unit_name = unit_table.name,
                    asset_name = vehicle_data.part.name,
                    part_name = vehicle_data.part.name,
                    point = vehicle_data.pos,
                    heading = unpack_heading,
                    type = vehicle_data.part.type,
                    coalition = unit:getCoalition(),
                    is_group = false
                })
            end

            trigger.action.outTextForUnit(unit_id,
                string.format("Unpacked %s, used %d crate(s)", vehicle_data.part.desc, vehicle_data.crates_required), 3)
            trigger.action.outSoundForUnit(unit_id, "transmission1.ogg")
            end

        -- Destroy crates
        for j = vehicle_data.crate_idx, math.min(vehicle_data.crate_idx + vehicle_data.crates_required - 1, #vehicle_data.crate_objs) do
            if vehicle_data.crate_objs[j] and vehicle_data.crate_objs[j]:isExist() then
                vehicle_data.crate_objs[j]:destroy()
            end
        end
    end

    -- Now spawn/respawn all SAM groups at the end
    for group_req, sam_data in pairs(sam_groups_to_spawn) do
        if #sam_data.units > 0 then
            local group_units = {}

            -- If existing group, get its units first
            if sam_data.existing_group and sam_data.existing_group:isExist() then
                local existing_units = sam_data.existing_group:getUnits()
                for _, gu in ipairs(existing_units) do
                    table.insert(group_units, {
                        type = gu:getTypeName(),
                        unitId = gu:getID(),
                        name = gu:getName(),
                        x = gu:getPoint().x,
                        y = gu:getPoint().z,
                        heading = mist.getHeading(gu) or 0,
                    })
                end
                -- Destroy old group before respawning
                sam_data.existing_group:destroy()
            else
                MissionLogger:info("Creating new SAM group: "..group_req)
            end

            -- Add all new units
            for _, unit_data in ipairs(sam_data.units) do
                table.insert(group_units, unit_data.unit_data)
            end

            -- Spawn the complete group
            local gr_name = "ctld_gr_"..mist.getNextGroupId()
            local spawned_group = mist.dynAdd({
                units = group_units,
                country = unit:getCountry(),
                category = Group.Category.GROUND,
                groupName = gr_name
            })

            if spawned_group then
                -- Record all newly added units in placed_assets, unless this is operation cargo
                for _, unit_data in ipairs(sam_data.units) do
                    if op_context and op_context.operation_id then
                        ctld.registerOperationAsset(op_context.operation_id, {
                            unit_name = unit_data.unit_data.name,
                            part_name = unit_data.part.name,
                            point = unit_data.pos,
                            object_type = "unit",
                            coalition = unit:getCoalition()
                        })
                    else
                        table.insert(ctld.placed_assets, {
                            unit_name = unit_data.unit_data.name,
                            asset_name = unit_data.part.name,
                            part_name = unit_data.part.name,
                            point = unit_data.pos,
                            heading = unit_data.unit_data.heading,
                            type = ctld.AssetTypes.SAM,
                            coalition = unit:getCoalition(),
                            is_group = true,
                            unit_count = #group_units,
                            group_name = gr_name
                        })
                    end

                    -- Destroy crates
                    for j = unit_data.crate_idx, math.min(unit_data.crate_idx + unit_data.crates_required - 1, #unit_data.crate_objs) do
                        if unit_data.crate_objs[j] and unit_data.crate_objs[j]:isExist() then
                            unit_data.crate_objs[j]:destroy()
                        end
                    end
                end

                trigger.action.outTextForUnit(unit_id,
                    string.format("Unpacked %s with %d unit(s) total", group_req, #group_units), 3)
                trigger.action.outSoundForUnit(unit_id, "transmission1.ogg")
            end
        end
    end



end

function ctld.unload(unit)
    -- body
    local unit_id = unit:getID()
    if unit:inAir() then
        trigger.action.outTextForUnit(unit_id,"Cannot unload while airborne.", 5)
        trigger.action.outSoundForUnit(unit_id, "transmission1.ogg")
        return
    end
    if ctld.isDynamicCargoCapable(unit) then
        local operation_context = ctld.fetchOperationContextForUnit(unit)
        if operation_context and operation_context.operation_type == OperationTypes.STRATEGIC_AIRLIFT then
            trigger.action.outTextForUnit(unit_id, "Cannot unload during Strategic Airlift operations.", 5)
            trigger.action.outSoundForUnit(unit_id, "transmission1.ogg")
            return
        end
        return ctld.unloadCargoBay(unit)
    end

    local unit_pos = unit:getPoint()
    local unit_zone = utils.getZoneOfUnitFromPosition(unit_pos)
    local is_in_zone = unit_zone ~= nil


    if is_in_zone and not Config.ctld.allow_unloading_in_zones then
        trigger.action.outTextForUnit(unit_id,"Cannot unload in this area.", 5)
        trigger.action.outSoundForUnit(unit_id, "transmission1.ogg")
        return
    end

    local user = ctld.users[unit_id]
    if user == nil or #user.parts == 0 then
        trigger.action.outTextForUnit(unit_id,"No cargo to unload.", 5)
        trigger.action.outSoundForUnit(unit_id, "transmission1.ogg")
        return
    end

    local part_to_spawn = user.parts[#user.parts]
    if not part_to_spawn.squad_id and not part_to_spawn.container and ctld.isAssetLimitReached(unit) then
        return
    end

    if part_to_spawn.squad_id then
        local def = InfantrySquads.getDef(part_to_spawn.squad_id)
        if def then
            local ok, deploy_err = InfantrySquads.checkDeployPoint(def, unit:getCoalition(), unit_pos)
            if not ok then
                trigger.action.outTextForUnit(unit_id, "Cannot unload "..def.desc..": "..deploy_err, 10)
                trigger.action.outSoundForUnit(unit_id, "transmission1.ogg")
                return
            end
            local _, err = InfantrySquads.spawnInactive(def, unit)
            if err then
                trigger.action.outTextForUnit(unit_id, "Cannot unload squad: "..err, 8)
                trigger.action.outSoundForUnit(unit_id, "transmission1.ogg")
                return
            end
        end
    elseif part_to_spawn.container then
        part_to_spawn.container.side = unit:getCoalition()
        if not ctld.spawnSupplyContainer(part_to_spawn.container, ctld.getCargoSpawnPoint(unit)) then
            trigger.action.outTextForUnit(unit_id, "Cannot unload "..part_to_spawn.desc.." here.", 5)
            trigger.action.outSoundForUnit(unit_id, "transmission1.ogg")
            return
        end
    elseif part_to_spawn.type == ctld.AssetTypes.TROOPS then
        ctld.spawnTroop(unit, part_to_spawn)
    else
        ctld.spawnCargoCrate(unit, part_to_spawn)
    end

    local part = table.remove(user.parts)

    if part.squad_id then
        trigger.action.outTextForUnit(unit_id, "Deployed "..part.desc.." (Unpack to activate).", 6)
    elseif part.container then
        trigger.action.outTextForUnit(unit_id, string.format("Unloaded %s #%d (%d supplies)", part.desc, part.container.number, part.container.supplies), 5)
    else
        trigger.action.outTextForUnit(unit_id,"Unloaded "..part.desc, 5)
    end
    trigger.action.outSoundForUnit(unit_id, "transmission1.ogg")
end

---Unloads every static sitting in the unit's cargo bay ("CRG:" objects) by destroying it
---and respawning the same object behind the aircraft. Native unloading sometimes loses cargo.
---@param unit Unit
function ctld.unloadCargoBay(unit)
    local unit_id = unit:getID()
    local unit_pos = unit:getPoint()
    local unit_side = unit:getCoalition()
    local secure_dist = ctld.getSecureDistanceFromUnit(unit)

    -- In-bay cargo sits at the aircraft's position: keep the radius tight so neighbouring aircraft are not affected
    local vol = {
        id = world.VolumeType.SPHERE,
        params = {
            point = unit_pos,
            radius = secure_dist
        }
    }

    local bay_objs = {}
    world.searchObjects({Object.Category.CARGO, Object.Category.STATIC}, vol, function(obj)
        if obj and obj:isExist() and obj.getName
        and (obj:getCoalition() == unit_side or ctld.getContainerFromName(obj:getName()))
        and ctld.isPackedAsset(obj:getName())
        and ctld.isObjectInUnitCargoBay(obj, unit) then
            table.insert(bay_objs, obj)
        end
        return true
    end)

    if #bay_objs == 0 then
        trigger.action.outTextForUnit(unit_id, "No CTLD assets to unload.", 5)
        trigger.action.outSoundForUnit(unit_id, "transmission1.ogg")
        return
    end

    local crate_gap = 9          -- meters of clearance between neighbouring crates
    local default_size = 4       -- fallback footprint when a crate has no bounding box
    local grid_columns = 3
    local unit_orient = unit:getPosition()
    local fwd_len = math.sqrt(unit_orient.x.x ^ 2 + unit_orient.x.z ^ 2)
    if fwd_len < 1e-6 then fwd_len = 1 end
    local fwd_x, fwd_z = unit_orient.x.x / fwd_len, unit_orient.x.z / fwd_len
    local right_x, right_z = -fwd_z, fwd_x
    ---@diagnostic disable-next-line: deprecated
    local crate_heading = math.atan2(fwd_z, fwd_x)

    -- Footprint (length, width) of each crate from its bounding box
    local footprints = {}
    local max_width = 0
    for i, obj in ipairs(bay_objs) do
        local length, width = default_size, default_size
        local ok, desc = pcall(function() return obj:getDesc() end)
        if ok and desc and desc.box then
            length = math.abs(desc.box.max.x - desc.box.min.x)
            width = math.abs(desc.box.max.z - desc.box.min.z)
        end
        footprints[i] = {length = length, width = width}
        if width > max_width then max_width = width end
    end

    local column_pitch = max_width + crate_gap
    local slots = {}
    local row_start = secure_dist
    for first = 1, #bay_objs, grid_columns do
        local row_depth = 0
        for i = first, math.min(first + grid_columns - 1, #bay_objs) do
            if footprints[i].length > row_depth then row_depth = footprints[i].length end
        end
        local row_center = row_start + row_depth / 2
        for i = first, math.min(first + grid_columns - 1, #bay_objs) do
            local col = ((i - 1) % grid_columns) - math.floor(grid_columns / 2)   -- -1, 0, 1
            slots[i] = {aft = row_center, side = col * column_pitch}
        end
        row_start = row_start + row_depth + crate_gap
    end

    local unloaded_descs = {}
    local failed_count = 0
    for i, obj in ipairs(bay_objs) do
        local type_name = obj:getTypeName()
        local current_name = obj:getName()
        local original_name = current_name:gsub("^CRG:", "")
        local name = original_name
        local container = ctld.getContainerFromName(original_name)
        local country = obj:getCountry() or unit:getCountry()
        local ok, mass = pcall(function() return obj:getCargoWeight() end)
        if not ok or type(mass) ~= "number" or mass <= 0 then mass = nil end

        local aft = slots[i].aft
        local side = slots[i].side
        local point = {
            x = unit_pos.x - fwd_x * aft + right_x * side,
            z = unit_pos.z - fwd_z * aft + right_z * side,
            y = unit_pos.y,
        }

        local existing = StaticObject.getByName(name)
        if name == current_name or (existing and existing:isExist()) then
            local part_name = ctld.getPackedPartName(original_name)
                or original_name:sub(#Config.ctld.packed_asset_prefix + 1)
            name = Config.ctld.packed_asset_prefix .. part_name .. "_" .. ctld.getNextGroupId()
        end

        local crate = mist.dynAddStatic({
            type = type_name,
            name = name,
            country = country,
            category = "Cargos",
            x = point.x,
            y = point.z,
            heading = crate_heading,
            mass = mass
        })

        if crate then
            if obj:isExist() then obj:destroy() end

            if container then
                container.id = tonumber(name:match("_(%d+)$")) or container.id
                container.name = name
                container.point = point
                container.heading = crate_heading
                container.side = unit_side
                container.is_on_ground = true
                container.unloaded_checks = nil
                container.spawned_time = timer.getTime()
            end

            for _, asset in ipairs(ctld.placed_assets) do
                if asset.unit_name == original_name then
                    asset.unit_name = name
                    asset.point = point
                    break
                end
            end
            -- Keep operation tracking pointed at the respawned crate when it was renamed
            if name ~= original_name then
                for _, assets in pairs(ctld.operation_assets) do
                    for _, asset in ipairs(assets) do
                        if asset.unit_name == original_name then
                            asset.unit_name = name
                            asset.point = point
                        end
                    end
                end
            end

            local part = ctld.findPartByName(ctld.getPackedPartName(name) or "")
            table.insert(unloaded_descs, part and part.desc or type_name)
        else
            failed_count = failed_count + 1
            MissionLogger:info(string.format("Failed to respawn unloaded cargo %s (%s), kept in cargo bay", name, type_name))
        end
    end

    ctld.drawSupplyContainers()

    local msg = string.format("Unloaded %d crate(s): %s", #unloaded_descs, table.concat(unloaded_descs, ", "))
    if failed_count > 0 then
        msg = msg .. string.format("\n%d crate(s) could not be unloaded and remain aboard.", failed_count)
    end
    trigger.action.outTextForUnit(unit_id, msg, 5)
    trigger.action.outSoundForUnit(unit_id, "transmission1.ogg")
end


function ctld.unitAttack(unit)
    -- Find nearby vehicles and assigns them a route for the nearest enemy zone
    local vol =
    {
        id = world.VolumeType.SPHERE,
        params =
        {
            point = unit:getPoint(),
            radius = Config.ctld.search_radius
        }
    }

    local closest_enemy_zone = nil
    local min_dist = 999999
    local unit_pos = unit:getPoint()
    local unit_coalition = unit:getCoalition()
    for _, zone in ipairs(zones) do
        if zone.side ~= unit_coalition and utils.tableContains(stats.blue_discovered_zones, zone.name) then
            local dist = mist.utils.get2DDist(unit_pos, zone.zone.point)
            if dist < min_dist then
                min_dist = dist
                closest_enemy_zone = zone
            end
        end
    end
    if not closest_enemy_zone then return trigger.action.outTextForUnit(unit:getID(), "No enemy assets nearby.", 5) end


    world.searchObjects({Object.Category.UNIT}, vol, function(obj)
        if obj and obj:isExist() and obj.getName then
            --starts with unpacked
            if obj:getName():match("^unpacked.+") == nil then
                return true
            end

            local objType = obj:getTypeName()
            for _,part in ipairs(ctld.parts) do
                if part.can_move and objType == part.name then

                    local gr = obj:getGroup()
                    if not gr or not gr:isExist() then return true end
                    local controller = gr:getController()
                    if not controller then return true end

                    local groups_to_attack = closest_enemy_zone.linked_groups
                    if not groups_to_attack or #groups_to_attack == 0 then return true end

                    local targetGroup = Group.getByName(groups_to_attack[math.random(1, #groups_to_attack)])
                    if not targetGroup or not targetGroup:isExist() then return true end
                    MissionLogger:info("Assigning "..part.desc.." to attack "..closest_enemy_zone.name.. " group: ".. targetGroup:getName())
                    -- assign attack route to closest enemy zone
                    -- Define the task
                    controller:setOption(AI.Option.Ground.id.ROE, AI.Option.Ground.val.ROE.OPEN_FIRE)
                    controller:setOption(AI.Option.Ground.id.ALARM_STATE, AI.Option.Ground.val.ALARM_STATE.RED)

                    timer.scheduleFunction(function()
                        mist.groupToPoint(gr, mist.getLeadPos(targetGroup))
                    end, {}, timer.getTime() + 1)

                    local u_id = unit:getID()
                    trigger.action.outTextForUnit(u_id,
                        string.format("Assigned %s to attack %s", part.desc, closest_enemy_zone.name), 5)
                    trigger.action.outSoundForUnit(u_id, "Radio squelch.ogg")
                    return false
                end
            end
        end
        return true
    end)

end


---@param unit Unit
function ctld.listSupplies(unit)
    --List the supplies in the zone
    local unit_coalition = unit:getCoalition()
    local unit_point = unit:getPoint()
    local u_id = unit:getID()

    local txt_heading = "LOGISTICS SITREP\n"
    local txt_body = ""
    local coalition_supplies = 0
    local standing_storages = 0
    local closest_storage_zone = utils.fetchClosestStorageZone(unit_point, unit_coalition)

    local storages = {}
    for _, zone in ipairs(zones) do
        if zone.side == unit_coalition and (zone.linked_supply_static_intact or zone.linked_supply_static_last_destroyed) then
            local storage_point = zone.zone.point
            local is_standing = false

            if zone.linked_supply_static_intact and zone.linked_supply_static then
                local supply_static = StaticObject.getByName(zone.linked_supply_static)

                if supply_static and supply_static:isExist() then
                    storage_point = supply_static:getPoint()
                    is_standing = true
                end
            end

            table.insert(storages, {
                zone = zone,
                distance = mist.utils.get2DDist(unit_point, storage_point),
                is_standing = is_standing
            })
        end
    end

    table.sort(storages, function(a, b)
        return a.distance < b.distance
    end)

    for index, storage in ipairs(storages) do
        if storage.is_standing then
            table.remove(storages, index)
            table.insert(storages, 1, storage)
            break
        end
    end

    for index, storage in ipairs(storages) do
        local zone = storage.zone
        local distance_km = math.floor(storage.distance / 1000 + 0.5)

        txt_body = txt_body .. string.format("\n%s  |  %d km", zone.name, distance_km)

        if storage.is_standing then
            local zone_supplies = zone.local_supplies or 0
            local zone_production = utils.getSupplyProduction(zone)

            if zone.production_ration and zone.production_ration_until then
                zone_production = math.floor(zone_production * zone.production_ration)
            end

            standing_storages = standing_storages + 1
            coalition_supplies = coalition_supplies + zone_supplies

            txt_body = txt_body .. string.format("  |  %d/%d  |  +%d/min", zone_supplies, utils.getSupplyCapacity(zone), zone_production)

            if zone == closest_storage_zone then
                txt_body = txt_body .. "  |  IN RANGE"
            end

            if index == 1 then
                txt_body = txt_body .. "\n"
            end
        else
            local destroyed_time = zone.linked_supply_static_last_destroyed or timer.getTime()
            local rebuild_time = utils.getStorageConfig(zone).rebuild_time
            local time_remaining = math.ceil((destroyed_time + rebuild_time - timer.getTime()) / 60)

            txt_body = txt_body .. string.format("  |  DESTROYED  |  %d min", math.max(time_remaining, 1))
        end
    end

    local container_range = Config.ctld.supply_containers.range
    local visible_containers = {}
    for _, container in ipairs(ctld.supply_containers) do
        if container.is_on_ground and container.point then
            local is_in_range = mist.utils.get2DDist(unit_point, container.point) <= container_range

            if container.side == unit_coalition or is_in_range then
                table.insert(visible_containers, container)
            end
        end
    end

    local container_piles = ctld.getContainerPiles(visible_containers)
    table.sort(container_piles, function(a, b)
        return mist.utils.get2DDist(unit_point, a.point) < mist.utils.get2DDist(unit_point, b.point)
    end)

    if #storages == 0 then
        txt_body = "\nNo coalition zones currently have a supply storage."
    else
        txt_heading = txt_heading .. string.format("%d supplies across %d storages\n", coalition_supplies, standing_storages)
    end

    if #container_piles > 0 and #storages ~= 1 then
        txt_body = txt_body .. "\n"
    end

    for _, pile in ipairs(container_piles) do
        local pile_distance = mist.utils.get2DDist(unit_point, pile.point)

        txt_body = txt_body .. string.format("\n%s  |  %d km  |  %d", ctld.describeContainers(pile.containers),
            math.floor(pile_distance / 1000 + 0.5), pile.supplies)

        if pile_distance <= container_range then
            txt_body = txt_body .. "  |  IN RANGE"
        end
    end

    trigger.action.outTextForUnit(u_id, txt_heading..txt_body, 20)
    trigger.action.outSoundForUnit(u_id, "Radio squelch.ogg")

end

function ctld.registerSupplyContainers()
    for index, size in ipairs(Config.ctld.supply_containers.sizes) do
        table.insert(ctld.parts, index, {
            name = "supply_" .. size.id,
            desc = size.desc,
            weight = size.weight,
            type = ctld.AssetTypes.CARGO_CRATES,
            req_supplies = size.supplies,
            supply_amount = size.supplies,
            cargo_slots = size.cargo_slots,
            static_type = size.static_type
        })
    end
end

---@param part part
---@param supplies number
---@param side coalition.side
---@return SupplyContainer
function ctld.createSupplyContainer(part, supplies, side)
    local number = 1
    local last_container = ctld.supply_containers[#ctld.supply_containers]
    if last_container then
        number = last_container.number + 1
    end

    ---@type SupplyContainer
    local container = {
        id = ctld.getNextGroupId(),
        number = number,
        part = part,
        supplies = supplies,
        side = side,
        is_on_ground = false,
        missing_checks = 0,
        spawned_time = timer.getTime()
    }
    table.insert(ctld.supply_containers, container)
    return container
end

---@param container SupplyContainer
---@param point vec3
---@param heading number|nil
---@return boolean
function ctld.spawnSupplyContainer(container, point, heading)
    local country_id = 82 -- UN Peace Keepers
    if not Config.ctld.supply_containers.neutral then
        country_id = country.id.CJTF_BLUE
        if container.side == coalition.side.RED then
            country_id = country.id.CJTF_RED
        end
    end

    local container_static = mist.dynAddStatic({
        type = container.part.static_type,
        name = Config.ctld.packed_asset_prefix .. container.part.name .. "_" .. container.id,
        country = country_id,
        category = "Cargos",
        x = point.x,
        y = point.z,
        heading = heading or 0,
        mass = container.part.weight
    })
    if not container_static then return false end

    container.name = container_static.name
    container.point = point
    container.heading = heading or 0
    container.carrier_id = nil
    container.is_on_ground = true
    container.missing_checks = 0
    container.spawned_time = timer.getTime()
    ctld.drawSupplyContainers()
    return true
end

---@param container SupplyContainer
---@param unit Unit
---@param user ctld_user
function ctld.loadContainer(container, unit, user)
    container.carrier_id = unit:getID()
    container.is_on_ground = false
    user.unit = unit

    table.insert(user.parts, {
        name = container.part.name,
        desc = container.part.desc,
        weight = container.part.weight,
        type = container.part.type,
        cargo_slots = container.part.cargo_slots,
        container = container
    })
end

---@param container SupplyContainer
---@return StaticObject|nil
function ctld.getContainerObject(container)
    if not container.name then return nil end

    for _, object_name in ipairs({container.name, "CRG:" .. container.name}) do
        local container_object = StaticObject.getByName(object_name)
        if container_object and container_object:isExist() then
            return container_object
        end
    end
    return nil
end

---@param object_name string
---@return SupplyContainer|nil
function ctld.getContainerFromName(object_name)
    local container_id = object_name:match(Config.ctld.packed_asset_prefix .. "supply_.-_(%d+)")
    if not container_id then return nil end

    for _, container in ipairs(ctld.supply_containers) do
        if container.id == tonumber(container_id) then
            return container
        end
    end
    return nil
end

---@param object Object
---@return boolean
function ctld.isContainerOnGround(object)
    if ctld.isInCargoBay(object:getName()) then return false end

    local point = object:getPoint()
    local ground_y = land.getHeight({ x = point.x, y = point.z })
    return point.y <= ground_y + Config.operations.strategic_airlift.boarded_object_height_agl
end

---@param point vec3
---@param radius number
---@return SupplyContainer[] containers closest first
function ctld.findNearbyContainers(point, radius)
    local containers = {}
    local volume = {
        id = world.VolumeType.SPHERE,
        params = { point = point, radius = radius }
    }

    world.searchObjects({Object.Category.STATIC, Object.Category.CARGO}, volume, function(object)
        if object and object:isExist() and object.getName then
            local container = ctld.getContainerFromName(object:getName())

            if container and ctld.isContainerOnGround(object) and not utils.tableContains(containers, container) then
                container.name = object:getName()
                container.point = object:getPoint()
                container.is_on_ground = true
                table.insert(containers, container)
            end
        end
        return true
    end)

    table.sort(containers, function(a, b)
        return mist.utils.get2DDist(point, a.point) < mist.utils.get2DDist(point, b.point)
    end)
    return containers
end

---@param zone ZoneHandler
---@param existing_containers SupplyContainer[]|nil containers to leave out
---@return SupplyContainer[]
function ctld.findDeliveredContainers(zone, existing_containers)
    local containers = {}

    for _, object in ipairs(UnitHandler.findObjectsInZone(zone)) do
        local container = ctld.getContainerFromName(object:getName())

        if container and not ctld.isInCargoBay(object:getName()) and not utils.tableContains(containers, container)
        and not utils.tableContains(existing_containers or {}, container)
        and not (container.bought_point and zone:isPointInsideZone(container.bought_point))
        and mist.vec.mag(object:getVelocity()) < 1 then
            table.insert(containers, container)
        end
    end
    return containers
end

---@param containers SupplyContainer[]
---@return number
function ctld.countContainerSupplies(containers)
    local supplies = 0
    for _, container in ipairs(containers) do
        supplies = supplies + container.supplies
    end
    return supplies
end

---@param containers SupplyContainer[]
---@param amount number
function ctld.spendContainerSupplies(containers, amount)
    for _, container in ipairs(containers) do
        local taken_supplies = math.min(container.supplies, amount)
        container.supplies = container.supplies - taken_supplies
        amount = amount - taken_supplies

        if container.supplies <= 0 then
            ctld.removeSupplyContainer(container)
        end
    end
    ctld.drawSupplyContainers()
end

---@param container SupplyContainer
function ctld.removeSupplyContainer(container)
    local container_object = ctld.getContainerObject(container)
    if container_object then
        container_object:destroy()
    end

    for i = #ctld.supply_containers, 1, -1 do
        if ctld.supply_containers[i] == container then
            table.remove(ctld.supply_containers, i)
        end
    end
end

---@param unit Unit
function ctld.pickUpContainer(unit)
    local unit_id = unit:getID()
    trigger.action.outSoundForUnit(unit_id, "transmission1.ogg")

    if unit:inAir() then
        trigger.action.outTextForUnit(unit_id, "Cannot pick up a container while airborne.", 5)
        return
    end

    if ctld.airlift_operation_tracking[unit_id] then
        trigger.action.outTextForUnit(unit_id, "Cannot pick up a container during Strategic Airlift operations.", 5)
        return
    end

    if ctld.isDynamicCargoCapable(unit) then
        trigger.action.outTextForUnit(unit_id, "Use the aircraft cargo system to load containers.", 5)
        return
    end

    local container = ctld.findNearbyContainers(unit:getPoint(), Config.ctld.search_radius)[1]
    if not container then
        trigger.action.outTextForUnit(unit_id, string.format("No supply container within %d m.", Config.ctld.search_radius), 5)
        return
    end

    local user = ctld.users[unit_id]
    if not user then
        user = { parts = {}, unit = unit, is_dynamic_cargo = false }
        ctld.users[unit_id] = user
    end

    if not ctld.hasFreeSlots(container.part, unit, user.parts) or ctld.isOverweight(container.part, unit, user.parts) then
        return
    end

    local container_object = ctld.getContainerObject(container)
    if container_object then
        container_object:destroy()
    end

    ctld.loadContainer(container, unit, user)
    ctld.drawSupplyContainers()
    trigger.action.outTextForUnit(unit_id, string.format("Picked up %s #%d (%d supplies)", container.part.desc, container.number, container.supplies), 5)
end

---@param unit Unit
function ctld.storeContainer(unit)
    local unit_id = unit:getID()
    trigger.action.outSoundForUnit(unit_id, "transmission1.ogg")

    if unit:inAir() then
        trigger.action.outTextForUnit(unit_id, "Cannot store a container while airborne.", 5)
        return
    end

    local container = ctld.findNearbyContainers(unit:getPoint(), Config.ctld.search_radius)[1]
    if not container then
        trigger.action.outTextForUnit(unit_id, string.format("No supply container within %d m, unload it first.", Config.ctld.search_radius), 5)
        return
    end

    local storage_zone = utils.fetchClosestStorageZone(container.point, unit:getCoalition())
    if not storage_zone then
        trigger.action.outTextForUnit(unit_id, "Cannot store the container: No operational supply storage in range.", 5)
        return
    end

    local free_space = utils.getSupplyCapacity(storage_zone) - (storage_zone.local_supplies or 0)
    local stored_supplies = math.min(free_space, container.supplies)
    if stored_supplies <= 0 then
        trigger.action.outTextForUnit(unit_id, string.format("Cannot store the container: %s can not hold more supplies.", storage_zone.name), 5)
        return
    end

    storage_zone.local_supplies = (storage_zone.local_supplies or 0) + stored_supplies
    ctld.spendContainerSupplies({container}, stored_supplies)
    trigger.action.outTextForUnit(unit_id, string.format("Stored %d supplies at %s, %d left in the container.",
        stored_supplies, storage_zone.name, container.supplies), 5)
end

---@param object_name string
function ctld.handleContainerDestroyed(object_name)
    local container = ctld.getContainerFromName(object_name)
    if not container or container.carrier_id then return end

    timer.scheduleFunction(function()
        if container.carrier_id or ctld.getContainerObject(container) then return end
        if not utils.tableContains(ctld.supply_containers, container) then return end

        ctld.removeSupplyContainer(container)
        ctld.drawSupplyContainers()

        trigger.action.outTextForCoalition(container.side, string.format("Sector ALERT: %s #%d destroyed, %d supplies were lost.",
            container.part.desc, container.number, container.supplies), 15)
        trigger.action.outSoundForCoalition(container.side, "alert1.ogg")
    end, {}, timer.getTime() + 2)
end

function ctld.refreshSupplyContainers()
    local max_missing_checks = 1800

    for i = #ctld.supply_containers, 1, -1 do
        local container = ctld.supply_containers[i]

        if container.carrier_id then
            local user = ctld.users[container.carrier_id]

            if not user or not user.unit:isExist() then
                table.remove(ctld.supply_containers, i)

                for part_index = #(user and user.parts or {}), 1, -1 do
                    if user.parts[part_index].container == container then
                        table.remove(user.parts, part_index)
                    end
                end
            end
        else
            local container_object = ctld.getContainerObject(container)

            if not container_object then
                container.is_on_ground = false
                container.missing_checks = container.missing_checks + 1

                if container.missing_checks >= max_missing_checks then
                    table.remove(ctld.supply_containers, i)
                end
            elseif ctld.isContainerOnGround(container_object) then
                container.point = container_object:getPoint()
                container.is_on_ground = true
                container.missing_checks = 0

                if mist.vec.mag(container_object:getVelocity()) < 1 then
                    if container.unloaded_checks then
                        container.unloaded_checks = container.unloaded_checks + 1

                        if container.unloaded_checks >= 2 then
                            ctld.respawnContainer(container, container_object)
                        end
                    elseif ctld.isHiddenFromC130(container) then
                        ctld.respawnContainer(container, container_object)
                    end
                end
            else
                container.is_on_ground = false
                container.missing_checks = 0

                local aircraft = ctld.getCargoAircraft(container_object:getPoint())
                if aircraft then
                    container.side = aircraft:getCoalition()

                    if aircraft:getTypeName() == "C-130J-30" then
                        container.unloaded_checks = 0
                    end
                end
            end
        end
    end

    ctld.drawSupplyContainers()
end

---@param container SupplyContainer
---@return boolean
function ctld.isHiddenFromC130(container)
    local staging_range = 100
    local cargo_system_start_time = 10
    local is_hidden = false

    for unit_name, spawn_time in pairs(ctld.c130_spawn_times) do
        local aircraft = Unit.getByName(unit_name)

        if aircraft and aircraft:isExist() and not aircraft:inAir()
        and mist.utils.get2DDist(aircraft:getPoint(), container.point) <= staging_range then
            if container.spawned_time > spawn_time then
                return false
            end

            if timer.getTime() >= spawn_time + cargo_system_start_time and mist.vec.mag(aircraft:getVelocity()) < 1 then
                is_hidden = true
            end
        end
    end

    if not is_hidden then return false end
    return not ctld.hasAircraftAbove(container.point)
end

---@param point vec3
---@return boolean
function ctld.hasAircraftAbove(point)
    local has_aircraft = false
    local volume = {
        id = world.VolumeType.SPHERE,
        params = { point = point, radius = 50 }
    }

    world.searchObjects({Object.Category.UNIT}, volume, function(object)
        if object and object:isExist() and object:inAir() then
            has_aircraft = true
            return false
        end
        return true
    end)
    return has_aircraft
end

---@param container SupplyContainer
---@param container_object StaticObject
function ctld.respawnContainer(container, container_object)
    local point = container_object:getPoint()
    local heading = mist.getHeading(container_object, true)
    container_object:destroy()

    container.id = ctld.getNextGroupId()
    container.unloaded_checks = nil

    timer.scheduleFunction(function()
        if not utils.tableContains(ctld.supply_containers, container) then return end

        ctld.spawnSupplyContainer(container, point, heading)
        MissionLogger:info("Container #" .. container.number .. " respawned for the C-130 as " .. container.name)
    end, {}, timer.getTime() + 1)
end

---@param point vec3
---@return Unit|nil
function ctld.getCargoAircraft(point)
    local aircraft = nil
    local volume = {
        id = world.VolumeType.SPHERE,
        params = { point = point, radius = 30 }
    }

    world.searchObjects({Object.Category.UNIT}, volume, function(object)
        if object and object:isExist() and ctld.isDynamicCargoCapable(object) then
            aircraft = object
            return false
        end
        return true
    end)
    return aircraft
end

---@class ContainerPile
---@field point vec3
---@field supplies number
---@field containers SupplyContainer[]

---@param containers SupplyContainer[]
---@return ContainerPile[]
function ctld.getContainerPiles(containers)
    local pile_radius = 100
    local piles = {}

    for _, container in ipairs(containers) do
        local container_pile = nil
        for _, pile in ipairs(piles) do
            if mist.utils.get2DDist(pile.point, container.point) <= pile_radius then
                container_pile = pile
                break
            end
        end

        if not container_pile then
            container_pile = { point = container.point, supplies = 0, containers = {} }
            table.insert(piles, container_pile)
        end

        container_pile.supplies = container_pile.supplies + container.supplies
        table.insert(container_pile.containers, container)
    end
    return piles
end

---@param containers SupplyContainer[]
---@return string
function ctld.describeContainers(containers)
    local numbers = {}
    for _, container in ipairs(containers) do
        table.insert(numbers, "#" .. container.number)
    end

    if #numbers == 1 then
        return "Container " .. numbers[1]
    end
    return "Containers " .. table.concat(numbers, ", ")
end

function ctld.drawSupplyContainers()
    if not Config.enable_supply_storage_marks then return end

    for _, side in ipairs({coalition.side.BLUE, coalition.side.RED}) do
        local side_containers = {}
        for _, container in ipairs(ctld.supply_containers) do
            if container.side == side and container.is_on_ground and container.point then
                table.insert(side_containers, container)
            end
        end

        local piles = ctld.getContainerPiles(side_containers)
        local piles_text = ""
        for _, pile in ipairs(piles) do
            piles_text = piles_text .. string.format("%d %d;", pile.point.x, pile.point.z)
        end

        if piles_text ~= (ctld.drawn_container_piles[side] or "") then
            for _, mark_id in ipairs(ctld.container_mark_ids[side] or {}) do
                trigger.action.removeMark(mark_id)
            end

            ctld.drawn_container_piles[side] = piles_text
            ctld.container_mark_ids[side] = {}
            for _, pile in ipairs(piles) do
                for _, mark_id in ipairs(utils.drawSupplyFrame(side, pile.point, Config.ctld.supply_containers.range)) do
                    table.insert(ctld.container_mark_ids[side], mark_id)
                end
            end
        end
    end
end

---@param saved_containers table[]|nil
function ctld.restoreSupplyContainers(saved_containers)
    for _, saved_container in ipairs(saved_containers or {}) do
        local part = ctld.findPartByName(saved_container.part_name)

        if part and part.supply_amount then
            local container = ctld.createSupplyContainer(part, saved_container.supplies, saved_container.side)
            container.number = saved_container.number or container.number
            ctld.spawnSupplyContainer(container, saved_container.point, saved_container.heading)
        else
            MissionLogger:warn("Skipping saved supply container, size missing from the config: " .. tostring(saved_container.part_name))
        end
    end
end

---@param part part
---@param unit Unit
---@param loaded_parts part[]
---@return boolean
function ctld.hasFreeSlots(part, unit, loaded_parts)
    local max_slots = ctld.getAircraftLimit(unit).max_parts
    local needed_slots = part.cargo_slots or 1
    local used_slots = 0
    for _, loaded_part in ipairs(loaded_parts) do
        used_slots = used_slots + (loaded_part.cargo_slots or 1)
    end

    if used_slots + needed_slots <= max_slots then return true end

    trigger.action.outTextForUnit(unit:getID(), string.format("Negative, cannot load part: %s. Max parts limit reached (needs %d, %d of %d used).",
        part.desc, needed_slots, used_slots, max_slots), 5)
    trigger.action.outSoundForUnit(unit:getID(), "transmission1.ogg")
    return false
end

---@param part part
---@param unit Unit
---@param loaded_parts part[]
---@return boolean
function ctld.isOverweight(part, unit, loaded_parts)
    if not Config.ctld.enable_weighted_loading or ctld.isDynamicCargoCapable(unit) then return false end

    local weight_limit = ctld.getAircraftLimit(unit).weight_limit
    local total_weight = part.weight
    for _, loaded_part in ipairs(loaded_parts) do
        total_weight = total_weight + loaded_part.weight
    end

    if total_weight <= weight_limit then return false end

    trigger.action.outTextForUnit(unit:getID(),"Negative, cannot load: "..part.desc..", weight limit exceeded ("..weight_limit.." kg)", 5)
    trigger.action.outSoundForUnit(unit:getID(), "transmission1.ogg")
    return true
end

function ctld.getAircraftLimit(unit)
    for _, acft_limit in ipairs(ctld.aircraft_limits) do
        if unit:getTypeName() == acft_limit.aircraft_type then
            return acft_limit
        end
    end
    return nil
end

function ctld.listOnboardCargo(unit)
    local unit_id = unit:getID()
    local user = ctld.users[unit_id]
    if ctld.isDynamicCargoCapable(unit) then
        trigger.action.outTextForUnit(unit_id,"Cannot list cargo using CTLD. Use dynamic cargo system to see onboard cargo.", 15)
        return
    end

    if user == nil or #user.parts == 0 then
        trigger.action.outTextForUnit(unit_id,"No cargo onboard.", 15)
        return
    end
    local cargo_list = "Loaded Cargo:\n"
    local part_count = {}
    for _, part in ipairs(user.parts) do
        if part.container then
            cargo_list = cargo_list .. string.format("%s #%d (%d supplies)\n", part.desc, part.container.number, part.container.supplies)
        elseif part_count[part.desc] == nil then
            part_count[part.desc] = 1
        else
            part_count[part.desc] = part_count[part.desc] + 1
        end
    end
    for part_desc, count in pairs(part_count) do
        -- find the amount of crates required to build
        local crates_required = 1
        for _, part in ipairs(ctld.parts) do
            if part.desc == part_desc then
                crates_required = part.crates_required or 1
                break
            end
        end

        cargo_list = cargo_list .. string.format("%s x%d (required: %s)\n", part_desc, count,crates_required)
    end

    --weight
    local max_weight = ctld.getAircraftLimit(unit).weight_limit or 0
    local total_weight = 0
    for _, part in ipairs(user.parts) do
        total_weight = total_weight + part.weight
    end
    cargo_list = cargo_list .. string.format("Total Weight: %d / %d kg", total_weight, max_weight
    )

    trigger.action.outTextForUnit(unit_id, cargo_list, 30)
    trigger.action.outSoundForUnit(unit_id, "Radio squelch.ogg")
end

function ctld.isDynamicCargoCapable(unit)
    local unitType = unit:getTypeName()
    for _, cargoUnit in ipairs(ctld.dynamic_cargo_capable_units) do
        if unitType == cargoUnit then
            return true
        end
    end
    return false
end

function ctld.getSecureDistanceFromUnit(unit)
    local rotor_diameter = 19    -- meters  -- ok for UH & CH47
    local secure_dist_from_unit = rotor_diameter
    if unit then
        local unitUserBox = unit:getDesc().box
        if unitUserBox then
            if math.abs(unitUserBox.max.x) >= math.abs(unitUserBox.min.x) then
                secure_dist_from_unit = math.abs(unitUserBox.max.x) + (rotor_diameter/2)
            else
                secure_dist_from_unit = math.abs(unitUserBox.min.x) + (rotor_diameter/2)
            end
	    end
	end
    return secure_dist_from_unit
end

function ctld.getPointAt12Oclock(unit, offset)
    return ctld.getPointAtDirection(unit, offset, 0)
end
function ctld.getPointAt6Oclock(unit, offset)
    return ctld.getPointAtDirection(unit, offset, math.pi)
end

function ctld.getPointAtDirection(unit, offset, direction_in_radian)
    if offset == nil then
        offset = ctld.getSecureDistanceFromUnit(unit)
    end

    local randomOffsetX = math.random(0, Config.ctld.random_crate_spacing * 2) - Config.ctld.random_crate_spacing
    local randomOffsetZ = math.random(0, Config.ctld.random_crate_spacing)

    local position = unit:getPosition()

    ---@diagnostic disable-next-line: deprecated
    local angle    = math.atan2(position.x.z, position.x.x) + direction_in_radian
    local xOffset  = math.cos(angle) * (offset + randomOffsetX)
    local zOffset  = math.sin(angle) * (offset + randomOffsetZ)
    local point    = unit:getPoint()
    return { x = point.x + xOffset, z = point.z + zOffset, y = point.y }
end

---@param unit Unit
---@return vec3
function ctld.getCargoSpawnPoint(unit)
    if unit:getTypeName() == "C-130J-30" then
        return ctld.getPointAt6Oclock(unit, ctld.getSecureDistanceFromUnit(unit))
    end
    return ctld.getPointAt12Oclock(unit, ctld.getSecureDistanceFromUnit(unit))
end

function ctld.cleanPlacedAssets()
    for i = #ctld.placed_assets, 1, -1 do
        local asset = ctld.placed_assets[i]
        local asset_object = nil

        if asset.is_group and asset.group_name then
            asset_object = Group.getByName(asset.group_name)
        elseif asset.type == ctld.AssetTypes.CARGO_CRATES or asset.type == ctld.AssetTypes.STATIC then
            asset_object = StaticObject.getByName(asset.unit_name) or StaticObject.getByName("CRG:" .. asset.unit_name)
        else
            asset_object = Unit.getByName(asset.unit_name)
        end

        if not asset_object or not asset_object:isExist() then
            table.remove(ctld.placed_assets, i)
        end
    end
end

---@param unit Unit
---@return boolean
function ctld.isAssetLimitReached(unit)
    local op_context = ctld.fetchOperationContextForUnit(unit)
    if op_context and op_context.operation_id then return false end
    if #ctld.placed_assets < Config.ctld.max_placed_assets then return false end

    ctld.cleanPlacedAssets()
    if #ctld.placed_assets < Config.ctld.max_placed_assets then return false end

    trigger.action.outTextForUnit(unit:getID(), "Maximum placed assets limit reached ("..Config.ctld.max_placed_assets..").", 5)
    trigger.action.outSoundForUnit(unit:getID(), "transmission1.ogg")
    return true
end

---Pick the first unused FARP name from Config.ctld.FARP_names.
---Returns nil if every configured name is already in use by an active FARP.
---@return string|nil display_name e.g. "FARP Callisto"
function ctld.pickFARPName()
    for _, candidate in ipairs(Config.ctld.FARP_names) do
        local taken = false
        for _, farp in ipairs(ctld.FARPs) do
            if farp.display_name == "FARP " .. candidate then
                taken = true
                break
            end
        end
        if not taken then
            return "FARP " .. candidate
        end
    end
    return nil
end

---Distance (m) to the nearest zone, or math.huge if there are no zones.
---@param point vec3
---@return number nearest_distance
---@return ZoneHandler|nil nearest_zone
function ctld.nearestZoneDistance(point)
    local nearest = math.huge
    local nearest_zone = nil
    for _, zone in ipairs(zones) do
        if zone.zone and zone.zone.point then
            local dist = mist.utils.get2DDist(point, zone.zone.point)
            if dist < nearest then
                nearest = dist
                nearest_zone = zone
            end
        end
    end
    return nearest, nearest_zone
end

---@param side coalition.side
---@param center_point vec3
---@param farp_name string name for the Invisible FARP pad (also the warehouse key)
---@return string|nil farp_name spawned pad name, nil on failure
---@return string|nil linked_group spawned defence vehicle group name
function ctld.spawnFARPAssets(side, center_point, farp_name)
    local country_name_id = country.id.CJTF_BLUE
    if side == coalition.side.RED then
        country_name_id = country.id.CJTF_RED
    end

    local base_x = center_point.x
    local base_y = center_point.z

    -- Unique callsign/frequency per FARP so constructed pads don't collide on ATC.
    local heliport_callsign_id = 1
    for i, candidate in ipairs(Config.ctld.FARP_names) do
        if farp_name == "FARP " .. candidate then
            heliport_callsign_id = i
            break
        end
    end
    local heliport_frequency = string.format("%.1f", 127.5 + (heliport_callsign_id - 1))

    -- Static layout is shared with UnitHandler.initFARP (zone FARPs).
    local farp_statics_to_spawn = Config.farp_assets.statics

    local spawned_pad = nil

    for _, static_data in ipairs(farp_statics_to_spawn) do
        local static_point = {
            x = base_x + static_data.offset_x,
            y = base_y + static_data.offset_y
        }

        if static_data.type == "FARP" or static_data.type == "Invisible FARP" then
            local new_static = coalition.addStaticObject(country_name_id, {
                ["category"] = static_data.category,
                ["shape_name"] = static_data.shape_name,
                ["type"] = static_data.type,
                ["unitId"] = mist.getNextUnitId(),
                ["x"] = static_point.x,
                ["y"] = static_point.y,
                ["name"] = farp_name,
                ["heading"] = 0,
                ["dead"] = false,
                ["dynamicSpawn"] = true,
                ["allowHotStart"] = true,
                ["heliport_frequency"] = heliport_frequency,
                ["heliport_modulation"] = 0,
                ["heliport_callsign_id"] = heliport_callsign_id
            })
            if new_static and new_static.getName then
                spawned_pad = new_static:getName()
            end
        else
            mist.dynAddStatic({
                type = static_data.type,
                shape_name = static_data.shape_name,
                name = string.format("ctld_farp_%d", ctld.getNextGroupId()),
                country = country_name_id,
                category = static_data.category,
                x = static_point.x,
                y = static_point.y,
                heading = 0
            })
        end
    end

    if not spawned_pad then
        MissionLogger:error("CTLD: Failed to construct FARP, no FARP pad spawned.")
        return nil, nil
    end

    -- Fuel the constructed FARP (mirrors UnitHandler.initFARP).
    WarehouseManager:addLiquids(spawned_pad)

    -- Spawn the FARP vehicle group, mirroring UnitHandler.initFARP.
    local group_spawn_point = {
        x = base_x + Config.farp_assets.vehicles.offset_x,
        y = base_y + Config.farp_assets.vehicles.offset_y
    }
    local linked_group_name = nil
    local group_template_name_side
    if side == coalition.side.RED then
        group_template_name_side = GroupData.COMMON_ASSETS.RED.farp
    else
        group_template_name_side = GroupData.COMMON_ASSETS.BLUE.farp
    end
    local group_template_name = EraSystem.resolveTaskTemplateName(group_template_name_side)
    if group_template_name then
        local vehicles_gr = mist.teleportToPoint({
            groupName = group_template_name,
            point = group_spawn_point,
            action = 'clone',
            disperse = false,
            initTasks = true,
            anyTerrain = true
        })
        if vehicles_gr and vehicles_gr.name then
            linked_group_name = vehicles_gr.name
        end
    end

    return spawned_pad, linked_group_name
end

---@param unit Unit
---@param center_point vec3
---@param linked_zone ZoneHandler|nil
---@param assigned_name string display name for the FARP (e.g. "FARP Callisto")
---@return ConstructedFARP|nil
function ctld.buildFARP(unit, center_point,linked_zone, assigned_name)
    local side = unit:getCoalition()

    local farp_name, linked_group_name = ctld.spawnFARPAssets(side, center_point, assigned_name)
    if not farp_name then return nil end

    ---@type ConstructedFARP
    local farp = {
        farp_name = farp_name,
        display_name = assigned_name,
        point = center_point,
        coalition = side,
        linked_zone = linked_zone,
        linked_group = linked_group_name
    }
    table.insert(ctld.FARPs, farp)

    -- Refresh resupply menus
    CommandHandler.requestMenuRefresh(farp.coalition)

    return farp
end

---@param unit Unit
---@return boolean
function ctld.tryConstructFARP(unit)
    local unit_id = unit:getID()
    local unit_pos = unit:getPoint()
    local coalition_side = unit:getCoalition()
    local current_zone = utils.getZoneOfUnitFromPosition(unit_pos)

    local farp_cfg = Config.ctld.farp_construction or {}
    local required_supplies = farp_cfg.required_supplies or 300
    local min_zone_distance = farp_cfg.min_zone_distance or 5000
    local spawn_distance = farp_cfg.spawn_distance or 150

    -- The FARP is centered ahead of the constructing unit's nose so the pads and assets
    -- don't spawn on top of it.
    local heading = mist.getHeading(unit, true) or 0
    local center_x = unit_pos.x + math.cos(heading) * spawn_distance
    local center_z = unit_pos.z + math.sin(heading) * spawn_distance
    local center = {
        x = center_x,
        z = center_z,
        y = land.getHeight({ x = center_x, y = center_z })
    }

    if land.getSurfaceType({ x = center_x, y = center_z }) == land.SurfaceType.WATER then
        trigger.action.outTextForUnit(unit_id, string.format(
            "Cannot construct FARP. The area %.0f m ahead of you is water.", spawn_distance), 10)
        trigger.action.outSoundForUnit(unit_id, "transmission1.ogg")
        return false
    end

    -- Block construction too close to any existing zone.
    local nearest_dist, nearest_zone = ctld.nearestZoneDistance(center)
    if nearest_dist < min_zone_distance then
        trigger.action.outTextForUnit(unit_id, string.format(
            "Cannot construct FARP. Too close to %s (%.0f m). Must be at least %.0f m from any zone.",
            nearest_zone and nearest_zone.name or "a zone", nearest_dist, min_zone_distance), 10)
        trigger.action.outSoundForUnit(unit_id, "transmission1.ogg")
        return false
    end

    -- Require enough supplies in the nearby containers to build the FARP.
    local containers = ctld.findNearbyContainers(unit_pos, Config.ctld.supply_containers.range)
    local available_supplies = ctld.countContainerSupplies(containers)
    if available_supplies < required_supplies then
        trigger.action.outTextForUnit(unit_id, string.format(
            "Cannot construct FARP. Requires %d supplies in nearby containers, found %d.",
            required_supplies, available_supplies), 10)
        trigger.action.outSoundForUnit(unit_id, "transmission1.ogg")
        return false
    end

    if current_zone and (current_zone.zone_type == ZoneTypes.FARP or current_zone.zone_type == ZoneTypes.ROADBASE) and current_zone.linked_farp then
        local existing_farp = Airbase.getByName(current_zone.linked_farp)
        if existing_farp then
            trigger.action.outTextForUnit(unit_id, "Negative, this FARP zone is already operational.", 5)
            trigger.action.outSoundForUnit(unit_id, "transmission1.ogg")
            return false
        end
        current_zone.linked_farp = nil
    end

    -- Reserve a FARP name from the config list; reject if none are free.
    local assigned_name = ctld.pickFARPName()
    if not assigned_name then
        trigger.action.outTextForUnit(unit_id,
            "Cannot construct FARP. No FARP designations available.", 10)
        trigger.action.outSoundForUnit(unit_id, "transmission1.ogg")
        return false
    end

    local farp = ctld.buildFARP(unit, center, current_zone, assigned_name)
    if not farp then
        trigger.action.outTextForUnit(unit_id, "Failed to construct FARP.", 5)
        trigger.action.outSoundForUnit(unit_id, "transmission1.ogg")
        return false
    end

    ctld.spendContainerSupplies(containers, required_supplies)

    ctld.displayConstructedFarp(farp, unit_id)
    return true
end

-- Sounds and text included
---@param farp ConstructedFARP
---@param unit_id any|nil
function ctld.displayConstructedFarp(farp, unit_id)
    if not farp then return end
    if farp.linked_zone then
        farp.linked_zone:drawF10(string.format("%s Operational", farp.display_name or farp.farp_name))

        if unit_id then
        trigger.action.outTextForUnit(unit_id,string.format("FARP constructed at %s and active.", farp.linked_zone.name),10)
        end
    else
        if farp.mark_id then
            trigger.action.removeMark(farp.mark_id)
        end
        local next_id = nextMarkId()
        farp.mark_id = next_id

        if unit_id then
        trigger.action.outTextForUnit(unit_id,"FARP constructed and active.",10)
        end
        trigger.action.textToAll(farp.coalition,next_id,farp.point,{0, 0.1, 0.5, 1},{0.5, 0.8, 1, 0.3},13,true,string.format(" %s", farp.display_name or farp.farp_name))
    end

    if not unit_id then return end
    trigger.action.outSoundForUnit(unit_id, "transmission1.ogg")
end

---@param unit Unit
---@param part part
function ctld.spawnCargoCrate(unit,part)
    local op_context = ctld.fetchOperationContextForUnit(unit)

    local point = ctld.getPointAt12Oclock(unit, ctld.getSecureDistanceFromUnit(unit))
    if unit:getTypeName() == "C-130J-30" then
        point = ctld.getPointAt6Oclock(unit, ctld.getSecureDistanceFromUnit(unit))
    end
    MissionLogger:info(string.format("Spawning cargo crate %s", part.name))

    local type_to_spawn = Config.ctld.cargo_crate_template
    if utils.tableContains(CargoCrates, part.name) then
        type_to_spawn = part.name
    end

    local crate = mist.dynAddStatic({
        type = type_to_spawn,
        name = Config.ctld.packed_asset_prefix..part.name.."_"..ctld.getNextGroupId(),
        country = unit:getCountry(),
        category = "Cargos",
        x = point.x,
        y = point.z
    })
    if crate then
        if op_context and op_context.operation_id then
            ctld.registerOperationAsset(op_context.operation_id, {
                unit_name = crate.name,
                part_name = part.name,
                point = point,
                object_type = "static",
                coalition = unit:getCoalition()
            })
        else
            table.insert(ctld.placed_assets, {
                unit_name = crate.name,
                asset_name = type_to_spawn,
                part_name = part.name,
                point = point,
                type = ctld.AssetTypes.CARGO_CRATES,
                coalition = unit:getCoalition()
            })
        end
    end
end

---@param unit Unit
---@param part part
function ctld.spawnTroop(unit,part)
    local op_context = ctld.fetchOperationContextForUnit(unit)

    local point = ctld.getPointAt12Oclock(unit, ctld.getSecureDistanceFromUnit(unit))
    if unit:getTypeName() == "C-130J-30" then
        point = ctld.getPointAt6Oclock(unit, ctld.getSecureDistanceFromUnit(unit))
    end
    local spawn_heading = mist.getHeading(unit) or 0

    local u_id = mist.getNextUnitId()
    local unit_name = Config.ctld.packed_asset_prefix .. part.name .. "_" .. u_id
    local troop = mist.dynAdd({
    units = {
        {
        type = part.name,
        unitId = u_id,
        name = unit_name,
        x = point.x,
        y = point.z,
        heading = spawn_heading,
    }
    },
    country = unit:getCountry(),
    category = Group.Category.GROUND,
    })
    if troop then
        if op_context and op_context.operation_id then
            ctld.registerOperationAsset(op_context.operation_id, {
                unit_name = unit_name,
                part_name = part.name,
                point = point,
                object_type = "unit",
                coalition = unit:getCoalition()
            })
        else
            table.insert(ctld.placed_assets, {
                unit_name = unit_name,
                asset_name = part.name,
                part_name = part.name,
                point = point,
                heading = spawn_heading,
                type = ctld.AssetTypes.TROOPS,
                coalition = unit:getCoalition()
            })
        end
    end
end

--- Performance-friendly periodic check for destroyed FARPs
--- Monitors Invisible FARP markers; if destroyed, removes FARP and notifies coalition
function ctld.monitorFARPDestruction()
    if not ctld.FARPs or #ctld.FARPs == 0 then
        return
    end

    local destroyed_farps = {}
    for i, farp in ipairs(ctld.FARPs) do
        -- Check if any units are near the FARP
        local invisible_farp = StaticObject.getByName(farp.farp_name)
        if not invisible_farp or not invisible_farp:isExist() then
            table.insert(destroyed_farps, i)
        else
            local sphere = {
                id = world.VolumeType.SPHERE,
                params = {
                    point = farp.point,
                    radius = 200 -- Check within 200m for any units (to catch FARPs that are heavily damaged but not fully destroyed)
                }
            }
            local units_nearby = false
            world.searchObjects({Object.Category.UNIT, Object.Category.STATIC}, sphere, function(obj)
                if obj and obj:isExist() then
                    units_nearby = true
                    return false -- Stop searching, we found a unit near the FARP
                end
                return true
            end)
            if not units_nearby then
                table.insert(destroyed_farps, i)
            end
        end


    end

    -- Remove destroyed FARPs (iterate in reverse to avoid index shifts)
    for i = #destroyed_farps, 1, -1 do
        local idx = destroyed_farps[i]
        local farp = ctld.FARPs[idx]
        if farp then
            local farp_display_name = farp.display_name or farp.farp_name

            MissionLogger:info(string.format("FARP %s destroyed. Removing from active FARPs.", farp_display_name))

            -- Broadcast to coalition
            trigger.action.outTextForCoalition(farp.coalition,string.format("Sector ALERT: %s FARP has been destroyed.", farp_display_name),10)
            trigger.action.outSoundForCoalition(farp.coalition,"alert1.ogg")
            timer.scheduleFunction(function ()
                trigger.action.outSoundForCoalition(farp.coalition,"alert1.ogg")
            end,{},timer.getTime()+1)

            -- Remove FARP from registry
            table.remove(ctld.FARPs, idx)
            -- Remove FARP from ctld assets table
            for j = #ctld.placed_assets, 1, -1 do
                local asset = ctld.placed_assets[j]
                if asset.unit_name == farp.farp_name then
                    table.remove(ctld.placed_assets, j)
                end
            end

            -- Remove invisible farp
            local invisible_farp = StaticObject.getByName(farp.farp_name)
            if invisible_farp and invisible_farp:isExist() then
                invisible_farp:destroy()
            end

            -- Remove the FARP defence vehicle group
            if farp.linked_group then
                local grp = Group.getByName(farp.linked_group)
                if grp and grp:isExist() then
                    grp:destroy()
                end
            end

            -- Update linked zone if applicable
            if farp.linked_zone then
                farp.linked_zone:drawF10()
            elseif farp.mark_id then
                trigger.action.removeMark(farp.mark_id)
            end
        end
    end
end

function ctld.isPackedAsset(asset_name)
    -- Matches with prefix in config (crates loaded in a cargo bay are renamed "CRG:<name>")
    asset_name = asset_name:gsub("^CRG:", "")
    return string.sub(asset_name, 1, #Config.ctld.packed_asset_prefix) == Config.ctld.packed_asset_prefix
end

---Dynamic cargo sitting inside an aircraft's cargo bay is renamed with a "CRG:" prefix.
---@param asset_name string
---@return boolean
function ctld.isInCargoBay(asset_name)
    return string.sub(asset_name, 1, 4) == "CRG:"
end

---Whether an object sits inside the unit's fuselage (loaded cargo is not always renamed "CRG:").
---@param obj Object
---@param unit Unit
---@return boolean
function ctld.isObjectInUnitCargoBay(obj, unit)
    if ctld.isInCargoBay(obj:getName()) then return true end

    local point = obj:getPoint()
    local ground_y = land.getHeight({ x = point.x, y = point.z })
    if point.y <= ground_y + Config.operations.strategic_airlift.boarded_object_height_agl then
        return false
    end

    local box = unit:getDesc().box
    if not box then return false end
    local pos = unit:getPosition()
    local d = mist.vec.sub(point, pos.p)
    local lx = mist.vec.dp(d, pos.x)
    local lz = mist.vec.dp(d, pos.z)

    local fuselage_half_width = 3
    return lx >= box.min.x and lx <= box.max.x
        and math.abs(lz) <= fuselage_half_width
end

function ctld.isUnpackedAsset(asset_name)
    -- Matches with prefix in config
    return string.sub(asset_name, 1, #Config.ctld.unpacked_asset_prefix) == Config.ctld.unpacked_asset_prefix
end

function ctld.getUnpackedPartName(asset_name)
    return asset_name:match("^" .. Config.ctld.unpacked_asset_prefix .. "(.+)_%d+$")
end

function ctld.getPackedPartName(asset_name)
    if not asset_name then return nil end
    asset_name = asset_name:gsub("^CRG:", "")
    return asset_name:match("^" .. Config.ctld.packed_asset_prefix .. "(.+)_%d+$")
end


---@param part_name string
---@return part|nil
function ctld.findPartByName(part_name)
    for _, part in ipairs(ctld.parts) do
        if part.name == part_name then
            return part
        end
    end
    return nil
end



---@param unit Unit|nil
---@return OperationContext|nil
function ctld.fetchOperationContextForUnit(unit)
    if not unit then return nil end
    return ctld.operation_contexts[unit:getID()]
end

---@param unit Unit|nil
---@param context OperationContext|nil
function ctld.setOperationContextForUnit(unit, context)
    if not unit then return end
    ctld.operation_contexts[unit:getID()] = context
end

---@param unit Unit|nil
function ctld.clearOperationContextForUnit(unit)
    if not unit then return end
    local unit_id = unit:getID()
    ctld.operation_contexts[unit_id] = nil
    ctld.airlift_operation_tracking[unit_id] = nil
end

---@param operation_id string|nil
function ctld.clearOperationContextForOperation(operation_id)
    if not operation_id then return end

    for unit_id, context in pairs(ctld.operation_contexts) do
        if context and context.operation_id == operation_id then
            ctld.operation_contexts[unit_id] = nil
            ctld.airlift_operation_tracking[unit_id] = nil
        end
    end
end

---@param operation_id string|nil
---@param asset OperationAsset|nil
function ctld.registerOperationAsset(operation_id, asset)
    if not operation_id or not asset then return end
    if not ctld.operation_assets[operation_id] then
        ctld.operation_assets[operation_id] = {}
    end
    asset.operation_id = operation_id
    table.insert(ctld.operation_assets[operation_id], asset)
end

---@param operation_id string|nil
---@return OperationAsset[]
function ctld.fetchOperationAssets(operation_id)
    if not operation_id then return {} end
    return ctld.operation_assets[operation_id] or {}
end

---@param operation_id string|nil
function ctld.clearOperationAssets(operation_id)
    if not operation_id then return end

    local assets = ctld.operation_assets[operation_id]
    if not assets then
        return
    end

    for _, asset in ipairs(assets) do
        local obj = nil
        if asset.object_type == "static" then
            obj = StaticObject.getByName(asset.unit_name)
        elseif asset.object_type == "group" then
            obj = Group.getByName(asset.unit_name)
        else
            obj = Unit.getByName(asset.unit_name)
        end

        if obj and obj:isExist() then
            obj:destroy()
        end
    end

    ctld.operation_assets[operation_id] = nil
end

---@param operation_id string|nil
---@return table<string, number>
function ctld.getOperationLoads(operation_id)
    local counts = {}
    if not operation_id then return counts end

    for unit_id, context in pairs(ctld.operation_contexts) do
        if context and context.operation_id == operation_id then
            local user = ctld.users[unit_id]
            if user and user.parts then
                for _, part in ipairs(user.parts) do
                    counts[part.name] = (counts[part.name] or 0) + 1
                end
            end
        end
    end

    return counts
end

---@param operation_id string|nil
function ctld.clearOperationLoads(operation_id)
    if not operation_id then return end

    for unit_id, context in pairs(ctld.operation_contexts) do
        if context and context.operation_id == operation_id then
            local user = ctld.users[unit_id]
            if user then
                user.parts = {}
            end
            ctld.airlift_operation_tracking[unit_id] = nil
            ctld.operation_contexts[unit_id] = nil
        end
    end
end
