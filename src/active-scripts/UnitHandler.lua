UnitHandler = {}
do
    ---@param zone ZoneHandler
    ---@param point vec2
    ---@param scenery_clear_radius number
    ---@return vec2|nil
    local function findSceneryClearPoint(zone, point, scenery_clear_radius)
        if not Disposition then return nil end
        local clear_points = Disposition.getSimpleZones(mist.utils.makeVec3GL(point), 200, scenery_clear_radius, 1)
        local clear_point = clear_points and clear_points[1]
        if clear_point and zone:isPointInsideZone(clear_point)
        and mist.utils.get2DDist(clear_point, zone.zone.point) >= Config.unit_spawn_inner_radius then
            return clear_point
        end
        return nil
    end

    ---@param zone ZoneHandler
    ---@param max_tries number|nil
    ---@param clear_radius number|nil
    ---@param runway_clear_radius number|nil -- for taxiways also
    ---@param scenery_clear_radius number|nil
    ---@return vec2
    function UnitHandler.findClearPoint(zone, max_tries, clear_radius, runway_clear_radius, scenery_clear_radius)
        max_tries = max_tries or 6
        clear_radius = clear_radius or 50
        local last
        for i = 1, max_tries do
            ---@type vec2|nil
            local candidate = mist.getRandomPointInZone(zone.name,Config.unit_spawn_inner_radius)
            if candidate and scenery_clear_radius then
                candidate = findSceneryClearPoint(zone, candidate, scenery_clear_radius)
            end

            if candidate and mist.isTerrainValid(candidate,{"LAND"}) then
                local is_runway = false

                if runway_clear_radius and runway_clear_radius > 0 then
                    local r = runway_clear_radius
                    local sample_point = {x = candidate.x, y = candidate.y}
                    if land.getSurfaceType(candidate) == land.SurfaceType.RUNWAY then
                        is_runway = true
                    else
                        sample_point.x = candidate.x - r
                        sample_point.y = candidate.y + r
                        if land.getSurfaceType(sample_point) == land.SurfaceType.RUNWAY then
                            is_runway = true
                        else
                            sample_point.x = candidate.x - r
                            sample_point.y = candidate.y - r
                            if land.getSurfaceType(sample_point) == land.SurfaceType.RUNWAY then
                                is_runway = true
                            else
                                sample_point.x = candidate.x + r
                                sample_point.y = candidate.y + r
                                if land.getSurfaceType(sample_point) == land.SurfaceType.RUNWAY then
                                    is_runway = true
                                else
                                    sample_point.x = candidate.x + r
                                    sample_point.y = candidate.y - r
                                    if land.getSurfaceType(sample_point) == land.SurfaceType.RUNWAY then
                                        is_runway = true
                                    end
                                end
                            end
                        end
                    end
                end

                if not is_runway then
                    last = candidate
                    local found = false

                    if clear_radius then
                        local vol = { id = world.VolumeType.SPHERE, params = { point = mist.utils.makeVec3GL(candidate), radius = clear_radius } }
                        world.searchObjects({Object.Category.UNIT,Object.Category.STATIC}, vol, function() found = true return false end)
                    end

                    if not found then return candidate end
                end
            end
        end
        if not last and scenery_clear_radius then
            return UnitHandler.findClearPoint(zone, max_tries, clear_radius, runway_clear_radius)
        end
        if not last then return mist.utils.makeVec2(zone.zone.point) end
        return mist.utils.makeVec2(last)
    end

    ---@param group_name string
    ---@param from_zone ZoneHandler
    function UnitHandler.abortHeliCapture(group_name, from_zone)
        local group = Group.getByName(group_name)
        if not group or not group:isExist() then return end

        local HELO_LZ_TO_MAX_RADIUS_FROM_CENTER = 200 --meters
        local max_radius = from_zone.zone.radius or 200
        if from_zone.zone.radius > HELO_LZ_TO_MAX_RADIUS_FROM_CENTER then max_radius = HELO_LZ_TO_MAX_RADIUS_FROM_CENTER end

        local safe_lz_pos = utils.rndPointFromCenter(from_zone.zone.point,15,max_radius)
        for i=0,10 do
            if from_zone:isPointClearOfUnits(safe_lz_pos,30) then
                break
            else safe_lz_pos = utils.rndPointFromCenter(from_zone.zone.point,15,max_radius) end
        end

        local helo_controller = group:getController()

        helo_controller:resetTask()

        timer.scheduleFunction(function ()
            helo_controller:setTask({
                id = "Land",
                params = {
                    x = safe_lz_pos.x,
                    y = safe_lz_pos.z
                }
            })
        end, {}, timer.getTime()+2)


        helo_controller:setOption(AI.Option.Air.id.REACTION_ON_THREAT,
            AI.Option.Air.val.REACTION_ON_THREAT.PASSIVE_DEFENCE)

        -- set aborted flag if not already set
        local heli = EnrouteManager:findByGroup(group_name)
        if heli then  heli.aborted = true end

    end

    ---@param potential_birth_zone ZoneHandler
    function UnitHandler.checkRedirectAbortedCaptureHeli(potential_birth_zone)
        -- MissionLogger:info("Checking for potential aborted heli redirect")
        for _,heli in ipairs(EnrouteManager.enroutes) do
            if heli.from_zone.name == potential_birth_zone.name and heli.aborted then
                local closest_zone, _ = potential_birth_zone:getClosestZone(heli.side)
                if closest_zone then
                    UnitHandler.abortHeliCapture(heli.group_name, closest_zone)
                    heli.from_zone = closest_zone
                    MissionLogger:info("Aborted Helo capture redirected to closest zone: " ..heli.group_name .. " to zone: " .. closest_zone.zone.name)
                else
                    MissionLogger:info("Aborted Helo capture could not be redirected, no closest zone found, destroying it: " ..heli.group_name)
                    local group = Group.getByName(heli.group_name)
                    if group and group:isExist() then group:destroy() end
                    EnrouteManager:remove(heli.group_name)
                end
            end
        end
    end

    ---@param convoy_group Group
    ---@return boolean
    function UnitHandler.checkConvoyMoving(convoy_group)
            -- group must exist
            if not convoy_group or not convoy_group.isExist or not convoy_group:isExist() then return false end

            local units = convoy_group.getUnits and convoy_group:getUnits() or {}
            if #units == 0 then return false end

            for _, un in ipairs(units) do
                if un and un.isExist and un:isExist() then
                    local vel = un.getVelocity and un:getVelocity()
                    if vel then
                        if (mist.vec.mag(vel) or 0) > 0.1 then
                            return true
                        end
                    end
                end
            end
            return false
    end

    --- Update the units in the zone depending on tier and side
    ---@param zone ZoneHandler
    function UnitHandler.updateZoneUnits(zone)
        -- first remove all existing units
        for _, group_name in pairs(zone.linked_groups) do
            local group = Group.getByName(group_name)
            if group and group:isExist() then
                group:destroy()
            end
        end
        zone.linked_groups = {}

        -- then respawn new units
        UnitHandler.initZoneUnits(zone)

    end

    local function bumpZoneStat(zone, spawned_any)
        if not spawned_any then return end
        local red = (zone.side == coalition.side.RED)
        local zt = zone.zone_type
        if zt == ZoneTypes.STRONGPOINT then
            if red then stats.red_strongpoints = stats.red_strongpoints + 1
            else stats.blue_strongpoints = stats.blue_strongpoints + 1 end
        elseif zt == ZoneTypes.LOGISTICS then
            if red then stats.red_logistics_zone = stats.red_logistics_zone + 1
            else stats.blue_logistics_zone = stats.blue_logistics_zone + 1 end
        elseif zt == ZoneTypes.SAMSITE then
            if red then stats.red_sam_sites = stats.red_sam_sites + 1
            else stats.blue_sam_sites = stats.blue_sam_sites + 1 end
        elseif zt == ZoneTypes.COMMS then
            if red then stats.red_comms_zones = stats.red_comms_zones + 1
            else stats.blue_comms_zones = stats.blue_comms_zones + 1 end
        elseif zt == ZoneTypes.EWSITE then
            if red then stats.red_ew_zones = stats.red_ew_zones + 1
            else stats.blue_ew_zones = stats.blue_ew_zones + 1 end
        elseif zt == ZoneTypes.AIRBASE then
            if red then stats.red_airbases = stats.red_airbases + 1
            else stats.blue_airbases = stats.blue_airbases + 1 end
        elseif zt == ZoneTypes.FARP then
            if red then stats.red_farp_zones = stats.red_farp_zones + 1
            else stats.blue_farp_zones = stats.blue_farp_zones + 1 end
        end
    end

    ---@param zone ZoneHandler
    function UnitHandler.initZoneUnits(zone)
        if not zone or zone.side == coalition.side.NEUTRAL then return end
        if zone.zone_type == nil then return end

        local compositions = UnitComposer.compose(zone)
        local spawned_any = false

        local spawn_country = (zone.side == coalition.side.BLUE)
            and country.id.CJTF_BLUE or country.id.CJTF_RED

        for _, comp in ipairs(compositions) do
            local gt = comp.group_table
            if gt and gt.units and #gt.units > 0 then
                local grp = coalition.addGroup(spawn_country, Group.Category.GROUND, gt)
                if grp and grp:getUnit(1) then
                    table.insert(zone.linked_groups, gt.name)
                    spawned_any = true
                else
                    MissionLogger:error("[UnitHandler] addGroup failed for ".. tostring(gt.name) .. " (" .. tostring(comp.country) .. ")")
                end
            end
        end

        bumpZoneStat(zone, spawned_any)
    end

    ---@param zone ZoneHandler
    ---@return boolean
    function UnitHandler.spawnSupplyStatic(zone)
        local country_name = 82 -- UN Peace Keepers

        local depot_point = UnitHandler.findClearPoint(zone,30,200,40,40)

        local supply_static = EraSystem.getSupplyStatic(zone)

        local ammo_depot = mist.dynAddStatic({
            type = supply_static.type,
            country = country_name,
            category = supply_static.category,
            x = depot_point.x,
            y = depot_point.y
        })
        if ammo_depot then
            zone.linked_supply_static_intact = true
            zone.linked_supply_static = ammo_depot.name
            zone.linked_supply_static_last_destroyed = nil
            table.insert(zone.linked_statics, ammo_depot.name)
            return true
        end
        return false
    end

    ---@param zone ZoneHandler
    ---@return boolean
    function UnitHandler.initStatics(zone)
        if zone.side == coalition.side.NEUTRAL
        and not zone.linked_supply_static_intact
        and not (zone.zone_type == ZoneTypes.COMMS and zone.comms_tower_intact == true) then
            return false
        end
        local country_name = 82 -- UN Peace Keepers

        if zone.zone_type == ZoneTypes.LOGISTICS or zone.zone_type == ZoneTypes.AIRBASE
        or zone.zone_type == ZoneTypes.FARP or zone.zone_type == ZoneTypes.ROADBASE then
            if zone.linked_supply_static_intact == false then return false end

            return UnitHandler.spawnSupplyStatic(zone)

        elseif zone.zone_type == ZoneTypes.COMMS then
            if zone.comms_tower_intact == false then return false end
            local point = UnitHandler.findClearPoint(zone, 30, 50)

            local comms_tower = mist.dynAddStatic({
                type = "Comms tower M",
                country = country_name,
                category = "Fortifications",
                x = point.x,
                y = point.y})
            if comms_tower then
                zone.comms_tower_intact = true
                zone.linked_comms_tower = comms_tower.name

                utils.editCommsAntennasCount(zone.side, 1)

                table.insert(zone.linked_statics, comms_tower.name)
                return true
            else
                MissionLogger:error("Could not spawn comms tower for ".. zone.name)
            end
        end
        return false
    end

    ---@return table<string, boolean> set of late-activated group names -> true
    local function getLateActivatedGroupNames()
        local names = {}
        local mission = env and env.mission
        local coalitions = mission and mission.coalition
        if not coalitions then return names end
        local delayed_groups_count = 0
        for _, coal in pairs(coalitions) do
            if type(coal) == "table" and coal.country then
                for _, country in pairs(coal.country) do
                    if type(country) == "table" then
                        for _, cat in pairs(country) do
                            if type(cat) == "table" and cat.group then
                                for _, group in pairs(cat.group) do
                                    if type(group) == "table" and (tonumber(group.start_time) or 0) > 0 then
                                        delayed_groups_count = delayed_groups_count + 1
                                    end
                                    if type(group) == "table" and group.name
                                       and group.lateActivation then
                                        names[group.name] = true
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end
        if delayed_groups_count > 0 then
            MissionLogger:warn(string.format("%d group(s) have a non-zero start_time: the .miz was likely modified by an external tool (e.g. time injection)", delayed_groups_count))
        end
        return names
    end

    local function isLogisticsAssetUsed(asset_key)
        if asset_key == "capture_helicopter"
        or asset_key == "reinforcement_helicopter"
        or asset_key == "LHA_capture_helicopter" then
            return EraSystem.isHelicopterEraCapable()
        end
        if asset_key == "resupply_aircraft" then
            return EraSystem.isAirResupplyEraCapable()
        end
        return true
    end

    ---@return table[] list of { name=string, path=string, own_entry=boolean }
    local function collectCommonAssetTemplateRefs()
        local refs = {}
        local assets = GroupData and GroupData.COMMON_ASSETS
        if not assets then return refs end
        for side_key, side_tbl in pairs(assets) do
            if type(side_tbl) == "table" then
                for asset_key, asset_val in pairs(side_tbl) do
                    if isLogisticsAssetUsed(asset_key) then
                        -- The actual spawn target (with fallback) ...
                        local resolved = EraSystem.resolveTaskTemplateName(asset_val)
                        -- ... and whether it is the active era's OWN entry.
                        local strict = EraSystem.resolveTaskTemplateNameStrict(asset_val)
                        if type(resolved) == "string" then
                            refs[#refs + 1] = {
                                name = resolved,
                                path = "COMMON_ASSETS." .. tostring(side_key) .. "." .. tostring(asset_key),
                                own_entry = (strict ~= nil),
                            }
                        end
                    end
                end
            end
        end
        return refs
    end

    ---@return boolean ok true when every referenced group was found
    function UnitHandler.validateGroupTemplates()
        local present = getLateActivatedGroupNames()
        local refs = collectCommonAssetTemplateRefs()

        local missing_paths = {}   -- name -> { path, ... }
        local missing_own = {}     -- name -> boolean (any ref was an own-entry)
        local missing_order = {}   -- preserves first-seen order for stable output
        for _, ref in ipairs(refs) do
            if not present[ref.name] then
                if not missing_paths[ref.name] then
                    missing_paths[ref.name] = {}
                    missing_order[#missing_order + 1] = ref.name
                end
                table.insert(missing_paths[ref.name], ref.path)
                missing_own[ref.name] = missing_own[ref.name] or ref.own_entry
            end
        end

        if #missing_order == 0 then
            MissionLogger:info("Group template validation passed: all referenced late-activated groups exist.")
            return true
        end

        for _, name in ipairs(missing_order) do
            local paths = table.concat(missing_paths[name], ", ")
            local advice
            if missing_own[name] then
                advice = "Create that group in the mission editor (Late Activation, exact name), "
                    .. "OR remove the per-era entry so it falls back to the base/MODERN group."
            else
                advice = "Check the mission editor for a missing/renamed/typo group name. "
                    .. "It must match EXACTLY and be set to Late Activation."
            end
            env.error(string.format(
                "CONFIG ERROR: late-activated group '%s' referenced by %s was not found in the mission. %s",
                tostring(name), paths, advice), true)
        end

        MissionLogger:error(string.format(
            "Group template validation FAILED: %d referenced group(s) missing from the mission.", #missing_order))
        return false
    end

    ---@param zone RoadbaseZone
    ---@param country_name_id number
    function UnitHandler.initRoadbaseExtras(zone, country_name_id)
        local base_x = zone.zone.point.x
        local base_y = zone.zone.point.z

        -- Spawn portable TACANs for Roadbases, as IRL NATO/Swedish roadbases (BAS 60/BAS 90 and Harrier forward operating strips)
        -- did deploy portable ground TACAN transponders (like the AN/TRN-26 / AN/TRN-41)

        if not zone.tacan_channel then
            local tacan_ch = Config.roadbase.tacan.base_channel + ((zone.zone.id - 1) % Config.roadbase.tacan.channel_count)
            local tacan_callsign = string.upper((zone.name:gsub("^[Rr][Oo][Aa][Dd][Bb][Aa][Ss][Ee][%-%s]*", "")):sub(
            1, 3))
            if #tacan_callsign < 3 then tacan_callsign = Config.roadbase.tacan.fallback_callsign end

            local tcn_group = mist.dynAdd({
                country = country_name_id,
                category = Group.Category.GROUND,
                name = "TACAN_" .. zone.name .. "_" .. mist.getNextGroupId(),
                units = {
                    {
                        type = "TACAN_beacon",
                        name = "TACAN_" .. zone.name .. "_u1_" .. mist.getNextUnitId(),
                        x = base_x + Config.roadbase.tacan.offset_x,
                        y = base_y + Config.roadbase.tacan.offset_y,
                        heading = 0,
                        skill = "Excellent",
                    }
                }
            })

            if tcn_group and tcn_group.name then
                zone.tacan_channel = tacan_ch
                zone.tacan_callsign = tacan_callsign
                table.insert(zone.linked_groups, tcn_group.name)

                timer.scheduleFunction(function()
                    local grp = Group.getByName(tcn_group.name)
                    if grp and grp:isExist() then
                        grp:getController():setCommand({
                            id = "ActivateBeacon",
                            params = {
                                type = 4,   -- TACAN
                                system = 5, -- Portable ground TACAN
                                unitId = grp:getUnit(1):getID(),
                                name = "TACAN_" .. zone.name,
                                callsign = tacan_callsign,
                                channel = tacan_ch,
                                modeChannel = "X",
                                AA = false,
                                bearing = true,
                            }
                        })
                    end
                end, {}, timer.getTime() + 2)
            end
        end

        -- Spawn 4 roadblock security vehicles at the runway corners (blocks highway & marks thresholds with headlights)
        -- that is 100% authentic to how Sweden's BAS 60/90 and Soviet highway strips operated in real life.
        -- Military police / airfield security vehicles actually parked across the highway shoulders at both ends of
        -- the active runway strip to block civilian traffic AND mark the threshold boundaries with their headlights.
        if zone.runway_quad and #zone.runway_quad == 4 then
            local quad = zone.runway_quad
            local q1, q2, q3, q4 = quad[1], quad[2], quad[3], quad[4]
            local rwy_rad = math.rad(zone.runway_heading or 0)

            -- Same basis vectors as ZoneHandler:new (fx/fz = forward along runway, rx/rz = right across runway)
            local fx, fz = math.cos(rwy_rad), math.sin(rwy_rad)
            local rx, rz = -fz, fx

            -- Aim inward toward a point aim_distance down the runway centerline from each threshold
            local start_aim_x = (q1.x + q2.x) * 0.5 + fx * Config.roadbase.roadblocks.aim_distance
            local start_aim_z = (q1.z + q2.z) * 0.5 + fz * Config.roadbase.roadblocks.aim_distance
            local end_aim_x   = (q3.x + q4.x) * 0.5 - fx * Config.roadbase.roadblocks.aim_distance
            local end_aim_z   = (q3.z + q4.z) * 0.5 - fz * Config.roadbase.roadblocks.aim_distance

            -- Push edge_inset inward from the quad edges (default 6 m on a 30 m strip = right on the pavement edge)
            local function makeCorner(qx, qz, out_x, out_z, aim_x, aim_z)
                local px = qx - out_x * Config.roadbase.roadblocks.edge_inset
                local pz = qz - out_z * Config.roadbase.roadblocks.edge_inset
                ---@diagnostic disable-next-line: deprecated
                local hdg = math.atan2(aim_z - pz, aim_x - px) % (2 * math.pi)
                return { x = px, z = pz, hdg = hdg }
            end

            local corners = {
                makeCorner(q1.x, q1.z, -rx, -rz, start_aim_x, start_aim_z), -- Start-left
                makeCorner(q2.x, q2.z,  rx,  rz, start_aim_x, start_aim_z), -- Start-right
                makeCorner(q3.x, q3.z,  rx,  rz, end_aim_x,   end_aim_z),   -- End-right
                makeCorner(q4.x, q4.z, -rx, -rz, end_aim_x,   end_aim_z),   -- End-left
            }

            for idx, c in ipairs(corners) do
                local grp_name = "ROADBLOCK_" .. zone.name .. "_" .. idx .. "_" .. mist.getNextGroupId()
                local rb_grp = mist.dynAdd({
                    country = country_name_id,
                    category = Group.Category.GROUND,
                    name = grp_name,
                    route = {
                        points = {
                            { x = c.x, y = c.z, speed = 0.5, action = "Off Road", type = "Turning Point" },
                            { x = c.x + math.cos(c.hdg) * 0.4, y = c.z + math.sin(c.hdg) * 0.4, speed = 0.5, action = "Off Road", type = "Turning Point" },
                        }
                    },
                    units = {
                        {
                            type = Config.roadbase.roadblocks.vehicle_type,
                            name = grp_name .. "_u1_" .. mist.getNextUnitId(),
                            x = c.x,
                            y = c.z,
                            heading = c.hdg,
                            skill = "Excellent",
                        }
                    },
                })

                if rb_grp and rb_grp.name then
                    table.insert(zone.linked_groups, rb_grp.name)
                    timer.scheduleFunction(function()
                        local grp = Group.getByName(rb_grp.name)
                        if grp and grp:isExist() then
                            grp:getController():setOption(AI.Option.Ground.id.ALARM_STATE,
                                AI.Option.Ground.val.ALARM_STATE.GREEN)
                        end
                    end, {}, timer.getTime() + 1)
                end
            end
        end

        -- Spawn a windsock on the shoulder at the trigger zone center
        local windsock_name = "Windsock_" .. zone.name .. "_" .. mist.getNextUnitId()
        mist.dynAddStatic({
            name = windsock_name,
            type = Config.roadbase.windsock.type,
            country = country_name_id,
            shape_name = Config.roadbase.windsock.shape_name,
            category = Config.roadbase.windsock.category,
            x = base_x,
            y = base_y,
            heading = 0,
            dead = false,
        })
        table.insert(zone.linked_statics, windsock_name)
    end

    -- This function is indended to be used with Roadbases. It retrieves the roadbase's name and assigns it to its linked_farp property.
    ---@param zone ZoneHandler
    ---@return string|nil farp_name
    function UnitHandler.resolveRoadbaseFARPName(zone)
        if not zone or not zone.name then return nil end
        if zone.linked_farp and Airbase.getByName(zone.linked_farp) then
            return zone.linked_farp
        end

        local base_label = zone.name:gsub("%-", " ")
        local title_label = base_label:lower():gsub("(%a)([%w_']*)", function(a, b)
            return a:upper() .. b
        end)

        local candidates = {
            title_label .. "-1",
            title_label,
            base_label:upper() .. "-1",
            base_label:upper(),
            base_label .. "-1",
            base_label,
        }

        for _, cand in ipairs(candidates) do
            if Airbase.getByName(cand) then
                zone.linked_farp = cand
                return cand
            end
        end

        -- Fallback: case-insensitive scan over all world airbases
        local target_lower = base_label:lower()
        for _, ab in ipairs(world.getAirbases() or {}) do
            local ab_name = ab and ab.getName and ab:getName()
            if ab_name then
                local ab_lower = ab_name:lower()
                if ab_lower == target_lower or ab_lower == (target_lower .. "-1") then
                    zone.linked_farp = ab_name
                    return ab_name
                end
            end
        end

        return nil
    end

    ---@param zone ZoneHandler
    ---@param restock boolean
    function UnitHandler.initFARP(zone,restock)
        if zone.zone_type ~= ZoneTypes.FARP and zone.zone_type ~= ZoneTypes.ROADBASE then return end
        if zone.side == coalition.side.NEUTRAL then return end

        local country_name_id
        if zone.side == coalition.side.BLUE then
            country_name_id = country.id.CJTF_BLUE
            if zone.zone_type == ZoneTypes.ROADBASE then
                stats.blue_roadbases = stats.blue_roadbases +1
            else
                stats.blue_farp_zones = stats.blue_farp_zones +1
            end
        else
            country_name_id = country.id.CJTF_RED
            if zone.zone_type == ZoneTypes.ROADBASE then
                stats.red_roadbases = stats.red_roadbases +1
            else
                stats.red_farp_zones = stats.red_farp_zones +1
            end
        end

        -- Base coordinates for the zone center (where the FARP pad goes)
        local base_x = zone.zone.point.x
        local base_y = zone.zone.point.z -- DCS world Z coordinate is Lua's Y

        -- Unique callsign/frequency per FARP zone so pads don't collide on ATC.
        local heliport_callsign_id = ((zone.zone.id - 1) % 10) + 1
        local heliport_frequency = string.format("%.1f", 127.5 + (heliport_callsign_id - 1))

        -- Statics to spawn, laid out on the pad itself
        local farp_statics_to_spawn = Config.farp_assets.statics

        local offset_mult = 1
        if zone.zone_type == ZoneTypes.ROADBASE then
            offset_mult = Config.roadbase.statics_offset_multiplier
            UnitHandler.resolveRoadbaseFARPName(zone)
            local airbase = zone.linked_farp and Airbase.getByName(zone.linked_farp)
            if airbase then
                airbase:autoCapture(false)
                airbase:setCoalition(zone.side)
            end
        end

        -- Spawn the Statics
        for _, static_data in ipairs(farp_statics_to_spawn) do
            local static_point = {
                x = base_x + static_data.offset_x * offset_mult,
                y = base_y + static_data.offset_y * offset_mult
            }

            -- Skip re-spawning the pad if this zone already has one linked (e.g. on restock).
            if not ((zone.linked_farp or zone.zone_type == ZoneTypes.ROADBASE) and static_data.type == "FARP") then

                if static_data.type ~= "FARP" then
                    local new_static = mist.dynAddStatic({
                            type = static_data.type,
                            shape_name = static_data.shape_name,
                            country = country_name_id,
                            category = static_data.category,
                            x = static_point.x,
                            y = static_point.y,
                            heading = 0
                    })
                    if new_static and new_static.name then
                        table.insert(zone.linked_statics, new_static.name)
                    end
                else
                    local new_static = coalition.addStaticObject(country_name_id, {
                        ["category"] = static_data.category,
                        ["shape_name"] = static_data.shape_name,
                        ["type"] = static_data.type,
                        ["unitId"] = mist.getNextUnitId(),
                        ["x"] = static_point.x,
                        ["y"] = static_point.y,
                        ["name"] = "FARP " .. zone.name,
                        ["heading"] = 0,
                        ["dead"] = false,
                        ["dynamicSpawn"] = true,
                        ["allowHotStart"] = true,
                        ["heliport_frequency"] = heliport_frequency,
                        ["heliport_modulation"] = 0,
                        ["heliport_callsign_id"] = heliport_callsign_id
                    })

                    if new_static and new_static.getName then
                        zone.linked_farp = new_static:getName()
                    end
                end
            end
        end

        -- Add to warehouse
        if zone.linked_farp then
            if restock then
                WarehouseManager:clearWarehouse(zone.linked_farp)
                if zone.zone_type == ZoneTypes.ROADBASE then
                    WarehouseManager:attributeAirbaseStock(zone.linked_farp, zone.side, {StockTypes.ROADBASE})
                else
                    WarehouseManager:attributeAirbaseStock(zone.linked_farp, zone.side, {StockTypes.FARP})
                end
            end
            WarehouseManager:addLiquids(zone.linked_farp)
        end

        if zone.zone_type == ZoneTypes.ROADBASE then
            ---@cast zone RoadbaseZone
            UnitHandler.initRoadbaseExtras(zone, country_name_id)
        end

        local group_spawn_point = {
            x = base_x + Config.farp_assets.vehicles.offset_x,
            y = base_y + Config.farp_assets.vehicles.offset_y
        }

        -- Vehicle group
        local group_template_name_side
        if zone.side == coalition.side.RED then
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
                table.insert(zone.linked_groups, vehicles_gr.name)
            end
        end
    end

    function UnitHandler.carrierCheck()

        local function destroyShip(unit_name, label)
            if not unit_name then return end

            local ship_unit = Unit.getByName(unit_name)
            if not ship_unit or not ship_unit:isExist() then return end

            local ship_group = ship_unit:getGroup()
            if ship_group and ship_group:isExist() then
                MissionLogger:info("Destroying " .. label .. " as per scenario settings...")
                ship_group:destroy()
            end
        end

        local carrier_data = Config.carrier_setup
        if carrier_data and not carrier_data.enabled then
            destroyShip(carrier_data.carrier_unit_name, "carrier")
        end

        local lha_data = Config.lha_setup
        if lha_data and not lha_data.enabled then
            destroyShip(lha_data.lha_unit_name, "LHA")
        end
    end

    ---@param group_name string|nil cargo group to despawn after the drop; nil for an instant (aircraft-less) resupply
    ---@param airbase_name string
    ---@param side coalition.side
    ---@param stock_types StockTypes[]|nil if none are provided, a random stock type will be chosen
    function UnitHandler.simulateResupply(group_name,airbase_name, side, stock_types)
        local possible_stocks_rnd =
            {
                {
                    out_text = "AA Aircraft, AA Long Range and AA Short Range missiles",
                    stocks = {
                        StockTypes.AA_AIRCRAFT,
                        StockTypes.AIR_AIR_LONG_RANGE,
                        StockTypes.AIR_AIR_SHORT_RANGE,
                    },
                },
                {
                    out_text = "AG and Cargo Aircraft",
                    stocks = {
                        StockTypes.CARGO_AIRCRAFT,
                        StockTypes.AG_AIRCRAFT,
                        StockTypes.VSTOL_AIRCRAFT,
                        StockTypes.STOL_AIRCRAFT
                    },
                },
                {
                    out_text = "AG Missiles and Rockets",
                    stocks = {
                        StockTypes.AIR_GROUND_GUIDED_MISSILES,
                        StockTypes.AIR_GROUND_ROCKETS,
                    },
                },
                {
                    out_text = "AG Unguided and Guided Bombs",
                    stocks = {
                        StockTypes.AIR_GROUND_BOMBS,
                        StockTypes.AIR_GROUND_GUIDED_BOMBS,
                    },
                },
                {
                    out_text = "ECM, TGPs and Misc Equipment",
                    stocks = {
                        StockTypes.ECM,
                        StockTypes.TGP,
                        StockTypes.MISC,
                    },
                },
            }

        -- No helicopters before the Early Cold War (e.g. WW2)
        if EraSystem.isHelicopterEraCapable() then
            table.insert(possible_stocks_rnd, {
                out_text = "Logistics and Attack Helicopter Equipment",
                stocks = {
                    StockTypes.FARP_MISSILES,
                    StockTypes.FARP_AG_ROCKETS,
                    StockTypes.FARP_GUNS,
                    StockTypes.FARP_MISC,
                    StockTypes.FARP_GUIDED_BOMBS,
                    StockTypes.FARP_BOMBS,
                },
            })
        end

        if not stock_types then
            stock_types = stock_types or {}
        end

        local stock_type_choice = possible_stocks_rnd[math.random(1,#possible_stocks_rnd)]

        local out_text = ""
        local chosen_stocks = {}
        if #stock_types == 0 and Config.random_resupply_types then
            chosen_stocks = stock_type_choice.stocks
            out_text = stock_type_choice.out_text
        elseif #stock_types == 0 and not Config.random_resupply_types then
            chosen_stocks = {StockTypes.INITIAL}
            out_text = "Initial Stock Package"
        else
            chosen_stocks = mist.utils.deepCopy(stock_types)
            local stock_descs = {
                [StockTypes.AA_AIRCRAFT] = "AA Aircraft",
                [StockTypes.AIR_AIR_LONG_RANGE] = "A/A Long Range Missiles",
                [StockTypes.AIR_AIR_SHORT_RANGE] = "A/A Short Range Missiles",
                [StockTypes.CARGO_AIRCRAFT] = "Cargo Aircraft",
                [StockTypes.LOGISTICS_HELICOPTER] = "Logistics Helicopters",
                [StockTypes.ATTACK_HELICOPTER] = "Attack Helicopters",
                [StockTypes.FUEL_TANKS] = "Fuel Tanks",
                [StockTypes.AG_AIRCRAFT] = "AG Aircraft",
                [StockTypes.AIR_GROUND_GUIDED_MISSILES] = "A/G Missiles",
                [StockTypes.AIR_GROUND_ROCKETS] = "A/G Rockets",
                [StockTypes.AIR_GROUND_BOMBS] = "A/G Unguided Bombs",
                [StockTypes.AIR_GROUND_GUIDED_BOMBS] = "A/G Guided Bombs",
                [StockTypes.ECM] = "ECM Equipment",
                [StockTypes.TGP] = "TGP",
                [StockTypes.MISC] = "Misc Equipment",
                [StockTypes.FARP_MISSILES] = "Helicopter Missiles",
                [StockTypes.FARP_AG_ROCKETS] = "Helicopter Rockets",
                [StockTypes.FARP_GUNS] = "Helicopter Guns",
                [StockTypes.FARP_MISC] = "Helicopter Equipment",
                [StockTypes.FARP_GUIDED_BOMBS] = "Helicopter Guided Bombs",
                [StockTypes.FARP_BOMBS] = "Helicopter Bombs",
                [StockTypes.INITIAL] = "Initial Stock Package",
                [StockTypes.VSTOL_AIRCRAFT] = "VSTOL Aircraft",
                [StockTypes.STOL_AIRCRAFT] = "STOL Aircraft",
            }
            for _, stock in ipairs(chosen_stocks) do
                if out_text ~= "" then out_text = out_text .. ", " end
                out_text = out_text .. (stock_descs[stock] or "Misc equipment or aircraft")
            end
        end
        if #chosen_stocks ~= 0 then
            local prefix = (side == coalition.side.RED) and "RED" or "BLUE"
            trigger.action.outTextForCoalition(side, "RESUPPLY Airdrop packaged secured at " .. airbase_name.."\nAssets received: " ..out_text, 10)
            trigger.action.outSoundForCoalition(side, "supply_package_received.ogg")

            MissionLogger:info(prefix .. " Resupply airdrop delivered at " .. airbase_name)


            if side == coalition.side.RED then
                WarehouseManager:attributeAirbaseStock(airbase_name, coalition.side.RED, chosen_stocks or {StockTypes.INITIAL})
            else
                local stocks = chosen_stocks or {StockTypes.INITIAL}
                WarehouseManager:attributeAirbaseStock(airbase_name, coalition.side.BLUE, stocks)
            end
        end
        -- group_name is nil for an instant (aircraft-less) resupply: nothing to
        -- de-register or despawn in that case.
        if group_name then
            EnrouteManager:remove(group_name)

            timer.scheduleFunction(function()
                local g = Group.getByName(group_name)
                if g and g:isExist() then
                    MissionLogger:info("Despawning resupply aircraft enroute.")
                    g:destroy()
                end
            end, {}, timer.getTime() + 60)
        end
    end

end

---@param zone ZoneHandler
---@param attributes string[]
---@return boolean
function UnitHandler.checkIfZoneHasUnitWithAttributes(zone, attributes)
    local groups_in_zone = zone.linked_groups
    if not groups_in_zone or #groups_in_zone == 0 then return false end
    for _, group_name in ipairs(groups_in_zone) do
        local group = Group.getByName(group_name)
        if group and group:isExist() then
            local units = group:getUnits()
            for _, unit in ipairs(units) do
                if unit and unit:isActive() and unit:isExist() then
                    for _, attr in ipairs(attributes) do
                        if unit:hasAttribute(attr) then
                            return true
                        end
                    end
                end
            end
        end
    end
    return false
end

---@param zone ZoneHandler
---@return Object[]
function UnitHandler.findObjectsInZone(zone)
    local objects = {}
    local volume = zone:calcVolume()
    if not volume then return objects end
    world.searchObjects({Object.Category.CARGO, Object.Category.UNIT, Object.Category.STATIC}, volume, function(obj)
        if obj and obj:isExist() and obj.getVelocity and obj.getTypeName then
            table.insert(objects,obj)
        end
        return true
    end)
    return objects
end
