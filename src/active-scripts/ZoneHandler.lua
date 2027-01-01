if not __MARK_ID__ then __MARK_ID__ = 600000 end
function nextMarkId()
    __MARK_ID__ = __MARK_ID__ + 1
    return __MARK_ID__
end


---@class RoadbaseZone : ZoneHandler
---@field tacan_channel number|nil
---@field tacan_callsign string|nil
---@field runway_heading number|nil
---@field runway_quad vec3[]
---@field runway_label string
---@field runway_length number
---@field _last_illum_time number

---@class ZoneHandler
---@field name string
---@field side coalition.side|nil
---@field level number|nil
---@field sam_classification SAM_TYPES|nil
---@field zone ZoneObj
---@field zone_type ZoneTypes
---@field linked_groups string[]
---@field linked_statics string[]
---@field airbase_name string|nil
---@field comms_tower_intact boolean|nil
---@field linked_comms_tower string|nil
---@field linked_farp string|nil
---@field local_supplies number|nil
---@field runway_destroyed boolean|nil
---@field runway_destroyed_until number|nil
---@field lha_source boolean|nil
---@field attack_convoy number|nil
---@field production_ration number|nil
---@field production_ration_until number|nil
---@field name_suffix string|nil
---@field gci_package_key string|nil
---@field linked_gci_group string|nil
---@field gci_channel number|nil
ZoneHandler = {}
do
    function ZoneHandler:new(obj)
        obj = obj or {}
        obj.zone = ZoneHandler.findZoneInWorld(obj.name)
        obj.linked_groups = obj.linked_groups or {}
        obj.linked_statics = obj.linked_statics or {}

        if not obj.zone then return end

        if obj.zone_type == ZoneTypes.SAMSITE then
            if not obj.sam_classification then
                MissionLogger:error("ZoneHandler:new Missing/Incorrect fields - SAMSITE zone "..obj.name)
                return end
        end

        if obj.zone_type == ZoneTypes.LOGISTICS then
            obj.ammo_depot_intact = false
            obj.heli_avail = obj.heli_avail or obj.capture_heli_avail or 0
        end

        if obj.zone_type == ZoneTypes.STRONGPOINT then
            obj.attack_convoy = obj.attack_convoy or 0
        end


        setmetatable(obj, self)
        self.__index = self

        -- Draw the zone, fillcolor=color
        -- if not obj.panel_only then
        --     --obj:drawF10(true)
        -- else
        --     -- obj.zone:drawF10(0, false)
        --     local marker_text = string.format("%s - Coalition %s\nCapture Helicopters: %d\nCapture Convoys: %d",
        --         obj.zone.name,
        --         utils.coalitionToString(obj.side),
        --         obj.capture_heli_avail or 0,
        --     trigger.action.markToAll(obj.zone.id, marker_text, obj.zone.point, true)
        -- end

        -- change airbase coalition based on zone

        -- checks for good zones declarations



        if obj.zone_type == ZoneTypes.AIRBASE and obj.airbase_name then
            local airbase = Airbase.getByName(obj.airbase_name)
            if airbase then
                airbase:autoCapture(false)
                airbase:setCoalition(obj.side)
                obj.runway_destroyed = obj.runway_destroyed or false
                obj.runway_destroyed_until = obj.runway_destroyed_until or nil
            else
                MissionLogger:error("ZoneHandler:new - AIRBASE zone " ..
                obj.name .. " could not find airbase " .. obj.airbase_name)
            end
        end

        if obj.zone_type == ZoneTypes.ROADBASE and obj.runway_heading and obj.runway_length then
            local rad = math.rad(obj.runway_heading)
            local half_len = obj.runway_length * 0.5
            local half_wid = (obj.runway_width or Config.roadbase.default_runway_width) * 0.5
            local lat_off = obj.runway_offset or 0
            local along_off = obj.runway_along_offset or 0

            -- Unit vectors: forward (along heading) and right (perpendicular)
            local fx, fz = math.cos(rad), math.sin(rad)
            local rx, rz = -fz, fx

            -- Road centerline midpoint
            local cx = obj.zone.point.x + fx * along_off + rx * lat_off
            local cz = obj.zone.point.z + fz * along_off + rz * lat_off

            local function corner(along, across)
                local px = cx + fx * along + rx * across
                local pz = cz + fz * along + rz * across
                return { x = px, y = land.getHeight({ x = px, y = pz }), z = pz }
            end

            -- 4 corners of the runway rectangle
            obj.runway_quad = {
                corner(-half_len, -half_wid),
                corner(-half_len,  half_wid),
                corner( half_len,  half_wid),
                corner( half_len, -half_wid),
            }

            local rwy1 = math.floor(((obj.runway_heading % 360) + 5) / 10) % 36
            if rwy1 == 0 then rwy1 = 36 end
            local rwy2 = ((rwy1 + 17) % 36) + 1
            if rwy1 > rwy2 then rwy1, rwy2 = rwy2, rwy1 end
            obj.runway_label = string.format("RWY %02d / %02d (%.1f km)", rwy1, rwy2, obj.runway_length / 1000)
        end

        return obj
    end
    --- Finds a zone in the mission triggers by name and returns a ZoneObj
    ---@class ZoneObj
    ---@field name string
    ---@field id number
    ---@field type number
    ---@field radius number|nil
    ---@field point vec3
    ---@field vertices vec3[]
    ---@param zone_name string
    ---@return ZoneObj|nil
    function ZoneHandler.findZoneInWorld(zone_name)
        local obj = {} -- Local declaration of obj
        obj.name = zone_name

        local zone_find = nil
        local zone_id = nil
        for k, v in ipairs(env.mission.triggers.zones) do
            if v.name == zone_name then
                zone_find = v
                zone_id = k
                break
            end
        end

        if not zone_find then
            return nil
        end

        obj.id = zone_id
        obj.type = zone_find.type -- 2 == quad, 0 == circle
        if obj.type == 2 then
            obj.vertices = {}
            for _, v in ipairs(zone_find.verticies) do
                local vertex = {
                    x = v.x,
                    y = 0,
                    z = v.y
                }
                table.insert(obj.vertices, vertex)
            end
        end

        obj.radius = zone_find.radius

        -- Converts the mission's file Vec2 points into Vec3
        -- Vec2: {x,y}  --> Vec3: {x, land height at (x,y), y}
        -- Be careful DCS uses Z as Y axis in 3D space (vec3)
        obj.point = {
            x = zone_find.x,
            y = land.getHeight({x=zone_find.x,y=zone_find.y}),
            z = zone_find.y
        }
        return obj
    end

    ---@param addtional_text string|nil
    function ZoneHandler:drawF10(addtional_text)
        -- 1. Define Color Palettes
        -- [Area Border, Area Fill, Text, Text Background]
        local red_palette = Config.draw_color_palette.red_palette
        local blue_palette = Config.draw_color_palette.blue_palette
        local neutral_palette = Config.draw_color_palette.neutral_palette

        -- Set default colors to neutral
        local border_color = neutral_palette[1]
        local fill_color   = neutral_palette[2]
        local text_color   = neutral_palette[3]
        local text_bg      = neutral_palette[4]
        local text_display = self.name

        if self.side == coalition.side.RED then
            border_color = red_palette[1]
            fill_color   = red_palette[2]
            text_color   = red_palette[3]
            text_bg      = red_palette[4]
        elseif self.side == coalition.side.BLUE then
            border_color = blue_palette[1]
            fill_color   = blue_palette[2]
            text_color   = blue_palette[3]
            text_bg      = blue_palette[4]
        end

        -- 2. Build Display Text
        if self.zone_type == ZoneTypes.STRONGPOINT then
            text_display = text_display .. "\nSTRONGPOINT"
            text_display = text_display .. "\nConvoys: " .. (self.attack_convoy or 0)
        elseif self.zone_type == ZoneTypes.LOGISTICS then
            text_display = text_display .. "\nLOGISTICS"
            if EraSystem.isHelicopterEraCapable() then
                text_display = text_display .. "\nHelicopters: " .. (self.heli_avail or 0)
            else
                -- in WW2 the script uses heli avail instead of convoys for logistics zones to replace reinforcement helicopters
                text_display = text_display .. "\nConvoys: " .. (self.heli_avail or 0)

            end
        elseif self.zone_type == ZoneTypes.FARP then
            text_display = text_display .. "\nFARP"
        elseif self.zone_type == ZoneTypes.ROADBASE then
            ---@cast self RoadbaseZone
            text_display = text_display .. "\nROADBASE"
            if self.runway_label then
                text_display = text_display .. "\n" .. self.runway_label
            end
        elseif self.zone_type == ZoneTypes.SAMSITE then
            text_display = text_display .. "\nSAM SITE"
        elseif self.zone_type == ZoneTypes.EWSITE then
            text_display = text_display .. "\nEW SITE"
        elseif self.zone_type == ZoneTypes.AIRBASE then
            text_display = text_display .. "\nAIRBASE"
        elseif self.zone_type == ZoneTypes.COMMS then
            text_display = text_display .. "\nCOMMS"
        end

        text_display = text_display.."\nT:"..(self.level or 1).."/4" .. (self.name_suffix or "")

        if addtional_text then
            text_display = text_display .. "\n" .. addtional_text
        end

        -- 3. Cleanup Old Marks
        self._markIds = self._markIds or {
            blue=nil, blueText=nil, blueRwy=nil,
            red=nil,  redText=nil,  redRwy=nil,
            neutral=nil, neutralText=nil, neutralRwy=nil
        }

        if self._markIds.blue        then trigger.action.removeMark(self._markIds.blue) end
        if self._markIds.blueText    then trigger.action.removeMark(self._markIds.blueText) end
        if self._markIds.blueRwy     then trigger.action.removeMark(self._markIds.blueRwy) end
        if self._markIds.red         then trigger.action.removeMark(self._markIds.red) end
        if self._markIds.redText     then trigger.action.removeMark(self._markIds.redText) end
        if self._markIds.redRwy      then trigger.action.removeMark(self._markIds.redRwy) end
        if self._markIds.neutral     then trigger.action.removeMark(self._markIds.neutral) end
        if self._markIds.neutralText then trigger.action.removeMark(self._markIds.neutralText) end
        if self._markIds.neutralRwy  then trigger.action.removeMark(self._markIds.neutralRwy) end

        -- 4. Draw New Marks
        local function drawRoadbaseOverlay(coal_filter, rwy_key)
            if self.zone_type ~= ZoneTypes.ROADBASE or not self.runway_quad then return end
            local rwy_id = nextMarkId()
            local q = self.runway_quad
            trigger.action.quadToAll(coal_filter, rwy_id, q[1], q[2], q[3], q[4],
                Config.draw_color_palette.roadbase_runway_border, Config.draw_color_palette.roadbase_runway_fill, utils.LineStyle.SOLID, true)
            self._markIds[rwy_key] = rwy_id
        end

        if self.side == coalition.side.NEUTRAL then

            local nCircleId = nextMarkId()
            local nTextId   = nextMarkId()

            if self:isCircle() then
                trigger.action.circleToAll(-1, nCircleId, self.zone.point, self.zone.radius, border_color, fill_color, 1, true)
            elseif self:isQuad() then
                trigger.action.quadToAll(-1, nCircleId, self.zone.vertices[4], self.zone.vertices[3],
                    self.zone.vertices[2], self.zone.vertices[1], border_color, fill_color, 1, true)
            end
            drawRoadbaseOverlay(-1, "neutralRwy")
            trigger.action.textToAll(-1, nTextId, self.zone.point, text_color, text_bg, 13, true, text_display)

            self._markIds.neutral = nCircleId
            self._markIds.neutralText = nTextId
        else
            -- Draw for BLUE coalition (if they discovered it)
            if utils.tableContains(stats.blue_discovered_zones, self.zone.name) then

                local bCircleId = nextMarkId()
                local bTextId   = nextMarkId()

                if self:isCircle() then
                    trigger.action.circleToAll(coalition.side.BLUE, bCircleId, self.zone.point, self.zone.radius, border_color, fill_color, 1, true)
                elseif self:isQuad() then
                    trigger.action.quadToAll(coalition.side.BLUE, bCircleId, self.zone.vertices[4], self.zone.vertices[3],
                        self.zone.vertices[2], self.zone.vertices[1], border_color, fill_color, 1, true)
                end
                drawRoadbaseOverlay(coalition.side.BLUE, "blueRwy")
                trigger.action.textToAll(coalition.side.BLUE, bTextId, self.zone.point, text_color, text_bg, 13, true, text_display)

                self._markIds.blue = bCircleId
                self._markIds.blueText = bTextId

            else
                self._markIds.blue, self._markIds.blueText = nil, nil
            end

            -- Draw for RED coalition (if they discovered it)
            if utils.tableContains(stats.red_discovered_zones, self.zone.name) then

                local rCircleId = nextMarkId()
                local rTextId   = nextMarkId()

                if self:isCircle() then
                    trigger.action.circleToAll(coalition.side.RED, rCircleId, self.zone.point, self.zone.radius, border_color, fill_color, 1, true)
                elseif self:isQuad() then
                    trigger.action.quadToAll(coalition.side.RED, rCircleId, self.zone.vertices[4], self.zone.vertices[3],
                        self.zone.vertices[2], self.zone.vertices[1], border_color, fill_color, 1, true)
                end
                drawRoadbaseOverlay(coalition.side.RED, "redRwy")
                trigger.action.textToAll(coalition.side.RED, rTextId, self.zone.point, text_color, text_bg, 13, true, text_display)

                self._markIds.red = rCircleId
                self._markIds.redText = rTextId
            else
                self._markIds.red, self._markIds.redText = nil, nil
            end
        end
    end

    function ZoneHandler:isQuad()
        return self.zone.type == 2
    end

    function ZoneHandler:isCircle()
        return self.zone.type == 0
    end


    ---@param side coalition.side
    ---@param ignore_zone_types ZoneTypes[] Do not allow these zone types
    ---@param zone_types_filter ZoneTypes[] Only allow these zones types
    ---@param discovered boolean
    ---@return ZoneHandler[]
    function ZoneHandler:filterZonesByDistance(side,ignore_zone_types, zone_types_filter, discovered)
        local sorted_zones = {}
        local discovered_zones = {}
        if side == coalition.side.BLUE then
            discovered_zones = stats.blue_discovered_zones
        else
            discovered_zones = stats.red_discovered_zones
        end

        for _,zone in pairs(zones) do
            if (#ignore_zone_types==0 or not utils.tableContains(ignore_zone_types,zone.zone_type))
            and (#zone_types_filter==0 or utils.tableContains(zone_types_filter,zone.zone_type))
            and zone.side == side
            and zone.name ~= self.name
            and (not discovered or utils.tableContains(discovered_zones,zone.name)) then
                table.insert(sorted_zones,zone)
            end
        end
        table.sort(sorted_zones, function(a,b)
            return mist.utils.get2DDist(self.zone.point,a.zone.point) < mist.utils.get2DDist(self.zone.point,b.zone.point)
        end)
        return sorted_zones
    end

    ---@param side coalition.side
    ---@param ignore_zone_names string[]|nil
    ---@param zone_types ZoneTypes[]|nil
    ---@param discovered boolean|nil
    ---@return ZoneHandler|nil, number -- returns closest zone and distance to it
    function ZoneHandler:getClosestZone(side, ignore_zone_names,zone_types,discovered)
        local closestZone = nil
        local closestDistance = math.huge
        local distance = 0

        for _, current_zone in ipairs(zones) do
            if current_zone.name ~= self.name
            and not utils.tableContains(ignore_zone_names or {}, current_zone.name)
            and (not zone_types or utils.tableContains(zone_types, current_zone.zone_type)) then

                local allow_discovered = false
                if discovered then
                    -- Check the discovery list of the CALLER (self.side)
                    if self.side == coalition.side.BLUE and utils.tableContains(stats.blue_discovered_zones, current_zone.name) then
                        allow_discovered = true
                    elseif self.side == coalition.side.RED and utils.tableContains(stats.red_discovered_zones, current_zone.name) then
                        allow_discovered = true
                    end
                else
                    allow_discovered = true -- 'discovered' check is not required
                end

                if allow_discovered then
                    distance = mist.utils.get2DDist(self.zone.point, current_zone.zone.point)

                    -- Check the side of the TARGET (the 'side' parameter)
                    if distance < closestDistance and (side == current_zone.side or side == -1) then
                        closestDistance = distance
                        closestZone = current_zone
                    end
                end
            end
        end

        return closestZone, closestDistance
    end

    ---@param point vec3|vec2
    function ZoneHandler:isPointInsideZone(point)
        if self:isCircle() then
            local dist = mist.utils.get2DDist(point, self.zone.point)
            return dist < self.zone.radius
        elseif self:isQuad() then
            return mist.pointInPolygon(point, self.zone.vertices)
        end
    end

    ---@return ZoneHandler[]
    function ZoneHandler.sortZonesByDistance(point)
        local sorted_zones_simplified = {}

        for _, zone in pairs(zones) do
            local transfer_zone = { name = zone.zone.name }
            transfer_zone.distance = mist.utils.get2DDist(zone.zone.point, point)
            table.insert(sorted_zones_simplified, transfer_zone)
        end

        table.sort(sorted_zones_simplified, function(a, b) return a.distance < b.distance end)

        -- creates a table with a copy of the zones table but sorted
        local sorted_zones = {}
        for _, sorted_zone in pairs(sorted_zones_simplified) do
            for _, zone in pairs(zones) do
                if zone.zone.name == sorted_zone.name then
                    table.insert(sorted_zones, zone)
                end
            end
        end


        return sorted_zones
    end

    function ZoneHandler:updateDiscoveredZones()
        -- makes all zones under MAX_GRND_RECON_DIST added to the discoverd var
        local updated_zones = {}

        for _, other_zone in ipairs(zones) do
            if self.side ~= coalition.side.NEUTRAL and self.side ~= other_zone.side
            and mist.utils.get2DDist(self.zone.point, other_zone.zone.point) < Config.max_ground_recon_range then

                if not utils.tableContains(stats.blue_discovered_zones,other_zone.name) then
                    table.insert(stats.blue_discovered_zones,other_zone.name)
                    table.insert(updated_zones,other_zone.name)
                end

                if not utils.tableContains(stats.red_discovered_zones,other_zone.name) then
                    table.insert(stats.red_discovered_zones,other_zone.name)
                    table.insert(updated_zones,other_zone.name)
                end
            end
        end

        for _,zone_name in ipairs(updated_zones) do
            local zone = ZoneHandler.getFromName(zone_name)
            if zone then
                zone:drawF10()
            end
        end
        CommandHandler.requestMenuRefresh(coalition.side.BLUE)
        CommandHandler.requestMenuRefresh(coalition.side.RED)
    end

    function ZoneHandler:capture(side)
        if self.side == side then return end
        if MISSION_ENDED then return end

        local previous_side = self.side

        if self.side == coalition.side.NEUTRAL then
            stats.neutral_zones = stats.neutral_zones - 1
        elseif self.side == coalition.side.RED then
            stats.red_zones = stats.red_zones - 1
        elseif self.side == coalition.side.BLUE then
            stats.blue_zones = stats.blue_zones - 1
        end

        if self.gci_channel then
            UnitHandler.releaseGCIChannel(self.side, self.gci_channel)
        end
        if self.linked_gci_group then
            local gci_grp = Group.getByName(self.linked_gci_group)
            if gci_grp and gci_grp:isExist() then
                gci_grp:destroy()
            end
        end
        self.gci_channel = nil
        self.linked_gci_group = nil

        self.side = side
        self.level = 1

        if self.side == coalition.side.RED then
            stats.red_zones = stats.red_zones + 1
        elseif self.side == coalition.side.BLUE then
            stats.blue_zones = stats.blue_zones + 1
        elseif self.side == coalition.side.NEUTRAL then
            stats.neutral_zones = stats.neutral_zones + 1
        end

        if self.zone_type == ZoneTypes.COMMS and self.comms_tower_intact then
            utils.editCommsAntennasCount(previous_side, -1)
        end

        if self.zone_type == ZoneTypes.STRONGPOINT and self.side ~= coalition.side.NEUTRAL then
            if previous_side == coalition.side.RED then
                stats.red_strongpoints = stats.red_strongpoints - 1
            elseif previous_side == coalition.side.BLUE then
                stats.blue_strongpoints = stats.blue_strongpoints - 1
            end
            self.attack_convoy = 0
            UnitHandler.updateZoneUnits(self)

        elseif self.zone_type == ZoneTypes.LOGISTICS and self.side ~= coalition.side.NEUTRAL then
            if previous_side == coalition.side.RED then
                stats.red_logistics_zone = stats.red_logistics_zone - 1
            elseif previous_side == coalition.side.BLUE then
                stats.blue_logistics_zone = stats.blue_logistics_zone - 1
            end
            WarehouseManager:handleIncomingSupplies(self.side,{StockTypes.LOGISTICS_CAPTURE})
            self.heli_avail = 0
            -- Depot spawns neutral, if it survived a neutral changeover intact, keep it
            -- running for the new owner instead of destroying and rebuilding it
            local depot_survived_neutral = previous_side == coalition.side.NEUTRAL and self.ammo_depot_intact
            if not depot_survived_neutral then
                self.linked_ammo_depot = nil
                self.ammo_depot_intact = false
                self.ammo_depot_last_destroyed = timer.getTime()
                self.linked_statics = {}
            end
            UnitHandler.updateZoneUnits(self)
        elseif self.zone_type == ZoneTypes.COMMS and self.side ~= coalition.side.NEUTRAL then
            if previous_side == coalition.side.RED then
                stats.red_comms_zones = stats.red_comms_zones - 1
            elseif previous_side == coalition.side.BLUE then
                stats.blue_comms_zones = stats.blue_comms_zones - 1
            end
            if self:isCommsTowerAlive() then
                self.comms_tower_intact = true
                utils.editCommsAntennasCount(self.side, 1)
            else
                -- Mark static as dead, this prevents the check function from flagging it as dead
                self.linked_comms_tower = nil
                self.comms_tower_intact = false
                self.comms_tower_last_destroyed = timer.getTime()
                self.linked_statics = {}
            end
            UnitHandler.updateZoneUnits(self)
        elseif self.zone_type == ZoneTypes.EWSITE and self.side ~= coalition.side.NEUTRAL then
            if previous_side == coalition.side.RED then
                stats.red_ew_zones = stats.red_ew_zones - 1
            elseif previous_side == coalition.side.BLUE then
                stats.blue_ew_zones = stats.blue_ew_zones - 1
            end
            UnitHandler.updateZoneUnits(self)

        elseif (self.zone_type == ZoneTypes.FARP or self.zone_type == ZoneTypes.ROADBASE) and self.side ~= coalition.side.NEUTRAL then
            if previous_side == coalition.side.RED then
                if self.zone_type == ZoneTypes.FARP then
                    stats.red_farp_zones = stats.red_farp_zones - 1
                else
                    stats.red_roadbases = stats.red_roadbases - 1
                end
            elseif previous_side == coalition.side.BLUE then
                if self.zone_type == ZoneTypes.FARP then
                    stats.blue_farp_zones = stats.blue_farp_zones - 1
                else
                    stats.blue_roadbases = stats.blue_roadbases - 1
                end
            end

            if self.zone_type == ZoneTypes.ROADBASE then
                self.tacan_channel = nil
                self.tacan_callsign = nil
            end

            local depot_survived_neutral = previous_side == coalition.side.NEUTRAL and self.ammo_depot_intact
            if not depot_survived_neutral then
                self.linked_ammo_depot = nil
                self.ammo_depot_intact = false
                self.ammo_depot_last_destroyed = timer.getTime()
                self.linked_statics = {}
            end

            timer.scheduleFunction(function ()
                if self.linked_farp then
                    WarehouseManager:clearWarehouse(self.linked_farp)
                end
                UnitHandler.initFARP(self,false)
            end,{},timer.getTime()+5)
            UnitHandler.updateZoneUnits(self)

        elseif (self.zone_type == ZoneTypes.FARP or self.zone_type == ZoneTypes.ROADBASE) and self.side == coalition.side.NEUTRAL then
            if previous_side == coalition.side.RED then
                if self.zone_type == ZoneTypes.FARP then
                    stats.red_farp_zones = stats.red_farp_zones - 1
                else
                    stats.red_roadbases = stats.red_roadbases - 1
                end
            elseif previous_side == coalition.side.BLUE then
                if self.zone_type == ZoneTypes.FARP then
                    stats.blue_farp_zones = stats.blue_farp_zones - 1
                else
                    stats.blue_roadbases = stats.blue_roadbases - 1
                end
            end

            if self.zone_type == ZoneTypes.ROADBASE then
                UnitHandler.resolveRoadbaseFARPName(self)
            end
            if self.linked_farp then
                WarehouseManager:clearWarehouse(self.linked_farp)
            end
            if self.zone_type == ZoneTypes.ROADBASE then
                self.tacan_channel = nil
                self.tacan_callsign = nil
                local airbase = self.linked_farp and Airbase.getByName(self.linked_farp)
                if airbase then
                    -- autoCapture(false) prevents the invisible farps to be recaptured on any opposing forceRegenerateOperations
                    -- vehicle at a distance < 2 km from it.
                    -- This autoCapture will ruin everything if left true.
                    -- invisible farps are autoCapture true by default.
                    airbase:autoCapture(false)
                    airbase:setCoalition(coalition.side.NEUTRAL)
                end
            end

        elseif self.zone_type == ZoneTypes.SAMSITE and self.side ~= coalition.side.NEUTRAL then
            if previous_side == coalition.side.RED then
                stats.red_sam_sites = stats.red_sam_sites - 1
            elseif previous_side == coalition.side.BLUE then
                stats.blue_sam_sites = stats.blue_sam_sites - 1
            end
            UnitHandler.updateZoneUnits(self)

        elseif self.zone_type == ZoneTypes.AIRBASE  then
            if self.airbase_name then
                local airbase = Airbase.getByName(self.airbase_name)
                if airbase then
                    airbase:autoCapture(false)
                    airbase:setCoalition(self.side)

                    -- RESET WAREHOUSE
                    local wh = airbase:getWarehouse()
                    if wh then
                        local inv = wh:getInventory()

                        -- 1. Clear Weapons / Stores (only those we manage)
                        if inv.weapon then
                            for item_name, count in pairs(inv.weapon) do
                                if WarehouseManager:isSupportedWeapon(item_name) then
                                    wh:removeItem(item_name, count)
                                end
                            end
                        end

                        -- 2. Clear Aircraft (only those we manage)
                        if inv.aircraft then
                            for item_name, count in pairs(inv.aircraft) do
                                if WarehouseManager:isSupportedAircraft(item_name) then
                                    wh:removeItem(item_name, count)
                                end
                            end
                        end
                    end
                end
            end

            -- Depot spawns neutral, if it survived a neutral changeover intact, keep it
            -- running for the new owner instead of destroying and rebuilding it
            local depot_survived_neutral = self.ammo_depot_intact and (self.side == coalition.side.NEUTRAL or previous_side == coalition.side.NEUTRAL)
            if not depot_survived_neutral then
                self.linked_ammo_depot = nil
                self.ammo_depot_intact = false
                self.ammo_depot_last_destroyed = timer.getTime()
                self.linked_statics = {}
            end

            if red_airbase and self.airbase_name == red_airbase.airbase_name then
                red_airbase.side = self.side
            elseif blue_airbase and self.airbase_name == blue_airbase.airbase_name then
                blue_airbase.side = self.side
            end

            if previous_side == coalition.side.RED then
                stats.red_airbases = stats.red_airbases - 1
            elseif previous_side == coalition.side.BLUE then
                stats.blue_airbases = stats.blue_airbases - 1
            end
            if self.side ~= coalition.side.NEUTRAL then
                -- recompose ground defences + (for L3/L4) the Airbase SAMs group.
                UnitHandler.updateZoneUnits(self)
            end
        end

        -- remove potential jtacs

        -- remove potential attack convoys in zone
        -- iterated backwards: the branches below de-register enroutes as they go
        for i = #EnrouteManager.enroutes, 1, -1 do
            local enroute = EnrouteManager.enroutes[i]
            if enroute and self.name == enroute.to_zone.name then
                if enroute.ai_task_type == AITaskTypes.ATTACK_CONVOY then
                    local convoy_group = Group.getByName(enroute.group_name)
                    if convoy_group and convoy_group:isExist() then
                        trigger.action.setGroupAIOff(convoy_group)
                        timer.scheduleFunction(function ()
                            if convoy_group:isExist() then
                                convoy_group:destroy()
                            end
                        end, {}, timer.getTime() + math.random(5, 10))
                        EnrouteManager:remove(enroute.group_name)
                    end
                elseif enroute.ai_task_type == AITaskTypes.JTAC then
                    if enroute.jtac then
                        timer.scheduleFunction(function ()
                            enroute.jtac:rtb() -- recalls the JTAC, refunds its tasking supplies and removes its commands
                        end, {}, timer.getTime() + math.random(5, 10))
                    end
                elseif enroute.ai_task_type == AITaskTypes.RESUPPLY_CARGO then
                    local cargo_group = Group.getByName(enroute.group_name)
                    if cargo_group and cargo_group:isExist() then
                        timer.scheduleFunction(function ()
                            if cargo_group:isExist() then
                                cargo_group:destroy()
                                trigger.action.outTextForCoalition(enroute.side,"SITREP: Resupply Aircraft inbound for "..enroute.to_zone.name .. " aborted!",10)
                                trigger.action.outSoundForCoalition(enroute.side,"radio_beep3.ogg")
                                EnrouteManager:remove(enroute.group_name)
                            end
                        end, {}, timer.getTime() + math.random(5, 10))
                    end
                end

            end
        end

        -- Remove junk
        if self.side ~= coalition.side.NEUTRAL then
            local vol = self:calcVolume()
            if vol then
                world.removeJunk(vol)
            end
            if self.attack_convoy then
                self.attack_convoy = 0
            end
            if self.heli_avail then
                self.heli_avail = 0
            end
        end

        local function addSupplies(supply_side)
            timer.scheduleFunction(function ()
                local nearest_valid_zone, nearest_distance = self:getClosestZone(supply_side, nil, {ZoneTypes.LOGISTICS, ZoneTypes.AIRBASE, ZoneTypes.FARP, ZoneTypes.ROADBASE}, true)
                if nearest_valid_zone and nearest_valid_zone.ammo_depot_intact then
                    local added_supplies = Config.supplies.supplies_looted_on_destroyed + math.random(-Config.supplies.supplies_looted_on_destroyed_variance,Config.supplies.supplies_looted_on_destroyed_variance)
                    local local_cap = Config.supplies.supplies_cap[nearest_valid_zone.level or 1] or 0
                    nearest_valid_zone.local_supplies = math.min((nearest_valid_zone.local_supplies or 0) + added_supplies, local_cap)
                    trigger.action.outTextForCoalition(supply_side,"Frontline forces looted " .. added_supplies .. " supplies from "..self.name, 10)
                    trigger.action.outSoundForCoalition(supply_side, "radio_beep3.ogg")
                end
            end,{},timer.getTime()+math.random(30,60))
        end

        -- Notify players
        if self.side == coalition.side.BLUE then

            --Add discovered zone to blue players
            if not utils.tableContains(stats.blue_discovered_zones, self.name) then
                table.insert(stats.blue_discovered_zones, self.name)
            end

            if previous_side == coalition.side.RED then
                trigger.action.outTextForCoalition(1,"SITREP: Allied forces lost control of " .. self.name .. ".", 15)
            end

            trigger.action.outTextForCoalition(2,"SITREP: Allied forces have occupied " .. self.name .. ".", 15)

            -- Adds supplies on capture
            addSupplies(self.side)

        elseif self.side == coalition.side.RED then
            --Add discovered zone to blue players
            if not utils.tableContains(stats.red_discovered_zones, self.name) then
                table.insert(stats.red_discovered_zones, self.name)
            end
            -- Adds supplies on capture
            addSupplies(self.side)

            if previous_side == coalition.side.BLUE then
                trigger.action.outTextForCoalition(2,"SITREP: Allied forces lost control of " .. self.name .. ".", 15)
            end

            trigger.action.outTextForCoalition(1,"SITREP: Allied forces have occupied " .. self.name .. ".", 15)
        else
            trigger.action.outText("SITREP: ".. self.name .. " is now neutral territory.", 15)
        end

        if self.side == coalition.side.NEUTRAL then
            self.last_capture_attempt = nil
            self:drawF10()
        else
            self.last_attacked_by = nil
            self.last_capture_attempt = nil

            self.attack_convoy = 0
            self.heli_avail = 0
            self:drawF10()
            self:updateDiscoveredZones()

        end

        trigger.action.outSound("radio click.ogg")
        MissionLogger:info("Zone " .. self.zone.name .. " captured by " .. utils.coalitionToString(self.side))

        -- Invalidate cached operation lists immediately after ownership changes.
        if TheatreCommander.blue_op_manager and TheatreCommander.blue_op_manager.forceRegenerateOperations then
            TheatreCommander.blue_op_manager:forceRegenerateOperations()
        end
        if TheatreCommander.red_op_manager and TheatreCommander.red_op_manager.forceRegenerateOperations then
            TheatreCommander.red_op_manager:forceRegenerateOperations()
        end

        timer.scheduleFunction(function ()
            CommandHandler.requestMenuRefresh()
            if MISSION_ENDED then return end
            if stats.blue_zones == 0 and stats.red_zones > 0 then
                MISSION_ENDED = true
                world.removeEventHandler(ev)
                trigger.action.outText("************\n\n  REDFOR achieved total domination !\n\n************", 500)
                ZoneHandler.handleMissionEnd()
            elseif stats.red_zones == 0 and stats.blue_zones > 0 then
                MISSION_ENDED = true
                world.removeEventHandler(ev)
                trigger.action.outText("************\n\n  BLUFOR achieved total domination !\n\n************", 500)
                ZoneHandler.handleMissionEnd()
            end
        end,nil,timer.getTime()+10)

    end

    function ZoneHandler.handleMissionEnd()
        if not (Config.server and Config.server.reset_on_mission_end) then return end

        local delay = Config.server.reset_delay or 60

        MissionLogger:info("Mission ended, campaign reset scheduled in " .. delay .. " seconds.")
        --trigger.action.outText("Mission will reset in " .. delay .. " seconds. Player progression is kept.", delay)

        timer.scheduleFunction(function ()
            if PersistenceManager and PersistenceManager.enabled then
                PersistenceManager:deleteSaveFile()
            end
            TheatreCommander:restartMission()
        end, {}, timer.getTime() + delay)
    end

    ---@return volume|nil
    function ZoneHandler:calcVolume()
        local vol
        if self:isCircle() then
        -- sphere around circle zone
        vol = {
            id = world.VolumeType.SPHERE,
            params = { point = self.zone.point, radius = self.zone.radius }
        }
        elseif self:isQuad() then
            -- bounding box around quad vertices
            local minX, maxX = math.huge, -math.huge
            local minZ, maxZ = math.huge, -math.huge
            for _, v in ipairs(self.zone.vertices) do
                if v.x < minX then minX = v.x end
                if v.x > maxX then maxX = v.x end
                if v.z < minZ then minZ = v.z end
                if v.z > maxZ then maxZ = v.z end
            end
            vol = {
                id = world.VolumeType.BOX,
                params = {
                    min = { x = minX, y = -1000, z = minZ },
                    max = { x = maxX, y = 99999, z = maxZ }
                }
            }
        end
        return vol
    end
    ---@param zone_name string
    ---@return ZoneHandler|nil
    function ZoneHandler.getFromName(zone_name)
        for _, search_zone in pairs(zones) do
            if search_zone.name == zone_name then
                return search_zone
            end
        end
        return nil
    end

    function ZoneHandler:hasCaptureHeliAvailable()
        return (self.heli_avail or 0) > 0
    end

    ---@return boolean
    function ZoneHandler:isRunwayDisabled()
        if self.zone_type ~= ZoneTypes.AIRBASE then return false end
        if not self.runway_destroyed or not self.runway_destroyed_until then return false end
        return self.runway_destroyed_until > timer.getTime()
    end

    ---@param duration number|nil
    function ZoneHandler:markRunwayDisabled(duration)
        if self.zone_type ~= ZoneTypes.AIRBASE then return end
        local disable_time = duration or Config.operations.runway_destroyed_duration or 3600
        self.runway_destroyed = true
        self.runway_destroyed_until = timer.getTime() + disable_time
    end

    function ZoneHandler:checkIfEmpty()

        local units_count=0
        for i = #self.linked_groups, 1, -1 do
            local group = Group.getByName(self.linked_groups[i])
            if group and group:isExist() then
                units_count = units_count + group:getSize()
            else
                table.remove(self.linked_groups, i)
            end
        end

        local statics_count=0
        for i = #self.linked_statics, 1, -1 do
            local static_name = self.linked_statics[i]
            local static = StaticObject.getByName(static_name)

            if static and static.isExist and static:isExist() then
                -- The ammo depot and comms tower spawn neutral and should not count
                -- as an occupying presence blocking the zone from turning neutral.
                if static_name ~= self.linked_ammo_depot and static_name ~= self.linked_comms_tower then
                    statics_count = statics_count +1
                end
            else
                table.remove(self.linked_statics, i)
            end
        end

        if units_count + statics_count == 0 then
            self.linked_groups = {}
            return true
        else
            return false
        end
    end

    function ZoneHandler:checkIfEmptyAndCapture()
        if self.side == coalition.side.NEUTRAL then return false end
        local units_in_zone = utils.getUnitsInZoneObj(self)


        local static_in_zone = utils.getStaticsInZoneObj(self, {self.linked_ammo_depot,self.linked_comms_tower})

        MissionLogger:info("Checking if zone "..self.name.." is empty, units found " .. (#units_in_zone or 0)..", statics found "..(#static_in_zone or 0))

        --check if all units are not airborne, remove them
        for i = #units_in_zone, 1, -1 do
            local unit = units_in_zone[i]
            if unit:inAir() then
                table.remove(units_in_zone, i)
            end
        end

        if static_in_zone and #static_in_zone >0 then
            return false
        end
        if units_in_zone and #units_in_zone > 0 then
            return false
        end
        -- if no units in zone, neutralise it
        self:capture(coalition.side.NEUTRAL)
        return true

    end

    function ZoneHandler:isPointClearOfUnits(vec3_point, min_clearance)
        local vol = { id = world.VolumeType.SPHERE, params = { point = vec3_point, radius = min_clearance } }
        local found = false
        world.searchObjects({Object.Category.UNIT, Object.Category.STATIC}, vol, function() found = true end)
        if found then return false
        else return true end
    end

    --- Adds Capture Helicopters/Convoys or Attack Convoys to zones, based on chance
    --- @param chance number Chance from 1-100 to add assets
    function ZoneHandler:addAIAssets(chance)
        if math.random(1,100) > chance then return end

        if self.zone_type == ZoneTypes.LOGISTICS then
            self.heli_avail = self.heli_avail or 0
            if self.heli_avail < Config.tasking.max_capture_helicopters_per_logistics_zone then
                self.heli_avail = self.heli_avail + 1
            end
        elseif self.zone_type == ZoneTypes.STRONGPOINT then
            if self.attack_convoy < Config.tasking.max_attack_convoys_per_strongpoint_zone then
                self.attack_convoy = self.attack_convoy +1
            end
            -- WW2: strongpoints also stock ground capture convoys (no capture helos exist)
            if not EraSystem.isHelicopterEraCapable() then
                self.attack_convoy = self.attack_convoy or 0
                if self.attack_convoy < Config.tasking.max_attack_convoys_per_strongpoint_zone then
                    self.attack_convoy = self.attack_convoy + 1
                end
            end
        end
        self:drawF10()
    end

    ---@return boolean
    function ZoneHandler:isCommsTowerAlive()
        if not self.linked_comms_tower then return false end
        local comms_tower = StaticObject.getByName(self.linked_comms_tower)
        return comms_tower ~= nil and comms_tower:isExist() and comms_tower:getLife() >= 1
    end

    function ZoneHandler:checkCOMMSZone()
        if self.side == coalition.side.NEUTRAL then return end
        if self.zone_type ~= ZoneTypes.COMMS then return end

        local comms_tower = nil
        if self.linked_comms_tower then
            comms_tower = StaticObject.getByName(self.linked_comms_tower)
        end

        -- First, check the actual status of the tower
        local is_alive = self:isCommsTowerAlive()

        if not self.comms_tower_intact and not self.comms_tower_last_destroyed then
            -- tower was destroyed but time not recorded, record it now
            self.comms_tower_last_destroyed = timer.getTime()
        end

        -- If the script thinks the tower is intact, but it's NOT alive, mark it as destroyed.
        if self.comms_tower_intact and not is_alive then
            local dead_comms_name = self.linked_comms_tower
            self.comms_tower_intact = false
            self.comms_tower_last_destroyed = timer.getTime()
            for i = #self.linked_statics, 1, -1 do
                if self.linked_statics[i] == dead_comms_name then
                    table.remove(self.linked_statics, i)
                end
            end
            self.linked_comms_tower = nil
            utils.editCommsAntennasCount(self.side, -1)

            trigger.action.outTextForCoalition(self.side, "Sector ALERT: "..self.name.." has lost its communications tower.",20)
            trigger.action.outSoundForCoalition(self.side,"alert1.ogg")
            timer.scheduleFunction(function ()
                trigger.action.outSoundForCoalition(self.side,"alert1.ogg")
            end,{},timer.getTime()+1)

            -- Destroy the "dead body"
            if comms_tower and comms_tower:isExist() then
                comms_tower:destroy()
            end
        end

        -- Check if the tower is pending respawn or ready to respawn
        if self.comms_tower_last_destroyed and not self.comms_tower_intact and
        self.comms_tower_last_destroyed + (Config.comms_tower_respawn_time) > timer.getTime() then
            -- Not enough time has passed
            MissionLogger:info(self.name .." comms tower pending respawn")
            -- display remaining time in mins to zone
            local time_remaining = math.ceil((self.comms_tower_last_destroyed + (Config.comms_tower_respawn_time) - timer.getTime()) / 60)
            local time_text = "Rebuild in T-"..time_remaining.." min"
            self:drawF10(time_text)
            return
        elseif not self.comms_tower_intact and self.comms_tower_last_destroyed
        and self.comms_tower_last_destroyed + (Config.comms_tower_respawn_time) <= timer.getTime() then
            -- Respawn the tower
            MissionLogger:info(self.name .." comms tower respawn")

            -- respawn the comms tower (spawned neutral so it never blocks the zone from turning neutral)
            local country_name = 82 -- UN Peace Keepers

            local pnt= mist.getRandomPointInZone(self.zone.name,40) or {x=self.zone.point.x-67, y=self.zone.point.z+42}

            local comms_tower_gr = mist.dynAddStatic({
                type = "Comms tower M",
                country = country_name,
                category = "Fortifications",
                x = pnt.x,
                y = pnt.y})

            if comms_tower_gr then
                self.comms_tower_intact = true
                self.linked_comms_tower = comms_tower_gr.name
                self.comms_tower_last_destroyed = nil

                utils.editCommsAntennasCount(self.side, 1)
                self:drawF10()
                -- Every level reduces the respawn time by 10%
                local level_modifier = 1 - (((self.level or 1) -1) * 0.1)
                Config.comms_tower_respawn_time = math.floor(Config.comms_tower_respawn_time * level_modifier)

                trigger.action.outSoundForCoalition(self.side,"chatter3.ogg")
                trigger.action.outTextForCoalition(self.side, "SITREP: COMMS "..self.name.." has rebuilt its communications tower.",10)
            else
                MissionLogger:error("Could not spawn comms tower for ".. self.name)
            end
        end
    end

    function ZoneHandler:checkSUPPLIES()
        if self.side == coalition.side.NEUTRAL then return end
        if not (self.zone_type == ZoneTypes.AIRBASE or self.zone_type == ZoneTypes.FARP
        or self.zone_type == ZoneTypes.ROADBASE or self.zone_type == ZoneTypes.LOGISTICS) then return end

        self.local_supplies = self.local_supplies or 0

        local zone_level = self.level or 1
        local depot_cap = Config.supplies.supplies_cap[zone_level] or 0

        ---@type StaticObject[]
        local depots = {} -- Ammunition depots

        local supply_static = EraSystem.getSupplyStatic()

        for _, static_name in pairs(self.linked_statics) do

            local static = StaticObject.getByName(static_name)
            if static and static:isExist() then
                if static:getTypeName() == supply_static.type then
                    table.insert(depots, static)
                end
            else
                -- Remove from tracking
                for i = #self.linked_statics, 1, -1 do
                    if self.linked_statics[i] == static_name then
                        table.remove(self.linked_statics, i)
                        break
                    end
                end
            end

        end

        -- Alert players and remove supplies/ cancel production if statics dead

        if #depots==0 and self.ammo_depot_intact == true then
            self.ammo_depot_intact = false
            self.ammo_depot_last_destroyed = timer.getTime()

            if self.local_supplies > 0 then

                -- The loss of the Ammunition depots causes the loss of all local supplies
                trigger.action.outTextForCoalition(self.side, "Sector ALERT: Secondary explosions confirmed at "..self.name..". Field reports indicate "..self.local_supplies.." supplies were lost in the blast and subsequent fires.",20)
                trigger.action.outSoundForCoalition(self.side,"alert1.ogg")
                timer.scheduleFunction(function ()
                    trigger.action.outSoundForCoalition(self.side,"alert1.ogg")
                end,{},timer.getTime()+1)
                self.local_supplies = 0
            end

        end

        local max_local_supplies = (#depots > 0 and self.ammo_depot_intact ~= false) and depot_cap or 0
        self.local_supplies = math.min(self.local_supplies, max_local_supplies)

        local depot_respawn_time = Config.ammo_depot_respawn_time or (65*60)

        if self.ammo_depot_last_destroyed and not self.ammo_depot_intact
        and self.ammo_depot_last_destroyed + depot_respawn_time > timer.getTime() then
            -- Pending respawn

            -- Display the time remaining for spawn
            local time_remaining = math.ceil((self.ammo_depot_last_destroyed + depot_respawn_time - timer.getTime())/60)
            local time_text = "Rebuild in T-"..time_remaining.." min"
            self:drawF10(time_text)
            MissionLogger:info(self.name .." Ammunition depot pending respawn")

            return false
        elseif not self.ammo_depot_intact and self.ammo_depot_last_destroyed
        and self.ammo_depot_last_destroyed + depot_respawn_time <= timer.getTime() then
            -- Ammunition Depot respawn

            MissionLogger:info(self.name .." Ammunition depot respawn")


            -- respawn the ammo depot
            local country_name = 82 -- UN Peace Keepers

            local pnt = mist.getRandomPointInZone(self.zone.name,40) or {x=self.zone.point.x-67, y=self.zone.point.z+42}

            local ammo_depot_gr = mist.dynAddStatic({
                type = supply_static.type,
                country = country_name,
                category = supply_static.category,
                x = pnt.x,
                y = pnt.y})
                if ammo_depot_gr then
                    self.ammo_depot_intact = true
                    self.linked_ammo_depot = ammo_depot_gr.name
                    table.insert(self.linked_statics, ammo_depot_gr.name)
                    self.ammo_depot_last_destroyed = nil
                    utils.editAmmoDepotsCount(self.side, 1)
                    trigger.action.outTextForCoalition(self.side, "SITREP: "..self.name.." supply storage and production depot has been rebuilt.",10)
                    trigger.action.outSoundForCoalition(self.side,"chatter3.ogg")
            self:drawF10()
            end
        end

        -- Expire any engineer/sabotage production ration that has run its course.
        if self.production_ration_until and timer.getTime() >= self.production_ration_until then
            self.production_ration = nil
            self.production_ration_until = nil
            self.name_suffix = nil
            self:drawF10()
        end

        if #depots >0 then
            local production = Config.supplies.supplies_production[zone_level] or 0
            local logistics_mult = Config.supplies.logistics_mult or 2
            if self.zone_type == ZoneTypes.LOGISTICS then production = production * logistics_mult end

            -- Engineer (+) / sabotage (-) squads scale production while active.
            if self.production_ration then production = math.floor(production * self.production_ration) end

            self.local_supplies = math.min(self.local_supplies + production,max_local_supplies)


        end



    end

    function ZoneHandler:checkRunwayStatus()
        if self.zone_type ~= ZoneTypes.AIRBASE then return true end
        if not self.runway_destroyed or not self.runway_destroyed_until then return true end

        local time_left = self.runway_destroyed_until - timer.getTime()
        if time_left > 0 then
            local minutes_left = math.ceil(time_left / 60)
            self:drawF10("Runway INOP T-" .. minutes_left .. " min")
            return false
        end

        self.runway_destroyed = false
        self.runway_destroyed_until = nil
        self:drawF10()

        if self.side ~= coalition.side.NEUTRAL then
            trigger.action.outTextForCoalition(self.side, "SITREP: " .. self.name .. " is operational.", 10)
            trigger.action.outSoundForCoalition(self.side, "radio_beep3.ogg")
        end
        return true
    end

end
