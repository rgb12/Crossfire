UnitHandler = {}
do
    -- Dynamic GCI KRU station spawning feature.
    -- We want to spawn GCI stations in Config.gci.step_meters (110 km) between each other, on the main axis of conflict (the line between the main bases of the opposing forces).
    -- This facilitates a steady progress for the MiG-29 pilots.
    -- GCI has a range of 200 km, so a 110 km is a good overlap stepping for it.
    -- Each GCI KRU unit has to be assigned a waypoint with Activate GCI task with a valid channel in this task.
    -- As units can be dynamically spawned and killed, we have to track active GCI channels so there would be no collisions. Channel 1 shall be reserved for the unit at the main airbase.
    -- The feature support both dynamic and manual spawning. When a zone is captured, if the distance is about Config.gci.step_meters from the nearest GCI KRU station, one is spawned in it.
    -- Manual spawning via F10 - Request Tasking - Spawn Lazur GCI allows players to spawn the unit manually with options they require (or can afford).
    -- Comms and Frequencies menu lists the Lazur info in spectacular fashion.
    -- Minor note: there can be no more than 20 GCI stations, because the KRU channel selector in MiG-29 doesn't go beyond 20.

    local GCI_COMPATIBLE_RADARS = Config.gci.compatible_radars
    local MIN_GCI_RADARS = Config.gci.min_required_radars

    ---@param side coalition.side
    ---@param kru_x number
    ---@param kru_z number
    ---@return boolean active, number radar_count
    function UnitHandler.checkGCIRadarCoverage(side, kru_x, kru_z)
        local radius_sq = (Config.gci.radius or 200000) ^ 2
        local count = 0

        for _, grp in ipairs(coalition.getGroups(side, Group.Category.GROUND) or {}) do
            if grp and grp:isExist() then
                for _, u in ipairs(grp:getUnits() or {}) do
                    if u and u:isExist() and u:getLife() > 0 then
                        local t_name = u:getTypeName()
                        if GCI_COMPATIBLE_RADARS[t_name] then
                            local pos = u:getPoint()
                            local dx = pos.x - kru_x
                            local dz = pos.z - kru_z
                            if (dx * dx + dz * dz) <= radius_sq then
                                count = count + 1
                            end
                        end
                    end
                end
            end
        end

        return count >= MIN_GCI_RADARS, count
    end

    local MAX_GCI_CHANNELS = Config.gci.max_channels

    local function newGCITracker()
        local t = {
            alive_count = 0,
            channel     = {},
            zone_name   = {},
            group_name  = {},
            x           = {},
            y           = {},
            alive       = {},
        }
        for ch = 1, MAX_GCI_CHANNELS do
            t.channel[ch]    = ch
            t.zone_name[ch]  = nil
            t.group_name[ch] = nil
            t.x[ch]          = 0
            t.y[ch]          = 0
            t.alive[ch]      = false
        end
        return t
    end

    UnitHandler.gci_trackers = {
        [coalition.side.BLUE] = newGCITracker(),
        [coalition.side.RED]  = newGCITracker(),
    }

    UnitHandler.package_groups = {}

    ---@param side coalition.side
    ---@return number count of automatic GCI steps along the main axis
    function UnitHandler.getAutoGCIStepCount(side)
        local own_main   = (side == coalition.side.BLUE) and blue_airbase or red_airbase
        local enemy_main = (side == coalition.side.BLUE) and red_airbase or blue_airbase
        if not own_main or not enemy_main or not own_main.zone or not enemy_main.zone then
            return 1
        end
        local dist = mist.utils.get2DDist(own_main.zone.point, enemy_main.zone.point)
        return math.min(MAX_GCI_CHANNELS, math.max(1, math.floor(dist / Config.gci.step_meters)))
    end

    ---@param side coalition.side
    ---@param channel number
    function UnitHandler.releaseGCIChannel(side, channel)
        local t = UnitHandler.gci_trackers[side]
        if not t or not channel or not t.alive[channel] then return end
        t.alive[channel]      = false
        t.zone_name[channel]  = nil
        t.group_name[channel] = nil
        t.x[channel]          = 0
        t.y[channel]          = 0
        t.alive_count         = math.max(0, t.alive_count - 1)
    end

    ---@param group_name string
    function UnitHandler.releaseGCIChannelByGroup(group_name)
        if not group_name then return end
        for _, side in ipairs({ coalition.side.BLUE, coalition.side.RED }) do
            local t = UnitHandler.gci_trackers[side]
            if t and t.alive_count > 0 then
                for ch = 1, MAX_GCI_CHANNELS do
                    if t.alive[ch] and t.group_name[ch] == group_name then
                        UnitHandler.releaseGCIChannel(side, ch)
                        return
                    end
                end
            end
        end
    end

    ---@param zone ZoneHandler
    ---@return number|nil channel (1 reserved for main base; 2..20 for any other zone)
    function UnitHandler.allocateGCIChannel(zone)
        local side = zone.side
        local t = UnitHandler.gci_trackers[side]
        if not t or t.alive_count >= MAX_GCI_CHANNELS then return nil end

        local own_main = (side == coalition.side.BLUE) and blue_airbase or red_airbase
        if own_main and zone == own_main then
            return (not t.alive[1]) and 1 or nil
        end

        for ch = 2, MAX_GCI_CHANNELS do
            if not t.alive[ch] then
                return ch
            end
        end
        return nil
    end

    ---@param zone ZoneHandler
    ---@return boolean alive
    function UnitHandler.isZoneGCIAlive(zone)
        if not zone or not zone.gci_channel then return false end
        local t = UnitHandler.gci_trackers[zone.side]
        if not t or not t.alive[zone.gci_channel] or t.zone_name[zone.gci_channel] ~= zone.name then
            zone.gci_channel = nil
            zone.linked_gci_group = nil
            return false
        end
        local grp = Group.getByName(t.group_name[zone.gci_channel])
        if grp and grp:isExist() and grp:getSize() > 0 then
            -- Verify unit 1 (the KRU control vehicle itself) is still alive
            local kru = grp:getUnit(1)
            if kru and kru:isExist() and kru:getLife() > 0 then
                return true
            end
        end
        UnitHandler.releaseGCIChannel(zone.side, zone.gci_channel)
        zone.gci_channel = nil
        zone.linked_gci_group = nil
        return false
    end

    -- Helper to prevent auto spawning GCI stations closer than Config.gci.step_meters
    -- Alays returns a valid distance. If no GCI stations alive, returns math.huge.
    ---@param side coalition.side
    ---@param x number
    ---@param z number
    ---@return number nearest_dist_meters math.huge if no GCI stations are present
    function UnitHandler.getDistanceToNearestGCI(side, x, z)
        local t = UnitHandler.gci_trackers[side]
        if not t or t.alive_count == 0 then return math.huge end

        local min_dist_sq = math.huge
        for ch = 1, Config.gci.max_channels do
            if t.alive[ch] then
                local is_functional = UnitHandler.checkGCIRadarCoverage(side, t.x[ch], t.y[ch])
                if is_functional then
                    local dx = t.x[ch] - x
                    local dz = t.y[ch] - z
                    local d_sq = dx * dx + dz * dz
                    if d_sq < min_dist_sq then
                        min_dist_sq = d_sq
                    end
                end
            end
        end

        return math.sqrt(min_dist_sq)
    end

    -- Defines if the captured zone should spawn a GCI
    ---@param zone ZoneHandler
    ---@return boolean
    function UnitHandler.isDesignatedGCIZone(zone)
        ---@type coalition.side
        local side = zone.side
        local own_main   = (side == coalition.side.BLUE) and blue_airbase or red_airbase
        local enemy_main = (side == coalition.side.BLUE) and red_airbase or blue_airbase
        if not own_main or not own_main.zone then return false end
        if zone == own_main then return true end
        if not enemy_main or not enemy_main.zone then return false end

        local ax, az = own_main.zone.point.x, own_main.zone.point.z
        local bx, bz = enemy_main.zone.point.x, enemy_main.zone.point.z
        local dx, dz = bx - ax, bz - az
        local total_dist = math.sqrt(dx * dx + dz * dz)
        if total_dist == 0 then return false end

        -- Calculate displacement vectors from home base to this zone:
        local zx, zz = zone.zone.point.x - ax, zone.zone.point.z - az
        -- Unit vector componetns towards the enemy home base:
        local ux, uz = dx / total_dist, dz / total_dist

        -- 1. Must lie between own_main and enemy_main along the conflict axis
        local along_axis = zx * ux + zz * uz
        if along_axis < 0 or along_axis > total_dist then
            return false
        end

        -- 2. Must not exceed max perpendicular offset from the axis centerline
        local cross_track = math.abs(zx * (-uz) + zz * ux)
        if cross_track > Config.gci.axis_centerline_max_cross_offset then
            return false
        end

        -- 3. Must not be closer than min_spacing to any alive & functional GCI
        local nearest_gci_dist = UnitHandler.getDistanceToNearestGCI(side, zone.zone.point.x, zone.zone.point.z)
        if nearest_gci_dist < Config.gci.step_meters then
            return false
        end

        -- 4. Candidate zone must already have >= MIN_GCI_RADARS compatible radars within 200 km
        local has_radars = UnitHandler.checkGCIRadarCoverage(side, zone.zone.point.x, zone.zone.point.z)
        if not has_radars then
            return false
        end

        return true
    end

    --- Finds `count` terrain-valid, non-runway, mutually separated points inside `zone`
    --- dispersed radially around `anchor_pt` (`{ x = ..., y = ... }` vec2).
    ---@param zone ZoneHandler
    ---@param anchor_pt vec2
    ---@param count number
    ---@return vec2[] points
    function UnitHandler.findDispersedPointsInZone(zone, anchor_pt, count)
        local results = {}
        if not count or count <= 0 then return results end

        local placed = { { x = anchor_pt.x, y = anchor_pt.y } }
        local zone_r = (zone.zone and zone.zone.radius) or 1000
        local max_r  = math.max(120, math.min(900, zone_r - 40))
        local min_r  = math.min(350, math.floor(max_r * 0.45))
        local min_sep = math.min(250, math.floor(max_r * 0.4))
        local min_sep_sq = min_sep * min_sep

        for i = 1, count do
            local base_angle = ((i - 1) / math.max(1, count)) * 2 * math.pi + 0.35
            local ux, uy = nil, nil

            for _ = 1, 50 do
                local angle = base_angle + (math.random() - 0.5) * 0.9
                local dist  = math.random(min_r, max_r)
                local cx    = anchor_pt.x + math.cos(angle) * dist
                local cy    = anchor_pt.y + math.sin(angle) * dist
                local cand  = { x = cx, y = cy }

                if zone:isPointInsideZone({ x = cx, y = 0, z = cy })
                and mist.isTerrainValid(cand, { "LAND" })
                and land.getSurfaceType(cand) ~= land.SurfaceType.RUNWAY then
                    local far_enough = true
                    for _, p in ipairs(placed) do
                        local dx, dy = cx - p.x, cy - p.y
                        if (dx * dx + dy * dy) < min_sep_sq then
                            far_enough = false
                            break
                        end
                    end

                    if far_enough then
                        local blocked = false
                        local vol = { id = world.VolumeType.SPHERE, params = { point = { x = cx, y = land.getHeight(cand), z = cy }, radius = 40 } }
                        world.searchObjects({ Object.Category.UNIT, Object.Category.STATIC }, vol, function()
                            blocked = true
                            return false
                        end)
                        if not blocked then
                            ux, uy = cx, cy
                            break
                        end
                    end
                end
            end

            if not ux then
                local fb = UnitHandler.findClearPoint(zone, 20, 60, 40)
                ux, uy = fb.x, fb.y
            end

            local pt = { x = ux, y = uy }
            table.insert(placed, pt)
            table.insert(results, pt)
        end

        return results
    end

    --- Spawns a ground group of `unit_types` dispersed inside `zone` around `anchor` (optional).
    --- Returns the spawned group name and anchor point on success, or nil on failure.
    ---@param zone ZoneHandler
    ---@param unit_types string[]
    ---@param tag string|nil group name prefix tag (e.g. "GCI" or "RDR")
    ---@param anchor vec2|nil optional pre-selected anchor point for Unit 1
    ---@return string|nil grp_name, vec2|nil origin
    function UnitHandler.spawnDispersedPackageAtZone(zone, unit_types, tag, anchor)
        if not zone or zone.side == coalition.side.NEUTRAL then return nil, nil end
        if not unit_types or #unit_types == 0 then return nil, nil end

        local spawn_country = (zone.side == coalition.side.BLUE) and country.id.CJTF_BLUE or country.id.CJTF_RED
        local origin = anchor or UnitHandler.findClearPoint(zone)
        local side_tag = (zone.side == coalition.side.RED) and "RED" or "BLUE"
        local grp_name = string.format("%s %s %s_%d_%d", side_tag, tag or "PKG", zone.name, math.floor(timer.getTime()), math.random(1000, 9999))

        local enemy_main = (zone.side == coalition.side.RED) and blue_airbase or red_airbase
        local facing = (enemy_main and enemy_main.zone)
            ---@diagnostic disable-next-line: deprecated
            and (math.atan2(enemy_main.zone.point.z - origin.y, enemy_main.zone.point.x - origin.x) % (2 * math.pi))
            or (math.random() * 2 * math.pi)

        -- Unit 1 sits at `origin`; remaining units disperse radially around `origin`
        local dispersed_pts = UnitHandler.findDispersedPointsInZone(zone, origin, #unit_types - 1)
        local units = {}
        for i, u_type in ipairs(unit_types) do
            local pt = (i == 1) and origin or dispersed_pts[i - 1]
            table.insert(units, {
                type = u_type,
                name = grp_name .. "_u" .. i,
                unitId = mist.getNextUnitId(),
                x = pt.x,
                y = pt.y,
                heading = facing,
                skill = Config.ground_units_skill or "High",
                playerCanDrive = true,
            })
        end

        local gt = {
            name = grp_name,
            groupId = mist.getNextGroupId(),
            task = "Ground Nothing",
            hidden = false,
            units = units,
        }

        local grp = coalition.addGroup(spawn_country, Group.Category.GROUND, gt)
        if grp and grp:getUnit(1) then
            table.insert(zone.linked_groups, grp_name)
            UnitHandler.package_groups[grp_name] = zone.side
            return grp_name, origin
        end
        return nil, nil
    end

    ---@param zone ZoneHandler
    ---@param extra_unit_types string[]|nil additional escort/radar units to spawn around the KRU
    ---@param forced_channel number|nil optional channel override for persistence restore
    ---@param package_key string|nil optional Config.gci.packages key for persistence restore
    ---@return boolean spawned
    function UnitHandler.spawnGCIAtZone(zone, extra_unit_types, forced_channel, package_key)
        if not zone or zone.side == coalition.side.NEUTRAL then return false end
        if UnitHandler.isZoneGCIAlive(zone) then return false end

        local t = UnitHandler.gci_trackers[zone.side]
        if not t or t.alive_count >= MAX_GCI_CHANNELS then return false end

        local ch = forced_channel
        if ch then
            if t.alive[ch] then ch = UnitHandler.allocateGCIChannel(zone) end
        else
            ch = UnitHandler.allocateGCIChannel(zone)
        end
        if not ch then return false end

        -- Unit 1 is ALWAYS the KRU control unit so ActivateGCI binds cleanly
        local all_units = { Config.gci.unit_type }
        for _, u_type in ipairs(extra_unit_types or {}) do
            table.insert(all_units, u_type)
        end

        local grp_name, origin = UnitHandler.spawnDispersedPackageAtZone(zone, all_units, "GCI")
        if not grp_name or not origin then return false end

        zone.gci_package_key  = package_key or "control_only"
        zone.linked_gci_group = grp_name
        zone.gci_channel      = ch

        t.alive[ch]      = true
        t.zone_name[ch]  = zone.name
        t.group_name[ch] = grp_name
        t.x[ch]          = origin.x
        t.y[ch]          = origin.y
        t.alive_count    = t.alive_count + 1

        timer.scheduleFunction(function()
            local g = Group.getByName(grp_name)
            if g and g:isExist() then
                g:getController():setCommand({
                    id = "ActivateGCI",
                    params = {
                        radius  = Config.gci.radius,
                        channel = ch,
                    }
                })
            end
        end, {}, timer.getTime() + 2)

        return true
    end

    ---@param zone ZoneHandler
    ---@param max_tries number|nil
    ---@param clear_radius number|nil
    ---@param runway_clear_radius number|nil -- for taxiways also
    ---@return vec2
    function UnitHandler.findClearPoint(zone, max_tries, clear_radius, runway_clear_radius)
        max_tries = max_tries or 6
        clear_radius = clear_radius or 50
        local last
        for i = 1, max_tries do
            local candidate = mist.getRandomPointInZone(zone.name,Config.unit_spawn_inner_radius)

            if candidate and mist.isTerrainValid(candidate,{"LAND"}) then
                last = candidate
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
                    local found = false

                    if clear_radius then
                        local vol = { id = world.VolumeType.SPHERE, params = { point = candidate, radius = clear_radius } }
                        world.searchObjects({Object.Category.UNIT,Object.Category.STATIC}, vol, function() found = true return false end)
                    end

                    if not found then return candidate end
                end
            end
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
        local kept_groups = {}
        for _, group_name in pairs(zone.linked_groups) do
            local group = Group.getByName(group_name)
            if group and group:isExist() then
                if UnitHandler.package_groups[group_name] == zone.side then
                    table.insert(kept_groups, group_name)
                else
                    group:destroy()
                end
            end
        end
        zone.linked_groups = kept_groups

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
    ---@param is_restore boolean|nil true when called from PersistenceManager:restoreState()
    function UnitHandler.initZoneUnits(zone, is_restore)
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

        -- Don't restore dead units on mission load:
        if not is_restore and UnitHandler.isDesignatedGCIZone(zone) then
            UnitHandler.spawnGCIAtZone(zone, Config.gci.packages.control_only.units, nil, "control_only")
        end

        bumpZoneStat(zone, spawned_any)
    end

    ---@param zone ZoneHandler
    ---@return boolean
    function UnitHandler.initStatics(zone)
        if zone.side == coalition.side.NEUTRAL
        and not (zone.zone_type == ZoneTypes.COMMS and zone.comms_tower_intact == true) then
            return false
        end
        local country_name = 82 -- UN Peace Keepers

        if zone.zone_type == ZoneTypes.LOGISTICS or zone.zone_type == ZoneTypes.AIRBASE
        or zone.zone_type == ZoneTypes.FARP or zone.zone_type == ZoneTypes.ROADBASE then
            if zone.ammo_depot_intact == false then return false end

            local depot_point = UnitHandler.findClearPoint(zone,30,200,40)

            local supply_static = EraSystem.getSupplyStatic()

            local ammo_depot = mist.dynAddStatic({
                type = supply_static.type,
                country = country_name,
                category = supply_static.category,
                x = depot_point.x,
                y = depot_point.y
            })
            if ammo_depot then
                zone.ammo_depot_intact = true
                zone.linked_ammo_depot = ammo_depot.name
                zone.ammo_depot_last_destroyed = nil
                table.insert(zone.linked_statics, ammo_depot.name)
                return true
            end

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
