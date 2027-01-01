---@class Operation
---@field type OperationTypes
---@field strike_type string | nil
---@field code number
---@field status OperationStatus
---@field target_zone_name string
---@field operation_name string
---@field escort_label string|nil
---@field assigned_player_id number | nil
---@field assigned_unit_name string | nil
---@field xp_reward number
---@field objectives table
---@field is_joint_op boolean
---@field joint_op_leader_id number | nil
---@field joint_op_leader_name string | nil
---@field joint_op_members table<number, string>
---@field joint_op_join_code number | nil
---@field pilot_position vec3 | nil
---@field smoke_spawned boolean | nil
---@field load_zone_name string | nil
---@field strategic_manifest table[] | nil
---@field strategic_manifest_text string | nil
---@field aircraft_category string | nil
---@field time_limit_seconds number | nil
---@field deadline_time number | nil 
---@field operation_id string | nil
---@field marker_id number | nil
---@field escort_source "AI"|"PLAYER"|nil who flies the escorted flight
---@field escort_task_type string|nil AI task type or player operation type being escorted
---@field planned_flight_id number|nil AI escort: id of the queued PlannedFlight
---@field escorted_op_code number|nil PLAYER escort: code of the escorted player operation
---@field escorted_group_name string|nil AI escort: group name once launched
---@field escorted_unit_names string[]|nil units that must all survive (snapshot at launch/accept)
---@field launch_abs_time number|nil AI escort: in-game time of day the flight launches
---@field escort_departure_name string|nil
---@field escort_destination_name string|nil
---@field escort_aircraft_type string|nil
---@field escort_aircraft_count number|nil
---@field escort_launched boolean|nil
---@field escort_airborne boolean|nil escorted flight has taken off at least once
---@field escort_landed boolean|nil success recorded (landed at a friendly base, all alive)

---@class OperationManager
---@field side coalition.side
---@field home_airbase ZoneHandler
---@field last_generation_time number
---@field generation_cooldown number seconds>0
---@field downed_pilots vec3[]
---@field available_operations Operation[]
---@field active_operations Operation[]
OperationManager = {}
do

    OperationManager.instances = {}

    OperationManager.EventHandler = {}

   ---@param event table
    function OperationManager.EventHandler:onEvent(event)
        if not OperationManager.instances then return end
        for _, instance in ipairs(OperationManager.instances) do
            instance:onEvent(event)
        end
    end


    function OperationManager:new(side, home_airbase)
        self.__index = self
        local obj = {
            side = side,
            home_airbase = home_airbase,
            downed_pilots = {},
            available_operations = {},
            active_operations = {},
            last_generation_time = 0, -- Cache timestamp
            generation_cooldown = Config.operations.operation_refresh_time or 30, -- seconds
        }
        setmetatable(obj, self)
        table.insert(OperationManager.instances, obj)
        if not OperationManager._handler_registered then
            world.addEventHandler(OperationManager.EventHandler)
            OperationManager._handler_registered = true
        end
        return obj
    end

    OperationManager.leave_timeouts = OperationManager.leave_timeouts or {}

    ---@param unit Unit
    ---@return string|nil
    local function getTimeoutKey(unit)
        if not unit or not unit.getPlayerName then return nil end
        return ExperienceManager.getUserKey(unit) or unit:getName()
    end

    --- Records a leave timeout for the player controlling the given unit.
    ---@param unit Unit
    function OperationManager:applyLeaveTimeout(unit)
        if not Config.operations.leave_timeout.enabled then return end
        local key = getTimeoutKey(unit)
        if not key then return end
        OperationManager.leave_timeouts[key] = timer.getTime() + (Config.operations.leave_timeout.duration or 600)
    end

    --- Returns the remaining timeout in seconds, or 0 if the player may act.
    ---@param unit Unit
    ---@return number
    function OperationManager:getLeaveTimeoutRemaining(unit)
        if not Config.operations.leave_timeout.enabled then return 0 end
        local key = getTimeoutKey(unit)
        if not key then return 0 end
        local expiry = OperationManager.leave_timeouts[key]
        if not expiry then return 0 end
        local remaining = expiry - timer.getTime()
        if remaining <= 0 then
            OperationManager.leave_timeouts[key] = nil
            return 0
        end
        return remaining
    end

    --- Checks the timeout and notifies the player if blocked.
    ---@param unit Unit
    ---@return boolean blocked
    function OperationManager:checkLeaveTimeout(unit)
        local remaining = self:getLeaveTimeoutRemaining(unit)
        if remaining <= 0 then return false end
        local unit_id = unit:getID()
        local minutes = math.floor(remaining / 60)
        local seconds = math.floor(remaining % 60)
        trigger.action.outTextForUnit(unit_id,
            string.format("You left an operation recently. You can start or join another in %d:%02d.", minutes, seconds), 10)
        trigger.action.outSoundForUnit(unit_id, "radio_txrx.ogg")
        return true
    end

    ---In-game time of day as HH:MM.
    ---@param abs_time number
    ---@return string
    local function formatClock(abs_time)
        local t = math.floor(abs_time) % 86400
        return string.format("%02d:%02d", math.floor(t / 3600), math.floor((t % 3600) / 60))
    end

    ---"Label         value" row for briefings.
    ---@param label string
    ---@param value string
    ---@return string
    local function briefRow(label, value)
        return string.format("%-14s%s", label, value)
    end

    ---"ACTIVE OPERATION\nType  [Name]" header.
    ---@param op Operation
    ---@return string
    local function activeOpHeader(op)
        return string.format("ACTIVE OPERATION\n%s  [%s]", op.type, op.operation_name)
    end

    ---@param op Operation
    ---@return string
    local function formatObjectives(op)
        local txt = "Objectives"
        for i, obj in ipairs(op.objectives) do
            txt = txt .. string.format("\n%d. %s", i, obj.description)
        end
        return txt
    end

    ---@param op Operation
    ---@return string
    local function escortKey(op)
        return tostring(op.escort_source) .. ":" .. tostring(op.planned_flight_id or op.escorted_op_code)
    end

    ---@param op Operation
    ---@return string e.g. "2x Su-25T (CAS)"
    local function escortFlightLabel(op)
        return string.format("%dx %s", op.escort_aircraft_count or 1,
            op.escort_aircraft_type or "aircraft")
    end

    ---@param op Operation
    ---@return boolean
    function OperationManager:isOperationActive(op)
        for _, active_op in ipairs(self.active_operations) do
            if active_op == op then return true end
        end
        return false
    end

    ---Calls fn for the leader and every joint member whose unit still exists.
    ---@param op Operation
    ---@param fn fun(unit_id: number, unit: Unit)
    function OperationManager:forEachParticipant(op, fn)
        local participants = {}
        if op.assigned_player_id and op.assigned_unit_name then
            participants[op.assigned_player_id] = op.assigned_unit_name
        end
        for member_id, member_unit_name in pairs(op.joint_op_members or {}) do
            participants[member_id] = member_unit_name
        end
        for unit_id, unit_name in pairs(participants) do
            local unit = Unit.getByName(unit_name)
            if unit and unit:isExist() then
                fn(unit_id, unit)
            end
        end
    end

    ---@param op Operation
    ---@param text string
    ---@param duration number
    ---@param sound string|nil
    function OperationManager:notifyParticipants(op, text, duration, sound)
        self:forEachParticipant(op, function(unit_id)
            trigger.action.outTextForUnit(unit_id, text, duration)
            if sound then trigger.action.outSoundForUnit(unit_id, sound) end
        end)
    end

    ---@param op Operation
    ---@param success boolean
    ---@param reason string|nil failure reason (ignored on success)
    ---@param duration number|nil
    function OperationManager:announceOperationResult(op, success, reason, duration)
        local name = string.upper(op.operation_name or "UNKNOWN")
        local text
        if success then
            text = string.format("SITREP OPERATION %s success !", name)
        else
            text = string.format("SITREP OPERATION %s failed, %s", name, reason or "unknown reason")
        end
        trigger.action.outTextForCoalition(self.side, text, duration or 15)
    end

    ---First escorted unit still alive (the "lead" the tracker points to).
    ---@param op Operation
    ---@return Unit|nil
    function OperationManager:getEscortedLead(op)
        for _, unit_name in ipairs(op.escorted_unit_names or {}) do
            local unit = Unit.getByName(unit_name)
            if unit and unit:isExist() then return unit end
        end
        return nil
    end

    ---@param operation Operation
    ---@return vec3|nil
    function OperationManager:getOperationTargetPoint(operation)
        if not operation then return nil end

        if operation.type == OperationTypes.CSAR then
            return operation.pilot_position
        end

        -- ESCORT: the escorted lead once it exists, the departure base before that.
        if operation.type == OperationTypes.ESCORT then
            local lead = self:getEscortedLead(operation)
            if lead then return lead:getPoint() end
            local departure = operation.escort_departure_name and ZoneHandler.getFromName(operation.escort_departure_name)
            return departure and departure.zone and departure.zone.point or nil
        end

        -- CONVOY ESCORT: the convoy lead once spawned, the departure zone before that.
        if operation.type == OperationTypes.HELO_ESCORT then
            local lead = self:getEscortedLead(operation)
            if lead then return lead:getPoint() end
            local source = operation.convoy_source_name and ZoneHandler.getFromName(operation.convoy_source_name)
            return source and source.zone and source.zone.point or nil
        end

        local zone_tgt = ZoneHandler.getFromName(operation.target_zone_name)
        if not zone_tgt or not zone_tgt.zone or not zone_tgt.zone.point then
            return nil
        end

        local target_point = zone_tgt.zone.point
        if operation.type == OperationTypes.STRIKE then
            if operation.strike_type == "COMMS" and zone_tgt.linked_comms_tower then
                local comms_tower = StaticObject.getByName(zone_tgt.linked_comms_tower)
                if comms_tower and comms_tower:isExist() then
                    target_point = comms_tower:getPoint()
                end
            elseif operation.strike_type == "LOGISTICS" then
                local supply_static = EraSystem.getSupplyStatic()
                for _, static_name in pairs(zone_tgt.linked_statics or {}) do
                    local static = StaticObject.getByName(static_name)
                    if static and static:isExist()
                    and static:getTypeName() == supply_static.type then
                        target_point = static:getPoint()
                        break
                    end
                end
            elseif operation.strike_type == "FARP" then
                for _, static_name in pairs(zone_tgt.linked_statics or {}) do
                    local static = StaticObject.getByName(static_name)
                    if static and static:isExist() then
                        target_point = static:getPoint()
                        break
                    end
                end
            end
        end

        return target_point
    end

    ---@param point vec3
    ---@return string
    function OperationManager:formatElevation(point)
        local elev = land.getHeight({ x = point.x, y = point.z })
        return string.format("Elevation: %dm | %dft", math.floor(elev), math.floor(elev * 3.280839895))
    end

    ---@param operation Operation
    function OperationManager:removeOperationMarker(operation)
        if operation and operation.marker_id then
            trigger.action.removeMark(operation.marker_id)
            operation.marker_id = nil
        end
    end

    ---@param unit Unit
    function OperationManager:requestMarker(unit)
        if not unit or not unit.getPlayerName then return end
        local unit_id = unit:getID()

        ---@type Operation|nil
        local active_op = nil
        for _, op in ipairs(self.active_operations) do
            if op.assigned_player_id == unit_id then
                active_op = op
                break
            end
            if op.is_joint_op and op.joint_op_members and op.joint_op_members[unit_id] then
                active_op = op
                break
            end
        end

        if not active_op then
            trigger.action.outTextForUnit(unit_id, "No active operation.", 10)
            trigger.action.outSoundForUnit(unit_id, "radio_txrx.ogg")
            return
        end

        if active_op.type == OperationTypes.INTERCEPT then
            trigger.action.outTextForUnit(unit_id, "No fixed target to mark for this operation.", 10)
            trigger.action.outSoundForUnit(unit_id, "radio_txrx.ogg")
            return
        end

        local target_point = self:getOperationTargetPoint(active_op)
        if not target_point then
            trigger.action.outTextForUnit(unit_id, "Target location not available for this operation.", 10)
            trigger.action.outSoundForUnit(unit_id, "radio_txrx.ogg")
            return
        end

        local group = unit:getGroup()
        if not group or not group:isExist() then return end
        local group_id = group:getID()

        -- Refresh: drop any previously placed marker before adding a new one.
        self:removeOperationMarker(active_op)

        local label
        if active_op.type == OperationTypes.CSAR then
            label = string.format("%s - downed pilot", active_op.operation_name)
        elseif active_op.type == OperationTypes.ESCORT then
            label = string.format("%s (position at %s)", active_op.operation_name, formatClock(timer.getAbsTime()))
        else
            label = string.format("%s - %s", active_op.operation_name, active_op.type)
        end

        active_op.marker_id = nextMarkId()
        trigger.action.markToGroup(active_op.marker_id, label, target_point, group_id, false)

        trigger.action.outTextForUnit(unit_id, "Marker placed on the F10 map.", 10)
        trigger.action.outSoundForUnit(unit_id, "radio_txrx.ogg")
    end

    ---@param unit Unit
    function OperationManager:showActiveOperation(unit)
        if not unit or not unit.getPlayerName then return end
        local unit_id = unit:getID()

        local active_mission = nil
        for _, op in ipairs(self.active_operations) do
            -- Check if player is the leader
            if op.assigned_player_id == unit:getID() then
                active_mission = op
                break
            end
            -- Check if player is a joint operation member
            if op.is_joint_op and op.joint_op_members and op.joint_op_members[unit:getID()] then
                active_mission = op
                break
            end
        end

        if not active_mission then
            trigger.action.outTextForUnit(unit_id, "No active operation.", 10)
            trigger.action.outSoundForUnit(unit_id, "radio_txrx.ogg")
            return
        end

        if active_mission.type == OperationTypes.ESCORT then
            local outtxt = string.format("%s\n\n%s\n\n%s\n\n%s",
                activeOpHeader(active_mission),
                self:formatEscortBriefing(active_mission),
                briefRow("SITUATION", self:formatEscortStatus(active_mission, unit)),
                formatObjectives(active_mission))
            trigger.action.outTextForUnit(unit_id, outtxt, 60)
            trigger.action.outSoundForUnit(unit_id, "radio_txrx.ogg")
            return
        end

        if active_mission.type == OperationTypes.HELO_ESCORT then
            local outtxt = string.format("%s\n\n%s\n\n%s\n\n%s",
                activeOpHeader(active_mission),
                self:formatConvoyEscortBriefing(active_mission),
                self:formatConvoyEscortStatus(active_mission, unit),
                formatObjectives(active_mission))
            trigger.action.outTextForUnit(unit_id, outtxt, 60)
            trigger.action.outSoundForUnit(unit_id, "radio_txrx.ogg")
            return
        end

        -- Handle CSAR operations differently
        if active_mission.type == OperationTypes.CSAR then
            if not active_mission.pilot_position then
                trigger.action.outTextForUnit(unit_id, "Pilot position not found.", 10)
                self:cancelOperation(unit)
                return
            end
            
            local lat, lon = coord.LOtoLL(active_mission.pilot_position)
            local mgrs = coord.LLtoMGRS(lat, lon)
            
            local outtxt = activeOpHeader(active_mission) .. "\n\n" .. briefRow("Mission", "Rescue downed pilot")

            outtxt = outtxt .. string.format("\n\nDowned pilot location\n%s\n%s\nMGRS %s",
                mist.tostringLL(lat, lon, 2), mist.tostringLL(lat, lon, 2, true), mist.tostringMGRS(mgrs, 3))

            outtxt = outtxt .. "\n\n" .. formatObjectives(active_mission)

            -- Show distance to pilot
            local player_pos = unit:getPoint()
            if player_pos and active_mission.pilot_position then
                local dist = mist.utils.get2DDist(player_pos, active_mission.pilot_position)
                outtxt = outtxt .. "\n\n" .. briefRow("Distance", string.format("%.0fm", dist))
                outtxt = outtxt .. "\n" .. briefRow("Required", string.format("%dm", Config.operations.csar_rescue_radius or 50))
            end
            trigger.action.outTextForUnit(unit_id, outtxt, 120)
            trigger.action.outSoundForUnit(unit_id, "radio_txrx.ogg")
            return
        end

        local zone_tgt = ZoneHandler.getFromName(active_mission.target_zone_name)
        if not zone_tgt or not zone_tgt.zone or not zone_tgt.zone.point then
            trigger.action.outTextForUnit(unit_id, "Target zone not found for this operation.", 10)
            self:cancelOperation(unit)
            return
        end

        local target_point = self:getOperationTargetPoint(active_mission) or zone_tgt.zone.point

        local lat, lon = coord.LOtoLL(target_point)
        local mgrs = coord.LLtoMGRS(lat, lon)

        local outtxt = activeOpHeader(active_mission)
        if active_mission.type ~= OperationTypes.RECON and active_mission.type ~= OperationTypes.DEEP_RECON
        and active_mission.type ~= OperationTypes.INTERCEPT then
            outtxt = outtxt .. "\n\n" .. briefRow("Target", active_mission.target_zone_name)
        end

        if active_mission.type ~= OperationTypes.INTERCEPT then
            outtxt = outtxt .. string.format("\n\nCoordinates\n%s\n%s\nMGRS %s\n%s",
                mist.tostringLL(lat, lon, 5), mist.tostringLL(lat, lon, 5, true), mist.tostringMGRS(mgrs, 5),
                self:formatElevation(target_point))
        end

        outtxt = outtxt .. "\n\n" .. formatObjectives(active_mission)

        trigger.action.outTextForUnit(unit_id, outtxt, 120)
        trigger.action.outSoundForUnit(unit_id, "radio_txrx.ogg")
    end

    -- Bombs released near a working runway are followed until they reach the ground
    -- handle each bomb once using weak keys
    local handled_bombs = setmetatable({}, { __mode = "k" })

    ---@param point table vec3
    ---@return ZoneHandler|nil zone whose runway (plus a 150 m margin) contains the point
    local function findRunwayZoneAtPoint(point)
        for _, zone in ipairs(zones) do
            if zone.zone_type == ZoneTypes.AIRBASE and zone.airbase_name and not zone:isRunwayDisabled() then
                local airbase = Airbase.getByName(zone.airbase_name)
                local runways = airbase and airbase.getRunways and airbase:getRunways()
                for _, runway in pairs(runways or {}) do
                    if runway.position and runway.course and runway.length and runway.width then
                        local dx = point.x - runway.position.x
                        local dz = point.z - runway.position.z
                        local course = runway.course
                        if course > (2 * math.pi) then
                            course = math.rad(course)
                        end
                        local cos_course = math.cos(course)
                        local sin_course = math.sin(course)

                        local local_x = dx * sin_course + dz * cos_course
                        local local_z = dx * cos_course - dz * sin_course

                        if math.abs(local_x) <= ((runway.width / 2) + 150)
                        and math.abs(local_z) <= ((runway.length / 2) + 150) then
                            return zone
                        end
                    end
                end
            end
        end
        return nil
    end

    ---@param point table vec3
    ---@param range number meters
    ---@return boolean
    local function isOperationalRunwayWithin(point, range)
        for _, zone in ipairs(zones) do
            if zone.zone_type == ZoneTypes.AIRBASE and zone.airbase_name and not zone:isRunwayDisabled()
            and mist.utils.get2DDist(point, zone.zone.point) <= range then
                return true
            end
        end
        return false
    end

    ---@param zone ZoneHandler
    ---@param attacker_side coalition.side|nil
    local function disableRunway(zone, attacker_side)
        zone:markRunwayDisabled(Config.operations.runway_destroyed_duration or 3600)
        zone:drawF10()

        trigger.action.outTextForCoalition(zone.side, "Sector ALERT: RUNWAY at " .. zone.name .. " is inoperative !", 15)
        trigger.action.outSoundForCoalition(zone.side, "alert1.ogg")

        if attacker_side and attacker_side ~= zone.side then
            trigger.action.outTextForCoalition(attacker_side, "SITREP: RUNWAY strike successful at " .. zone.name, 12)
            trigger.action.outSoundForCoalition(attacker_side, "chatter2.ogg")
        end

        MissionLogger:info("Runway disabled at " .. zone.name)
    end

    ---@param weapon Weapon
    ---@param attacker_side coalition.side|nil
    local function followBombToImpact(weapon, attacker_side)
        local give_up_at = timer.getTime() + 600
        local last_point, last_vel

        timer.scheduleFunction(function(_, now)
            if weapon:isExist() then
                if now > give_up_at then return end
                last_point = weapon:getPoint()
                last_vel = weapon:getVelocity()
                local height = last_point.y - land.getHeight({ x = last_point.x, y = last_point.z })
                local descent = -(last_vel.y or 0)
                local next_in = 1
                if descent > 1 then
                    next_in = math.max(0.1, math.min(1, height / descent / 2))
                end
                return now + next_in
            end

            -- weapon does not exist, it exploded, hit, or miss
            if not last_point then return end
            local impact = last_point
            local descent = -(last_vel.y or 0)
            local ground = land.getHeight({ x = last_point.x, y = last_point.z })
            if last_point.y - ground > math.max(50, descent * 2) then return end
            if descent > 1 then
                local t = math.min(math.max((last_point.y - ground) / descent, 0), 1)
                impact = { x = last_point.x + last_vel.x * t, y = ground, z = last_point.z + last_vel.z * t }
            end

            local zone = findRunwayZoneAtPoint(impact)
            if zone then
                disableRunway(zone, attacker_side)
            end
        end, nil, timer.getTime() + 0.1)
    end

    --- S_EVENT_SHOT handling for runway bombing.
    ---@param event table
    function OperationManager.handleBombRelease(event)
        local weapon = event.weapon
        if not (weapon and weapon.getDesc) then return end
        if handled_bombs[weapon] then return end
        handled_bombs[weapon] = true

        local weapon_desc = weapon:getDesc()
        if not weapon_desc or weapon_desc.category ~= Weapon.Category.BOMB then return end

        local release_point = weapon:getPoint()
        if not release_point then return end

        -- Prevents ground units triggering runway destruction
        if event.initiator and event.initiator.inAir then
            if not event.initiator:inAir() then return end
        end

        local attacker_side = nil
        if event.initiator and event.initiator.getCoalition then
            attacker_side = event.initiator:getCoalition()
        end

        -- Released over the runway: counts at once, as before
        local zone = findRunwayZoneAtPoint(release_point)
        if zone then
            disableRunway(zone, attacker_side)
            return
        end

        -- Released from a distance: count it where it lands
        local range = Config.operations.runway_bomb_tracking_range or (50 * 1000)
        if isOperationalRunwayWithin(release_point, range) then
            followBombToImpact(weapon, attacker_side)
        end
    end

    --- @param event table
    function OperationManager:onEvent(event)
        self:onEscortEvent(event)

        if event.id == world.event.S_EVENT_DEAD or event.id == world.event.S_EVENT_CRASH or event.id == world.event.S_EVENT_PILOT_DEAD then
            if event.initiator and event.initiator.getPlayerName then
                local dead_unit_name = event.initiator.unit_name or event.initiator:getName()
                local dead_unit_id = event.initiator:getID()

                for i = #self.active_operations, 1, -1 do
                    local op = self.active_operations[i]
                    
                    -- Check if dead player is the leader
                    if op.assigned_unit_name == dead_unit_name then
                        -- If joint operation and there are members, transfer leadership to first active member
                        if op.is_joint_op and op.joint_op_members then
                            local new_leader_found = false
                            for member_id, member_unit_name in pairs(op.joint_op_members) do
                                local member_unit = Unit.getByName(member_unit_name)
                                if member_unit and member_unit:isExist() and member_unit:isActive() then
                                    -- Transfer leadership
                                    op.assigned_player_id = member_id
                                    op.assigned_unit_name = member_unit_name
                                    op.joint_op_leader_id = member_id
                                    op.joint_op_leader_name = member_unit:getPlayerName() or member_unit_name

                                    -- Remove from members list
                                    op.joint_op_members[member_id] = nil

                                    -- Notify remaining participants
                                    trigger.action.outTextForUnit(member_id, "You are now the operation leader!", 10)
                                    trigger.action.outSoundForUnit(member_id, "radio_txrx.ogg")

                                    for remaining_id, _ in pairs(op.joint_op_members) do
                                        trigger.action.outTextForUnit(remaining_id, member_unit:getPlayerName() .. " is now the operation leader.", 10)
                                        trigger.action.outSoundForUnit(remaining_id, "radio_txrx.ogg")
                                    end
                                    
                                    new_leader_found = true
                                    break
                                end
                            end
                            
                            -- If no new leader found, fail the operation
                            if not new_leader_found then
                                op.status = OperationStatus.FAILED
                                self:announceOperationResult(op, false, "all operatives lost")
                                if op.type == OperationTypes.STRATEGIC_AIRLIFT then
                                    self:cancelStrategicAirliftOperation(op, true)
                                end
                                self:removeOperationMarker(op)
                                table.remove(self.active_operations, i)
                            end
                        else
                            -- Solo operation - fail it
                            op.status = OperationStatus.FAILED
                            self:announceOperationResult(op, false, "operative lost")
                            if op.type == OperationTypes.STRATEGIC_AIRLIFT then
                                self:cancelStrategicAirliftOperation(op, true)
                            end
                            self:removeOperationMarker(op)
                            table.remove(self.active_operations, i)
                        end
                    else
                        -- Check if dead player is a joint op member
                        if op.is_joint_op and op.joint_op_members and op.joint_op_members[dead_unit_id] then
                            op.joint_op_members[dead_unit_id] = nil

                            -- Notify remaining participants
                            local leader_unit = Unit.getByName(op.assigned_unit_name)
                            if leader_unit and leader_unit:isExist() then
                                trigger.action.outTextForUnit(op.assigned_player_id, "A joint operation member has been lost.", 10)
                                trigger.action.outSoundForUnit(op.assigned_player_id, "radio_txrx.ogg")

                            end
                            for member_id, _ in pairs(op.joint_op_members) do
                                trigger.action.outTextForUnit(member_id, "A joint operation member has been lost.", 10)
                                trigger.action.outSoundForUnit(member_id, "radio_txrx.ogg")

                            end
                        end
                    end
                end
            end
        elseif event.id == world.event.S_EVENT_KILL then
            -- Handle kill events for INTERCEPT operations
            if event.initiator and event.target and event.initiator.getName then
                for _, op in ipairs(self.active_operations) do
                    if op.type == OperationTypes.INTERCEPT and op.is_joint_op then
                        -- Check if killer is the leader or any joint operation_type member
                        local killer_unit_name = event.initiator:getName()
                        local is_participant = false
                        
                        if killer_unit_name == op.assigned_unit_name then
                            is_participant = true
                        elseif op.joint_op_members then
                            for _, member_unit_name in pairs(op.joint_op_members) do
                                if killer_unit_name == member_unit_name then
                                    is_participant = true
                                    break
                                end
                            end
                        end
                        
                        if is_participant then
                            for _, obj in ipairs(op.objectives) do
                                if obj.onKill and not obj.completed then
                                    obj:onKill(event, event.initiator, op)
                                end
                            end
                        end
                    elseif op.type == OperationTypes.INTERCEPT then
                        -- Non joint op intercept - original behavior
                        local player_unit = Unit.getByName(op.assigned_unit_name)
                        if player_unit and player_unit:isExist() then
                            for _, obj in ipairs(op.objectives) do
                                if obj.onKill and not obj.completed then
                                    obj:onKill(event, player_unit, op.target_zone_name)
                                end
                            end
                        end
                    end
                end
            end
        elseif event.id == world.event.S_EVENT_SHOT and event.weapon then
            OperationManager.handleBombRelease(event)
        elseif event.id == world.event.S_EVENT_PLAYER_LEAVE_UNIT then
            if event.initiator and event.initiator.getName then
                local unit_name = event.initiator:getName()
                local unit_id = event.initiator:getID()
                
                for i = #self.active_operations, 1, -1 do
                    local op = self.active_operations[i]
                    
                    -- Check if leaving player is the leader
                    if op.assigned_unit_name == unit_name then
                        -- If joint operation and there are members, transfer leadership
                        if op.is_joint_op and op.joint_op_members then
                            local new_leader_found = false
                            for member_id, member_unit_name in pairs(op.joint_op_members) do
                                local member_unit = Unit.getByName(member_unit_name)
                                if member_unit and member_unit:isExist() and member_unit:isActive() then
                                    -- Transfer leadership
                                    op.assigned_player_id = member_id
                                    op.assigned_unit_name = member_unit_name
                                    op.joint_op_leader_id = member_id
                                    op.joint_op_leader_name = member_unit:getPlayerName() or member_unit_name

                                    -- Remove from members list
                                    op.joint_op_members[member_id] = nil

                                    -- Notify remaining participants
                                    trigger.action.outTextForUnit(member_id, "You are now the operation leader!", 10)
                                    trigger.action.outSoundForUnit(member_id, "radio_txrx.ogg")
                                    for remaining_id, _ in pairs(op.joint_op_members) do
                                        trigger.action.outTextForUnit(remaining_id, member_unit:getPlayerName() .. " is now the operation leader.", 10)
                                        trigger.action.outSoundForUnit(remaining_id, "radio_txrx.ogg")
                                    end
                                    
                                    new_leader_found = true
                                    break
                                end
                            end
                            
                            if not new_leader_found then
                                op.status = OperationStatus.FAILED
                                self:announceOperationResult(op, false, "all operatives left")
                                trigger.action.outSoundForCoalition(self.side, "radio_txrx.ogg")
                                
                                if op.type == OperationTypes.STRATEGIC_AIRLIFT then
                                    self:cancelStrategicAirliftOperation(op, true)
                                end
                                self:removeOperationMarker(op)
                                table.remove(self.active_operations, i)
                            end
                        else
                            -- Solo operation - fail it
                            op.status = OperationStatus.FAILED
                            self:announceOperationResult(op, false, "operative left")
                            if op.type == OperationTypes.STRATEGIC_AIRLIFT then
                                self:cancelStrategicAirliftOperation(op, true)
                            end
                            self:removeOperationMarker(op)
                            table.remove(self.active_operations, i)
                        end
                    else
                        -- Check if leaving player is a joint operation member
                        if op.is_joint_op and op.joint_op_members and op.joint_op_members[unit_id] then
                            op.joint_op_members[unit_id] = nil

                            -- Notify remaining participants
                            local leader_unit = Unit.getByName(op.assigned_unit_name)
                            if leader_unit and leader_unit:isExist() then
                                trigger.action.outTextForUnit(op.assigned_player_id, "A joint operation member has left the operation.", 10)
                                trigger.action.outSoundForUnit(op.assigned_player_id, "radio_txrx.ogg")
                            end
                            for member_id, _ in pairs(op.joint_op_members) do
                                trigger.action.outTextForUnit(member_id, "A joint operation member has left the operation.", 10)
                                trigger.action.outSoundForUnit(member_id, "radio_txrx.ogg")
                            end
                        end
                    end
                end
            end
        elseif event.id == world.event.S_EVENT_EJECTION and event.initiator then
            local eject_unit = event.initiator
            if eject_unit and eject_unit.getPoint and eject_unit.getCoalition then
                local eject_pos = eject_unit:getPoint()

                if self.side == eject_unit:getCoalition() then
                    table.insert(self.downed_pilots, eject_pos)
                    MissionLogger:info("Recorded downed pilot")
                    MissionLogger:info(eject_pos)
                end
            end
        end
    end

    local operations_name = {
    "Direct Resolve", "Rapid Talon", "Iron Sabre", "Titan Hammer",
    "Apex Strike", "Vanguard Fury", "Bold Predator", "Crimson Dagger",
    "Sincere Accord", "Quiet Vigil", "Noble Support", "Unified Assistance",
    "Guardian Shield", "Steady Anchor", "Pacific Relief", "Kindred Spirit",
    "Distant Horizon", "Indigo Prism", "Obsidian Lens", "Silent Echo",
    "Amber Signal", "Vector Trace", "Canyon Mist", "Arctic Frontier",
    "Desert Pulse", "Oceanic Surge", "Mountain Path", "Savanna Gate",
    "Global Sentinel", "Atlantic Link","Kinetic Flow","Rolling Thunder",
    "Copper Shield","Desert Sentry"
}

    ---@param unit Unit|nil
    ---@return vec3
    function OperationManager:getOperationAnchor(unit)
        if unit and unit.isExist and unit:isExist() then
            return unit:getPoint()
        end
        return self.home_airbase.zone.point
    end

    ---@param zone ZoneHandler
    ---@return boolean
    function OperationManager:isConsideredDeep(zone)
        local _, depth = zone:getClosestZone(self.side)
        if not depth then return false end
        return depth > (Config.operations.deep_recon_min_depth or 60000)
    end

    function OperationManager:generateOperations()
        -- Performance optimization: Use cached operations if recently generated
        local current_time = timer.getTime()
        -- Allow first generation (last_generation_time == 0) or if cooldown has elapsed
        if self.last_generation_time > 0 and (current_time - self.last_generation_time < self.generation_cooldown) then
            return -- Use cached operations
        end
        MissionLogger:info("Regenerating operations")
        self.last_generation_time = current_time
        
        local reference_pos = self.home_airbase.zone.point
        local friendly_coalition = self.side
        local enemy_coalition = utils.getEnemyCoalition(friendly_coalition)

        local function isOffensiveOperation(op_type)
            return op_type == OperationTypes.RECON
                or op_type == OperationTypes.DEEP_RECON
                or op_type == OperationTypes.CAS
                or op_type == OperationTypes.SEAD
                or op_type == OperationTypes.DEAD
                or op_type == OperationTypes.RUNWAY_BOMBING
                or op_type == OperationTypes.STRIKE
        end

        local function isDefensiveOperation(op_type)
            return op_type == OperationTypes.CAP
                or op_type == OperationTypes.INTERCEPT
                or op_type == OperationTypes.AIRDROP
                or op_type == OperationTypes.STRATEGIC_AIRLIFT
        end

        local discovered_zones = {}
        if self.side == coalition.side.BLUE then
            discovered_zones = stats.blue_discovered_zones
        elseif self.side ==coalition.side.RED then
            discovered_zones = stats.red_discovered_zones
        end

        -- Convert discovered_zones to a hash table for O(1) lookup instead of O(n)
        local discovered_zones_set = {}
        for _, zone_name in ipairs(discovered_zones) do
            discovered_zones_set[zone_name] = true
        end

        for i = #self.available_operations, 1, -1 do
            local op = self.available_operations[i]

            local remove_op = false

            -- If this zone is now Active (taken by a player), remove it from Available.
            if self:isZoneActive(op.target_zone_name) then
                remove_op = true
            elseif op.type ~= OperationTypes.CSAR and op.type ~= OperationTypes.ESCORT
            and op.type ~= OperationTypes.HELO_ESCORT then
                -- ESCORT offers follow the dispatcher queue instead (syncEscortOperations)
                -- CONVOY ESCORT offers are checked by generateConvoyEscortOperations
                local zone = ZoneHandler.getFromName(op.target_zone_name)
                if not zone then
                    remove_op = true
                else
                    -- Keep cached ops aligned with their intended target ownership.
                    if isOffensiveOperation(op.type) and zone.side ~= enemy_coalition then
                        remove_op = true
                    elseif isDefensiveOperation(op.type) and zone.side ~= self.side then
                        remove_op = true
                    end

                    -- RECON is only valid for undiscovered enemy zones.
                    local is_discovered = discovered_zones_set[op.target_zone_name] == true
                    local is_recon = op.type == OperationTypes.RECON or op.type == OperationTypes.DEEP_RECON
                    if is_recon and is_discovered then
                        remove_op = true
                    elseif not is_recon and not is_discovered then
                        remove_op = true
                    elseif is_recon and (op.type == OperationTypes.DEEP_RECON) ~= self:isConsideredDeep(zone) then
                        -- A front moved: regenerate with the right RECON/DEEP_RECON flavour
                        remove_op = true
                    end
                end
            end

            if remove_op then
                table.remove(self.available_operations, i)
            end
        end

        local sorted_zones = ZoneHandler.sortZonesByDistance(reference_pos)
        for _, zone in ipairs(sorted_zones) do

            if not self:isZoneActive(zone.name) and not self:isMissionProposed(zone.name)
            then
                -- RECON over enemy zones
                if zone.side == enemy_coalition and not discovered_zones_set[zone.name] then
                    -- Depth is measured from the nearest friendly zone, so every front
                    -- (main front, carrier beachhead, ...) gets shallow RECON near its own line
                    if self:isConsideredDeep(zone) then
                        table.insert(self.available_operations, self:createDEEPRECONOperation(zone))
                    else
                        table.insert(self.available_operations, self:createRECONOperation(zone))
                    end
                end

                if zone.side == enemy_coalition and discovered_zones_set[zone.name] then
                    -- CAS against a STRONGPOINT
                    if zone.zone_type == ZoneTypes.STRONGPOINT then
                        local op = self:createCASOperation(zone)
                        table.insert(self.available_operations, op)
                    end

                    -- SEAD/DEAD against a SAMSITE
                    if zone.zone_type == ZoneTypes.SAMSITE then
                        -- Check if SAM site still has active radar units
                        if UnitHandler.checkIfZoneHasUnitWithAttributes(zone, Config.operations.attributes_for_SEAD_targeting) == true then
                            local sead_op = self:createSEADOperation(zone)
                            table.insert(self.available_operations, sead_op)
                        else
                            local dead_op = self:createDEADOperation(zone)
                            table.insert(self.available_operations, dead_op)
                        end

                    end

                    if zone.zone_type == ZoneTypes.AIRBASE then
                        local op = self:createCASOperation(zone)
                        table.insert(self.available_operations, op)

                        if not zone:isRunwayDisabled() then
                            local runway_op = self:createRunwayBombingOperation(zone)
                            table.insert(self.available_operations, runway_op)
                        end

                        if zone.ammo_depot_intact then
                            local strike_op = self:createStrikeOperation(zone, "LOGISTICS")
                            table.insert(self.available_operations, strike_op)
                        end
                    end
                    -- STRIKE against COMMS or LOGISTICS
                    if zone.zone_type == ZoneTypes.COMMS then
                        if zone.comms_tower_intact then
                            local strike_op = self:createStrikeOperation(zone, "COMMS")
                            table.insert(self.available_operations, strike_op)
                        else
                            local op = self:createCASOperation(zone)
                            table.insert(self.available_operations, op)
                        end
                    end

                    if zone.zone_type == ZoneTypes.EWSITE then
                        local op = self:createCASOperation(zone)
                        table.insert(self.available_operations, op)
                    end

                    if zone.zone_type == ZoneTypes.FARP or zone.zone_type == ZoneTypes.ROADBASE then
                        if zone.linked_statics and #zone.linked_statics > 0 then
                            local strike_op = self:createStrikeOperation(zone, "FARP")
                            table.insert(self.available_operations, strike_op)
                        else
                            local op = self:createCASOperation(zone)
                            table.insert(self.available_operations, op)
                        end
                    end

                    if zone.zone_type == ZoneTypes.LOGISTICS then
                        if zone.ammo_depot_intact then
                            local strike_op = self:createStrikeOperation(zone, "LOGISTICS")
                            table.insert(self.available_operations, strike_op)
                        else
                            local op = self:createCASOperation(zone)
                            table.insert(self.available_operations, op)
                        end
                    end
                end

                -- CAP over a friendly zone
                if zone.side == friendly_coalition and discovered_zones_set[zone.name] then
                    local closest_enemy_zone, dist = zone:getClosestZone(enemy_coalition)
                    if closest_enemy_zone and dist and dist < 50000 then
                        local op = self:createCAPOperation(zone)
                        table.insert(self.available_operations, op)
                    end
                end

                -- INTERCEPT near friendly zones close to enemy territory
                if zone.side == friendly_coalition and discovered_zones_set[zone.name] then
                    local closest_enemy_zone, dist = zone:getClosestZone(enemy_coalition)
                    if closest_enemy_zone and dist and dist < (Config.operations.intercept_max_distance_to_enemy or 75000) then
                        local op = self:createINTERCEPTOperation(zone)
                        table.insert(self.available_operations, op)
                    end
                end

                -- AIRDROP or REINFORCEMENT over friendly zones (mutually exclusive)
                if zone.side == friendly_coalition and discovered_zones_set[zone.name] and zone.level < 4 then
                    local closest_enemy_zone, dist = zone:getClosestZone(enemy_coalition)
                    if closest_enemy_zone and dist  then
                        if math.random(0,100) > 50 and dist < Config.operations.max_distance_to_frontline_for_airdrops then
                            local op = self:createAIRDROPOperation(zone)
                            table.insert(self.available_operations, op)
                        elseif dist < Config.operations.reinforcement_max_range then
                            local op = self:createREINFORCEMENTOperation(zone)
                            table.insert(self.available_operations, op)
                        end
                    end
                end

                
                -- STRATEGIC AIRLIFT from any friendly zone to friendly airbase/FARP destinations
                if Config.operations.strategic_airlift.enabled
                and zone.side == friendly_coalition
                and discovered_zones_set[zone.name] then
                    local target_zone = self:findStrategicAirliftTargetZone(zone, friendly_coalition, discovered_zones_set)
                    if target_zone and not self:isMissionProposed(target_zone.name) and not self:isZoneActive(target_zone.name) then
                        local op = self:createSTRATEGICAIRLIFTOperation(zone, target_zone)
                        if op then
                            table.insert(self.available_operations, op)
                        end
                    end
                end
            end
        end

        -- CONVOY ESCORT for helicopters between two friendly zones
        self:generateConvoyEscortOperations(discovered_zones_set)

        -- CSAR operations for downed pilots
        if #self.downed_pilots > 0 then
            -- Check if we already have a CSAR operation for each downed pilot
            local csar_count = 0
            for _, op in ipairs(self.available_operations) do
                if op.type == OperationTypes.CSAR then
                    csar_count = csar_count + 1
                end
            end
            for _, active_op in ipairs(self.active_operations) do
                if active_op.type == OperationTypes.CSAR then
                    csar_count = csar_count + 1
                end
            end
            
            -- Create CSAR operations for pilots that don't have one yet
            while csar_count < #self.downed_pilots do
                local csar_op = self:createCSAROperation()
                if csar_op then
                    table.insert(self.available_operations, csar_op)
                    csar_count = csar_count + 1
                else
                    break
                end
            end
        end
    end

    function OperationManager:createOperationCode()
        local function codeExists(code)
            if code == 0 then return true end
            for _, op in ipairs(self.available_operations) do
                if op.code == code then return true end
            end
            for _, op in ipairs(self.active_operations) do
                if op.code == code then return true end
                if op.joint_op_join_code == code then return true end
            end
            return false
        end

        local code = 0
        while codeExists(code) do
            code = math.random(100, 999)
        end
        return code
    end

    ---@param load_zone ZoneHandler
    ---@param target_zone ZoneHandler
    ---@param aircraft_category UserAircraftCategories
    ---@return number
    function OperationManager:computeStrategicAirliftTimeLimit(load_zone, target_zone, aircraft_category)
        local cfg = Config.operations.strategic_airlift or {}
        local dist_m = mist.utils.get2DDist(load_zone.zone.point, target_zone.zone.point)
        local sec_per_km = cfg.seconds_per_km or 65
        local raw = math.floor((dist_m / 1000) * sec_per_km)
        local min_time = cfg.min_time or 0
        local max_time = cfg.max_time or raw
        return math.max(min_time, math.min(raw, max_time))
    end

    ---@param load_zone ZoneHandler
    ---@param target_zone ZoneHandler
    ---@param aircraft_category UserAircraftCategories
    ---@return number
    function OperationManager:computeStrategicAirliftReward(load_zone, target_zone, aircraft_category)
        local base_xp = Config.operations.strategic_airlift.base_xp or 1200
        local xp_per_km = Config.operations.strategic_airlift.xp_per_km or 2
        local dist_m = mist.utils.get2DDist(load_zone.zone.point, target_zone.zone.point)
        local reward = (base_xp + math.floor((dist_m / 1000) * xp_per_km))
        return math.floor(reward)
    end

    ---@param zone ZoneHandler|nil
    ---@return boolean
    function OperationManager:isStrategicAirliftTargetZone(zone)
        if not zone then return false end
        return zone.zone_type == ZoneTypes.AIRBASE or zone.zone_type == ZoneTypes.FARP or zone.zone_type == ZoneTypes.ROADBASE
    end

    ---@param load_zone ZoneHandler
    ---@param friendly_coalition coalition.side
    ---@param discovered_set table<string, boolean>
    ---@return ZoneHandler|nil
    function OperationManager:findStrategicAirliftTargetZone(load_zone, friendly_coalition, discovered_set)
        local candidates = {}
        for _, zone in ipairs(zones) do
            if zone.name ~= load_zone.name
            and zone.side == friendly_coalition
            and self:isStrategicAirliftTargetZone(zone)
            and discovered_set[zone.name] then
                local dist = mist.utils.get2DDist(load_zone.zone.point, zone.zone.point)
                if dist >= Config.operations.strategic_airlift.min_route_distance and dist <= Config.operations.strategic_airlift.max_route_distance then
                    table.insert(candidates, { zone = zone, dist = dist })
                end
            end
        end

        if #candidates == 0 then return nil end

        table.sort(candidates, function(a, b) return a.dist < b.dist end)
        local pick_idx = math.random(1, #candidates)
        return candidates[pick_idx].zone
    end

    ---@return part[]
    function OperationManager:getStrategicAirliftEligibleParts()
        local eligible = {}
        for _, part in ipairs(ctld.parts or {}) do
            if part.type == ctld.AssetTypes.TROOPS
            or part.type == ctld.AssetTypes.CARGO_CRATES
            or part.type == ctld.AssetTypes.VEHICLES then
                local valid = true
                if part.type == ctld.AssetTypes.VEHICLES then
                    if (part.crates_required or 1) > Config.operations.strategic_airlift.max_vehicle_crates_required then
                        valid = false
                    end
                end
                if part.weight and part.weight > 2000 then
                    valid = false
                end
                if valid then
                    table.insert(eligible, part)
                end
            end
        end
        return eligible
    end

    ---@param entries part[]
    ---@param part_type string
    ---@return part[]
    function OperationManager:filterPartsByType(entries, part_type)
        local out = {}
        for _, entry in ipairs(entries) do
            if entry.type == part_type then
                table.insert(out, entry)
            end
        end
        return out
    end

    ---@class Manifest
    ---@field part_name string
    ---@field part_desc string
    ---@field part_type AssetTypes
    ---@field quantity number

    ---@return Manifest[]
    function OperationManager:buildStrategicAirliftManifest()
        local total_items = math.random(Config.operations.strategic_airlift.min_manifest_items, Config.operations.strategic_airlift.max_manifest_items)

        local eligible = self:getStrategicAirliftEligibleParts()
        local troops = self:filterPartsByType(eligible, ctld.AssetTypes.TROOPS)
        local crates = self:filterPartsByType(eligible, ctld.AssetTypes.CARGO_CRATES)
        local vehicles = self:filterPartsByType(eligible, ctld.AssetTypes.VEHICLES)

        local troops_weight = Config.operations.strategic_airlift.category_weights.troops
        local crates_weight = Config.operations.strategic_airlift.category_weights.crates
        local vehicles_weight = Config.operations.strategic_airlift.category_weights.vehicles

        local function pick_category()
            local total = troops_weight + crates_weight + vehicles_weight
            local r = math.random(1, total)
            if r <= troops_weight then return ctld.AssetTypes.TROOPS end
            if r <= (troops_weight + crates_weight) then return ctld.AssetTypes.CARGO_CRATES end
            return ctld.AssetTypes.VEHICLES
        end

        local manifest_by_name = {}
        for _ = 1, total_items do
            local category = pick_category()
            local pool = troops
            if category == ctld.AssetTypes.CARGO_CRATES then pool = crates end
            if category == ctld.AssetTypes.VEHICLES then pool = vehicles end

            if #pool > 0 then
                local picked = pool[math.random(1, #pool)]
                if not manifest_by_name[picked.name] then
                    manifest_by_name[picked.name] = {
                        part_name = picked.name,
                        part_desc = picked.desc,
                        part_type = picked.type,
                        quantity = 0
                    }
                end
                manifest_by_name[picked.name].quantity = manifest_by_name[picked.name].quantity + 1
            end
        end

        ---@type Manifest[]
        local manifest = {}
        for _, row in pairs(manifest_by_name) do
            table.insert(manifest, row)
        end
        table.sort(manifest, function(a, b) return a.part_desc < b.part_desc end)
        return manifest
    end

    ---@param manifest table[]
    ---@return string
    function OperationManager:formatStrategicAirliftManifest(manifest)
        local lines = {}
        for _, row in ipairs(manifest or {}) do
            table.insert(lines, string.format("- %s x%d", row.part_desc, row.quantity))
        end
        return table.concat(lines, "\n")
    end

    ---@param operation Operation|nil
    ---@param zone ZoneHandler|nil
    ---@return boolean, table<string, number>, table<string, Object[]>
    function OperationManager:isStrategicAirliftManifestBoardedInZone(operation, zone)
        local delivered = {}
        local delivered_objects = {}
        if not operation or not zone then return false, delivered, delivered_objects end

        local required = {}
        for _, req in ipairs(operation.strategic_manifest or {}) do
            required[req.part_name] = req.quantity or 0
        end
        local objects_in_zone = UnitHandler.findObjectsInZone(zone)
        for _, obj in pairs(objects_in_zone) do
            if obj and obj:isExist() then
                local asset_name = obj:getName()
                local part_name = asset_name and ctld.getPackedPartName(asset_name) or nil
                if part_name and required[part_name] then
                    local point = obj:getPoint()
                    if point then
                        local ground_y = land.getHeight({ x = point.x, y = point.z })
                        if point.y > (ground_y + Config.operations.strategic_airlift.boarded_object_height_agl) then
                            delivered[part_name] = (delivered[part_name] or 0) + 1
                            delivered_objects[part_name] = delivered_objects[part_name] or {}
                            table.insert(delivered_objects[part_name], obj)
                        end
                    end
                end
            end
        end
        for _, req in ipairs(operation.strategic_manifest or {}) do
            if (delivered[req.part_name] or 0) < (req.quantity or 0) then
                return false, delivered, delivered_objects
            end
        end

        return true, delivered, delivered_objects
    end

    ---@param operation Operation
    ---@param cleanup_assets boolean
    function OperationManager:cancelStrategicAirliftOperation(operation, cleanup_assets)
        if not operation then return end

        if operation.operation_id then
            ctld.clearOperationLoads(operation.operation_id)
            ctld.clearOperationContextForOperation(operation.operation_id)
            if cleanup_assets then
                ctld.clearOperationAssets(operation.operation_id)
            end
        end
    end

    function OperationManager:createCASOperation(target_zone)
        ---@type Operation
        local op = {
            type = OperationTypes.CAS,
            code = self:createOperationCode(),
            status = OperationStatus.AVAILABLE,
            target_zone_name = target_zone.name,
            operation_name = operations_name[math.random(#operations_name)],
            xp_reward = math.random(10,13)*100,
            is_joint_op = true,
            joint_op_leader_id = nil,
            joint_op_leader_name = nil,
            joint_op_members = {},
            joint_op_join_code = nil,
            objectives = {
                {
                    description = "Clear Strongpoint "..target_zone.name.." of all units.",
                    completed = false,
                    check = function(self, player_unit)
                        local zone = ZoneHandler.getFromName(target_zone.name)
                        if not zone then return false end
                        if zone.side == player_unit:getCoalition()
                        or zone.side == coalition.side.NEUTRAL then
                            return true
                        end
                        for _, group_name in ipairs(zone.linked_groups) do
                            local group = Group.getByName(group_name)
                            if group and group:isExist() and group:getSize() > 0 then
                                return false
                            end
                        end
                        return true
                    end
                }
            }
        }
        return op
    end

    function OperationManager:createCSAROperation()
        if #self.downed_pilots == 0 then return nil end

        -- Get the first downed pilot position
        local pilot_pos = self.downed_pilots[1]
        -- set the y coord to ground level
        pilot_pos.y = land.getHeight({x = pilot_pos.x, y = pilot_pos.z})

        ---@type Operation
        local op = {
            type = OperationTypes.CSAR,
            code = self:createOperationCode(),
            status = OperationStatus.AVAILABLE,
            xp_reward = math.random(12,18)*100,
            target_zone_name = "CSAR Location", -- Special identifier for CSAR
            operation_name = operations_name[math.random(#operations_name)],
            pilot_position = pilot_pos, -- Store the actual position
            smoke_spawned = false, -- Track if smoke has been spawned
            is_joint_op = false, -- CSAR is typically solo but can be changed
            joint_op_leader_id = nil,
            joint_op_leader_name = nil,
            joint_op_members = {},
            joint_op_join_code = nil,
            objectives = {
                {
                    description = "Locate and rescue the downed pilot",
                    completed = false,
                    rescue_radius = Config.operations.csar_rescue_radius or 50,
                    check = function(self, player_unit)
                        local player_pos = player_unit:getPoint()
                        if not player_pos then return false end

                        -- Check distance from downed pilot
                        local dist = mist.utils.get3DDist(pilot_pos, player_pos)
                        if dist <= self.rescue_radius then
                            -- Player is close enough - rescue successful
                            return true
                        end

                        return false
                    end
                }
            }
        }
        return op
    end



    function OperationManager:createINTERCEPTOperation(target_zone)
        ---@type Operation
        local op = {
            type = OperationTypes.INTERCEPT,
            code = self:createOperationCode(),
            status = OperationStatus.AVAILABLE,
            xp_reward = math.random(9,12)*100,
            target_zone_name = target_zone.name,
            operation_name = operations_name[math.random(#operations_name)],
            is_joint_op = true,
            joint_op_leader_id = nil,
            joint_op_leader_name = nil,
            joint_op_members = {},
            joint_op_join_code = nil,
            objectives = {
                {
                    description = "Intercept and destroy 2 enemy aircraft or helicopters",
                    completed = false,
                    kills = 0,
                    required_kills = Config.operations.intercept_required_kills or 2,
                    check = function(self, player_unit)
                        if self.kills >= self.required_kills then
                            return true
                        end
                        return false
                    end,
                    ---@param event table
                    onKill = function(self, event, player_unit, op)
                        -- Called by OperationManager when a kill event occurs
                        if not event.initiator or not event.target then return end

                        -- Check if killer is our assigned player
                        if event.initiator:getName() ~= player_unit:getName() then return end

                        -- Check if target is an aircraft or helicopter
                        local target = event.target
                        if not target.hasAttribute then return end
                        if not (target:hasAttribute("Planes") or target:hasAttribute("Helicopters")) then return end

                        -- Check if target is enemy
                        if target:getCoalition() == player_unit:getCoalition() then return end

                        -- Valid kill - broadcast count to all participants
                        self.kills = self.kills + 1
                        local remaining = self.required_kills - self.kills
                        local kill_msg
                        if remaining > 0 then
                            kill_msg = string.format(
                                "SPLASH ONE. Bandit down. %d of %d kills confirmed, %d remaining.",
                                self.kills, self.required_kills, remaining)
                        else
                            kill_msg = string.format(
                                "SPLASH ONE. All %d bandits destroyed, objectives met.",
                                self.required_kills)
                        end
                        trigger.action.outTextForUnit(op.assigned_player_id, kill_msg, 10)
                        trigger.action.outSoundForUnit(op.assigned_player_id, "chatter2.ogg")
                        if op.joint_op_members then
                            for member_id, _ in pairs(op.joint_op_members) do
                                trigger.action.outTextForUnit(member_id, kill_msg, 10)
                                trigger.action.outSoundForUnit(member_id, "chatter2.ogg")
                            end
                        end
                    end
                }
            }
        }
        return op
    end

    function OperationManager:createAIRDROPOperation(target_zone)
        local required_supplies = Config.operations.upgrade_required_supplies
        local supplies_per_crate = Config.ctld.supply_crate_supplies
        local required_crates = math.ceil(required_supplies / math.max(supplies_per_crate, 1))
        ---@type Operation
        local op = {
            type = OperationTypes.AIRDROP,
            code = self:createOperationCode(),
            status = OperationStatus.AVAILABLE,
            xp_reward = math.random(9,12)*100,
            target_zone_name = target_zone.name,
            operation_name = operations_name[math.random(#operations_name)],
            is_joint_op = false,
            joint_op_leader_id = nil,
            joint_op_leader_name = nil,
            joint_op_members = {},
            joint_op_join_code = nil,
            objectives = {
                {
                    description = "Successfully deliver supply crates (x"..required_crates..") to " .. target_zone.name .. " via air drop.",
                    completed = false,
                    check = function(self, player_unit)
                        local zone = ZoneHandler.getFromName(target_zone.name)
                        if not zone then return false end

                            local volume = {
                                id = world.VolumeType.SPHERE,
                                params = {
                                    point = zone.zone.point,
                                    radius = zone.zone.radius
                                }
                            }

                            local supply_crate_objs = {}
                            world.searchObjects({Object.Category.CARGO}, volume, function(obj)
                                if obj and obj:isExist() and obj.getVelocity and obj.getName and obj.getTypeName then
                                    -- Only supply crates count toward reinforcement upgrades.
                                    if ctld.isSupplyCrate(obj:getName()) then
                                        local vel = obj:getVelocity()
                                        local speed = math.sqrt(vel.x^2 + vel.y^2 + vel.z^2)
                                        if speed < 1 then
                                            table.insert(supply_crate_objs, obj)
                                        end
                                    end
                                end
                                return true
                            end)

                            if #supply_crate_objs >= required_crates then
                                MissionLogger:info("Airdrop objective completed! Supply crates in zone: "..#supply_crate_objs)

                                if zone.level < 4 then
                                    -- Consume the required supply crates for the upgrade.
                                    for i = 1, required_crates do
                                        local crate_obj = supply_crate_objs[i]
                                        if crate_obj and crate_obj:isExist() then
                                            crate_obj:destroy()
                                        end
                                    end

                                    zone.level = zone.level + 1
                                    UnitHandler.updateZoneUnits(zone)
                                    zone:drawF10()
                                    trigger.action.outSoundForCoalition(zone.side,"radio_beep.ogg")
                                    trigger.action.outTextForCoalition(zone.side, "SITREP: Successful chute deployment over " .. zone.name .. ". Airdrop supplies have been processed, upgrading the sector to operational tier " .. zone.level .. " / 4",10)
                                else
                                    trigger.action.outTextForUnit(player_unit:getID(), "AIRDROP: "..zone.name.." is already at tier 4/4.",10)
                                end

                                return true
                            end
                        return false
                    end
                }
            }
        }
        return op
    end

    ---@param target_zone ZoneHandler
    function OperationManager:createREINFORCEMENTOperation(target_zone)
        local required_supplies = Config.operations.upgrade_required_supplies
        local supplies_per_crate = Config.ctld.supply_crate_supplies
        local required_crates = math.ceil(required_supplies / math.max(supplies_per_crate, 1))

        ---@type Operation
        local op = {
            type = OperationTypes.REINFORCEMENT,
            code = self:createOperationCode(),
            status = OperationStatus.AVAILABLE,
            xp_reward = math.random(8,11)*100,
            target_zone_name = target_zone.name,
            operation_name = operations_name[math.random(#operations_name)],
            is_joint_op = false,
            joint_op_leader_id = nil,
            joint_op_leader_name = nil,
            joint_op_members = {},
            joint_op_join_code = nil,
            objectives = {
                {
                    description = "Unload x"..required_crates.. " supply crates at "..target_zone.name,
                    completed = false,
                    check = function(self_obj, player_unit)
                        if not player_unit or not player_unit:isExist() then return false end
                        if player_unit:inAir() then return false end

                        if not target_zone:isPointInsideZone(player_unit:getPoint()) then return false end

                        local objects = UnitHandler.findObjectsInZone(target_zone)
                        if #objects == 0 then return false end
                        ---@type Object[]
                        local supply_crates_in_zone = {}
                        for _,obj in pairs(objects) do
                            MissionLogger:info(obj:getName())
                            MissionLogger:info(ctld.isSupplyCrate(obj:getName()))
                            if obj:isExist() and ctld.isSupplyCrate(obj:getName()) then

                                local vel = obj:getVelocity()
                                local speed = math.sqrt(vel.x^2 + vel.y^2 + vel.z^2)
                                local point = obj:getPoint()

                                local speed_ok = speed < 1

                                MissionLogger:info(speed_ok)
                                if speed_ok then
                                    table.insert(supply_crates_in_zone,obj)
                                end

                            end
                        end

                        if #supply_crates_in_zone < required_crates then
                            return false
                        end

                        if target_zone.level < 4 then
                            -- Consume the required supply crates for the upgrade.
                            for i = 1, required_crates do
                                local crate_obj = supply_crates_in_zone[i]
                                if crate_obj and crate_obj:isExist() then
                                    crate_obj:destroy()
                                end
                            end

                            target_zone.level = target_zone.level + 1
                            UnitHandler.updateZoneUnits(target_zone)
                            target_zone:drawF10()
                            trigger.action.outTextForCoalition(target_zone.side,"SITREP: " .. target_zone.name .. " has reached operational tier " .. target_zone.level.." / 4", 10)
                            trigger.action.outSoundForCoalition(target_zone.side, "radio_beep.ogg")
                        else
                            trigger.action.outTextForUnit(player_unit:getID(), "REINFORCEMENT: "..target_zone.name.." is already at tier 4/4.", 10)
                        end

                        return true
                    end
                }
            }
        }
        return op
    end

    ---@param load_zone ZoneHandler
    ---@param target_zone ZoneHandler
    ---@return Operation|nil
    function OperationManager:createSTRATEGICAIRLIFTOperation(load_zone, target_zone)
        local manifest = self:buildStrategicAirliftManifest()
        if not manifest or #manifest == 0 then return nil end

        local hold_duration = Config.operations.strategic_airlift.stage_hold_duration

        ---@type Operation
        local op = {
            type = OperationTypes.STRATEGIC_AIRLIFT,
            code = self:createOperationCode(),
            status = OperationStatus.AVAILABLE,
            xp_reward = Config.operations.strategic_airlift.base_xp,
            load_zone_name = load_zone.name,
            target_zone_name = target_zone.name,
            operation_name = operations_name[math.random(#operations_name)],
            is_joint_op = false,
            joint_op_leader_id = nil,
            joint_op_leader_name = nil,
            joint_op_members = {},
            joint_op_join_code = nil,
            strategic_manifest = manifest,
            strategic_manifest_text = self:formatStrategicAirliftManifest(manifest),
            objectives = {
                {
                    description = string.format('Load manifest via CTLD at %s', load_zone.name),
                    completed = false,
                    check = function(self_obj, player_unit,active_user_operation)
                        if not player_unit or not player_unit:isExist() then return false end
                        if player_unit:inAir() then return false end
                        if mist.vec.mag(player_unit:getVelocity()) > 1 then return false end

                        if not active_user_operation then return false end
                        local load_zone_op = ZoneHandler.getFromName(active_user_operation.load_zone_name)
                        if not load_zone_op then return false end

                        if not load_zone_op:isPointInsideZone(player_unit:getPoint()) then return false end

                        local is_manifest_boarded = self:isStrategicAirliftManifestBoardedInZone(active_user_operation, load_zone_op)
                        if not is_manifest_boarded then return false end

                        trigger.action.outTextForUnit(player_unit:getID(), "Manifest loaded. Proceed to target area for unloading.", 10)
                        trigger.action.outSoundForUnit(player_unit:getID(), "radio_txrx.ogg")
                        return true
                    end
                },
                {
                    description = "Hold position on the ground, at the unloading area.",
                    completed = false,
                    start_time = nil,
                    check = function(self_obj, player_unit,active_user_operation)
                        if not player_unit or not player_unit:isExist() then
                            self_obj.start_time = nil
                            return false
                        end
                        if player_unit:inAir() then
                            self_obj.start_time = nil
                            return false
                        end
                        if mist.vec.mag(player_unit:getVelocity()) > 1 then
                            self_obj.start_time = nil
                            return false
                        end
                        if not active_user_operation then
                            self_obj.start_time = nil
                            return false
                        end

                        local zone = ZoneHandler.getFromName(active_user_operation.target_zone_name)
                        if not zone then
                            self_obj.start_time = nil
                            return false
                        end

                        if not zone:isPointInsideZone(player_unit:getPoint()) then
                            self_obj.start_time = nil
                            return false
                        end

                
                        if not self_obj.start_time then
                            self_obj.start_time = timer.getTime()
                            return false
                        end

                        return (timer.getTime() - self_obj.start_time) >= (hold_duration or 45)
                    end
                },
                {
                    description = string.format("Hold position on the ground at %s until the cargo is extracted.", target_zone.name),
                    completed = false,
                    check = function(self_obj, player_unit,user_operation)
                        if not player_unit or not player_unit:isExist() then return false end
                        if player_unit:inAir() then return false end

                        if mist.vec.mag(player_unit:getVelocity()) > 1 then return false end

                        if not user_operation then return false end

                        local unload_zone = ZoneHandler.getFromName(user_operation.target_zone_name)
                        if not unload_zone then return false end
                        if not unload_zone:isPointInsideZone(player_unit:getPoint()) then return false end

                        local is_manifest_boarded, _, delivered_objects = self:isStrategicAirliftManifestBoardedInZone(user_operation, unload_zone)
                        if not is_manifest_boarded then return false end

                        trigger.action.outTextForUnit(player_unit:getID(), "Strategic Airlift: Hold position. Ground crews are extracting the cargo...", 10)
                        trigger.action.outSoundForUnit(player_unit:getID(), "radio_txrx.ogg")

                        return true
                    end
                }
            }
        }

        return op
    end

    function OperationManager:createSEADOperation(target_zone)
        -- This is a simplified check. A real implementation would need to identify SR/TR units.
        ---@type Operation
        local op = {
            type = OperationTypes.SEAD,
            code = self:createOperationCode(),
            status = OperationStatus.AVAILABLE,
            xp_reward = math.random(11,14)*100,
            target_zone_name = target_zone.name,
            operation_name = operations_name[math.random(#operations_name)],
            is_joint_op = true,
            joint_op_leader_id = nil,
            joint_op_leader_name = nil,
            joint_op_members = {},
            joint_op_join_code = nil,
            objectives = {
                {
                    description = "Clear all SAM SR, SAM TR, IR Guided SAM and/or EWR components of SAM site situated near " .. target_zone.name,
                    completed = false,
                    check = function()
                        local zone = ZoneHandler.getFromName(target_zone.name)
                        if not zone then return false end
                        if #zone.linked_groups == 0 then return true end

                        if UnitHandler.checkIfZoneHasUnitWithAttributes(zone, Config.operations.attributes_for_SEAD_targeting) == false then
                            return true
                        end
                        return false
                    end
                }
            }
        }
        return op
    end

    function OperationManager:createDEADOperation(target_zone)
        ---@type Operation
        local op = {
            type = OperationTypes.DEAD,
            code = self:createOperationCode(),
            status = OperationStatus.AVAILABLE,
            xp_reward = math.random(12,15)*100,
            target_zone_name = target_zone.name,
            operation_name = operations_name[math.random(#operations_name)],
            is_joint_op = true,
            joint_op_leader_id = nil,
            joint_op_leader_name = nil,
            joint_op_members = {},
            joint_op_join_code = nil,
            objectives = {
                {
                    description = "Clear " .. target_zone.name.. " of all SAM and support units.",
                    completed = false,
                    check = function()
                        local zone = ZoneHandler.getFromName(target_zone.name)
                        if not zone then return false end
                        return zone.side == coalition.side.NEUTRAL
                    end
                }
            }
        }
        return op
    end

    function OperationManager:createStrikeOperation(target_zone, strike_type)
        local target_desc = ""
        local check_func = function () end
        if strike_type == "COMMS" then
            target_desc = "Communications tower"
            check_func = function()
                local zone = ZoneHandler.getFromName(target_zone.name)
                if not zone then return false end
                return not zone.comms_tower_intact
            end
        elseif strike_type == "LOGISTICS" then
            target_desc = "Ammunition depot"
            check_func = function()
                local zone = ZoneHandler.getFromName(target_zone.name)
                if not zone then return false end
                return not zone.ammo_depot_intact
            end
        elseif strike_type == "FARP" then
            target_desc = "FARP assets"
            check_func = function()
                local zone = ZoneHandler.getFromName(target_zone.name)
                if not zone then return false end
                return zone.linked_statics and #zone.linked_statics == 0
            end
        else
            target_desc = "Target"
            check_func = function()
                local zone = ZoneHandler.getFromName(target_zone.name)
                if not zone then return false end
                return zone.side == coalition.side.NEUTRAL
            end
        end

        ---@type Operation
        local op = {
            type = OperationTypes.STRIKE,
            strike_type = strike_type,
            code = self:createOperationCode(),
            status = OperationStatus.AVAILABLE,
            target_zone_name = target_zone.name,
            operation_name = operations_name[math.random(#operations_name)],
            is_joint_op = true,
            xp_reward = math.random(12,16)*100,
            joint_op_leader_id = nil,
            joint_op_leader_name = nil,
            joint_op_members = {},
            joint_op_join_code = nil,
            objectives = {
                {
                    description = "Destroy the " .. target_desc .. " at " .. target_zone.name,
                    completed = false,
                    check = check_func
                }
            }
        }
        return op
    end

    function OperationManager:createRunwayBombingOperation(target_zone)
        ---@type Operation
        local op = {
            type = OperationTypes.RUNWAY_BOMBING,
            code = self:createOperationCode(),
            status = OperationStatus.AVAILABLE,
            target_zone_name = target_zone.name,
            operation_name = operations_name[math.random(#operations_name)],
            is_joint_op = true,
            xp_reward = math.random(18,22)*100,
            joint_op_leader_id = nil,
            joint_op_leader_name = nil,
            joint_op_members = {},
            joint_op_join_code = nil,
            objectives = {
                {
                    description = "Render the runway at " .. target_zone.name .. " inoperable: release over the runway in a low-level high-speed pass, or hit it with guided bombs",
                    completed = false,
                    check = function()
                        local zone = ZoneHandler.getFromName(target_zone.name)
                        if not zone then return false end
                        return zone:isRunwayDisabled()
                    end
                }
            }
        }
        return op
    end

    function OperationManager:createCAPOperation(target_zone)
        ---@type Operation
        local op = {
            type = OperationTypes.CAP,
            code = self:createOperationCode(),
            status = OperationStatus.AVAILABLE,
            xp_reward = math.random(5,7)*100,
            target_zone_name = target_zone.name,
            operation_name = operations_name[math.random(#operations_name)],
            is_joint_op = false,
            joint_op_leader_id = nil,
            joint_op_leader_name = nil,
            joint_op_members = {},
            joint_op_join_code = nil,
            objectives = {
                {
                    description = "Patrol the airspace above " .. target_zone.name .. " for 5 minutes.",
                    completed = false,
                    start_time = nil,
                    duration = Config.operations.cap_duration,
                    radius = Config.operations.cap_max_radius_from_zone,
                    check = function(self, player_unit)
                        local player_pos = player_unit:getPoint()
                        local zone = ZoneHandler.getFromName(target_zone.name)
                        if not zone then return false end

                        if not self.start_time then

                            if mist.utils.get2DDist(zone.zone.point,player_pos) <= self.radius then
                                self.start_time = timer.getTime()
                            end

                        else

                            if player_unit.inAir and not player_unit:inAir() then return false end

                            if mist.utils.get2DDist(zone.zone.point,player_pos) > self.radius then
                                trigger.action.outTextForUnit(player_unit:getID(), "CAP timer reset, stay near: "..zone.name, 10)
                                self.start_time = nil
                                return false
                            end

                            if timer.getTime() - self.start_time < self.duration then
                                trigger.action.outTextForUnit(player_unit:getID(), "CAP in progress: "..math.floor(((timer.getTime() - self.start_time)/self.duration)*100).."%", 10)
                                return false
                            end

                            if timer.getTime() - self.start_time >= self.duration then
                                return true
                            end
                        end
                        return false
                    end
                }
            }
        }
        return op
    end

    function OperationManager:createDEEPRECONOperation(target_zone)
      ---@type Operation
        local op = {
            type = OperationTypes.DEEP_RECON,
            code = self:createOperationCode(),
            status = OperationStatus.AVAILABLE,
            xp_reward = math.random(15,18)*100,
            target_zone_name = target_zone.name,
            operation_name = operations_name[math.random(#operations_name)],
            is_joint_op = false,
            joint_op_leader_id = nil,
            joint_op_leader_name = nil,
            joint_op_members = {},
            joint_op_join_code = nil,
            objectives = {
                {
                    description = "Conduct aerial reconnaissance deep inside enemy territory near given coordinates",
                    completed = false,
                    start_time = nil,
                    duration = Config.operations.recon_duration,
                    radius = Config.operations.recon_distance_from_zone,
                    check = function(self, player_unit)

                        local player_pos = player_unit:getPoint()
                        local zone = ZoneHandler.getFromName(target_zone.name)
                        if not zone or not player_pos or not player_unit.getCoalition then return false end

                        if not self.start_time then
                            if mist.utils.get2DDist(zone.zone.point,player_pos) <= self.radius then

                                self.start_time = timer.getTime()
                            end

                        else
                            if mist.utils.get2DDist(zone.zone.point,player_pos) > self.radius then
                                trigger.action.outTextForUnit(player_unit:getID(), "Recon aerial imagery lost, remain near given coordinates",3)
                                self.start_time = nil
                                return false
                            end

                            -- check for line of sight
                            if not land.isVisible(player_pos, target_zone.zone.point) then
                                trigger.action.outTextForUnit(player_unit:getID(),"Recon aerial imagery lost, maintain line of sight to target area", 5)
                                self.start_time = nil
                                return false
                            end

                            if timer.getTime() - self.start_time < self.duration then
                                trigger.action.outTextForUnit(player_unit:getID(), "Recon aerial imagery in progress: "..math.floor(((timer.getTime() - self.start_time)/self.duration)*100).."%", 5)
                                return false
                            end

                            if timer.getTime() - self.start_time >= self.duration then
                                local player_coalition = player_unit:getCoalition()
                                if player_coalition == coalition.side.BLUE and not utils.tableContains(stats.blue_discovered_zones,zone.name) then
                                    table.insert(stats.blue_discovered_zones,zone.name)

                                    zone:drawF10()
                                    CommandHandler.requestMenuRefresh(player_coalition)
                                    trigger.action.outTextForCoalition(player_coalition, "Recon aerial imagery concluded, found targets near "..zone.name,15)
                                elseif player_coalition == coalition.side.RED and not utils.tableContains(stats.red_discovered_zones,zone.name) then
                                    table.insert(stats.red_discovered_zones,zone.name)

                                    zone:drawF10()
                                    CommandHandler.requestMenuRefresh(player_coalition)
                                    trigger.action.outTextForCoalition(player_coalition, "Recon aerial imagery concluded, found targets near "..zone.name,15)
                                end


                                return true
                            end
                        end

                        return false
                    end
                }
            }
        }
        return op
    end

    function OperationManager:createRECONOperation(target_zone)
        ---@type Operation
        local op = {
            type = OperationTypes.RECON,
            code = self:createOperationCode(),
            status = OperationStatus.AVAILABLE,
            xp_reward = math.random(7,9)*100,
            target_zone_name = target_zone.name,
            operation_name = operations_name[math.random(#operations_name)],
            is_joint_op = false,
            joint_op_leader_id = nil,
            joint_op_leader_name = nil,
            joint_op_members = {},
            joint_op_join_code = nil,
            objectives = {
                {
                    description = "Conduct aerial reconnaissance near given coordinates",
                    completed = false,
                    start_time = nil,
                    duration = Config.operations.recon_duration,
                    radius = Config.operations.recon_distance_from_zone,
                    check = function(self, player_unit)

                        local player_pos = player_unit:getPoint()
                        local zone = ZoneHandler.getFromName(target_zone.name)
                        if not zone or not player_pos or not player_unit.getCoalition then return false end

                        if not self.start_time then
                            if mist.utils.get2DDist(zone.zone.point,player_pos) <= self.radius then

                                self.start_time = timer.getTime()
                            end

                        else

                            local lat, lon = coord.LOtoLL(target_zone.zone.point)
                            local mgrs = coord.LLtoMGRS(lat, lon)
                    
                            local outtxt = ""
                            outtxt = outtxt .. string.format("\n\n%s\n%s\nMGRS: %s", 
                            mist.tostringLL(lat, lon, 1), mist.tostringLL(lat, lon, 1, true), mist.tostringMGRS(mgrs, 3))

                            if mist.utils.get2DDist(zone.zone.point,player_pos) > self.radius then
                                trigger.action.outTextForUnit(player_unit:getID(), "Recon aerial imagery lost, remain near given coordinates",3)
                                self.start_time = nil
                                return false
                            end

                            -- check for line of sight
                            -- if not land.isVisible(player_pos, target_zone.zone.point) then
                            --     trigger.action.outTextForUnit(player_unit:getID(),"Recon aerial imagery lost, maintain line of sight to target area", 5)
                            --     self.start_time = nil
                            --     return false
                            -- end

                            if timer.getTime() - self.start_time < self.duration then
                                trigger.action.outTextForUnit(player_unit:getID(), "Recon aerial imagery in progress: "..math.floor(((timer.getTime() - self.start_time)/self.duration)*100).."%", 5)
                                return false
                            end

                            if timer.getTime() - self.start_time >= self.duration then
                                local player_coalition = player_unit:getCoalition()
                                if player_coalition == coalition.side.BLUE and not utils.tableContains(stats.blue_discovered_zones,zone.name) then
                                    table.insert(stats.blue_discovered_zones,zone.name)

                                    zone:drawF10()
                                    CommandHandler.requestMenuRefresh(player_coalition)
                                    trigger.action.outTextForCoalition(player_coalition, "Recon aerial imagery concluded, found targets near "..zone.name,15)
                                elseif player_coalition == coalition.side.RED and not utils.tableContains(stats.red_discovered_zones,zone.name) then
                                    table.insert(stats.red_discovered_zones,zone.name)

                                    zone:drawF10()
                                    CommandHandler.requestMenuRefresh(player_coalition)
                                    trigger.action.outTextForCoalition(player_coalition, "Recon aerial imagery concluded, found targets near "..zone.name,15)
                                end


                                return true
                            end
                        end

                        return false
                    end
                }
            }
        }
        return op
    end

    ---@param task_type string
    ---@return boolean
    function OperationManager:isEscortableTaskType(task_type)
        local escort_config = Config.operations.escort
        if not escort_config or not escort_config.enabled then return false end
        return utils.tableContains(escort_config.allowed_task_types or {}, task_type)
    end

    ---@return table[]
    local function buildEscortObjectives()
        return {
            {
                description = "Protect the escorted flight until it lands at a friendly airbase with every aircraft intact.",
                completed = false,
                -- Success is recorded by the LAND event (onEscortEvent): AI flights
                -- are despawned shortly after landing, so it cannot be polled.
                check = function(_, _, op)
                    return op.escort_landed == true
                end
            }
        }
    end

    ---@param flight PlannedFlight
    ---@return Operation
    function OperationManager:createESCORTOperationForFlight(flight)
        local escort_config = Config.operations.escort
        local destination = flight.to_zone or flight.from_zone
        ---@type Operation
        local op = {
            type = OperationTypes.ESCORT,
            code = self:createOperationCode(),
            status = OperationStatus.AVAILABLE,
            xp_reward = math.random(escort_config.min_xp or 10, escort_config.max_xp or 14) * 100,
            target_zone_name = "Escort Flight",
            operation_name = operations_name[math.random(#operations_name)],
            escort_label = "Escort - " .. flight.ai_task_type,
            is_joint_op = true,
            joint_op_leader_id = nil,
            joint_op_leader_name = nil,
            joint_op_members = {},
            joint_op_join_code = nil,
            escort_source = "AI",
            escort_task_type = flight.ai_task_type,
            planned_flight_id = flight.id,
            launch_abs_time = flight.launch_abs_time,
            escort_departure_name = flight.departure_zone and flight.departure_zone.name or nil,
            escort_destination_name = destination and destination.name or nil,
            escort_aircraft_type = flight.aircraft_type,
            escort_aircraft_count = flight.aircraft_count,
            objectives = buildEscortObjectives(),
        }
        return op
    end

    ---Player names flying an operation (leader first, then joint members).
    ---@param op Operation
    ---@return string[] unit_names, string[] player_names
    function OperationManager:getOperationPlayerUnits(op)
        local unit_names, player_names = {}, {}
        local function add(unit_name)
            local unit = unit_name and Unit.getByName(unit_name)
            if unit and unit:isExist() then
                table.insert(unit_names, unit_name)
                table.insert(player_names, unit:getPlayerName() or unit_name)
            end
        end
        add(op.assigned_unit_name)
        for _, member_unit_name in pairs(op.joint_op_members or {}) do
            add(member_unit_name)
        end
        return unit_names, player_names
    end

    ---@param escorted_op Operation
    ---@return Operation|nil
    function OperationManager:createESCORTOperationForPlayers(escorted_op)
        local unit_names, player_names = self:getOperationPlayerUnits(escorted_op)
        if #unit_names == 0 then return nil end
        local lead = Unit.getByName(unit_names[1])
        local escort_config = Config.operations.escort
        local destination = ZoneHandler.getFromName(escorted_op.target_zone_name)
        ---@type Operation
        local op = {
            type = OperationTypes.ESCORT,
            code = self:createOperationCode(),
            status = OperationStatus.AVAILABLE,
            xp_reward = math.random(escort_config.min_xp or 10, escort_config.max_xp or 14) * 100,
            target_zone_name = "Escort Flight",
            operation_name = operations_name[math.random(#operations_name)],
            escort_label = "Escort - " .. table.concat(player_names, "; "),
            is_joint_op = true,
            joint_op_leader_id = nil,
            joint_op_leader_name = nil,
            joint_op_members = {},
            joint_op_join_code = nil,
            escort_source = "PLAYER",
            escort_task_type = escorted_op.type,
            escorted_op_code = escorted_op.code,
            escort_departure_name = nil,
            escort_destination_name = destination and destination.name or nil,
            escort_aircraft_type = lead and lead:getTypeName() or nil,
            escort_aircraft_count = #unit_names,
            objectives = buildEscortObjectives(),
        }
        return op
    end

    ---@param code number
    ---@return Operation|nil
    function OperationManager:findActiveOperationByCode(code)
        for _, op in ipairs(self.active_operations) do
            if op.code == code then return op end
        end
        return nil
    end

    ---@param flight PlannedFlight
    ---@return boolean
    function OperationManager:flightHasLiveEscort(flight)
        if not flight.escort_code then return false end
        local op = self:findActiveOperationByCode(flight.escort_code)
        return op ~= nil and op.type == OperationTypes.ESCORT and op.planned_flight_id == flight.id
    end

    ---Is the escorted flight/operation of an offered escort still there?
    ---@param op Operation
    ---@param for_accept boolean|nil skip the min lead time (the offer was already shown)
    ---@return boolean
    function OperationManager:isEscortOfferValid(op, for_accept)
        if op.escort_source == "AI" then
            local flight = AICommander:findPlannedFlight(self.side, op.planned_flight_id)
            if not flight or self:flightHasLiveEscort(flight) then return false end
            local time_to_launch = flight.launch_time - timer.getTime()
            if for_accept then return time_to_launch > 0 end
            return time_to_launch >= (Config.operations.escort.min_lead_time or 0)
        end

        local escorted_op = op.escorted_op_code and self:findActiveOperationByCode(op.escorted_op_code)
        if not escorted_op or escorted_op.type == OperationTypes.ESCORT
        or escorted_op.status ~= OperationStatus.ACTIVE then
            return false
        end
        local unit_names, player_names = self:getOperationPlayerUnits(escorted_op)
        if #unit_names == 0 then return false end
        -- Joint members may have joined since the offer was made
        op.escort_label = "Escort - " .. table.concat(player_names, "; ")
        op.escort_aircraft_count = #unit_names
        return true
    end

    ---Keep the escort offers in line with the dispatcher queue and active player ops.
    function OperationManager:syncEscortOperations()
        for i = #self.available_operations, 1, -1 do
            local op = self.available_operations[i]
            if op.type == OperationTypes.ESCORT and not self:isEscortOfferValid(op) then
                table.remove(self.available_operations, i)
            end
        end

        local escort_config = Config.operations.escort
        if not escort_config or not escort_config.enabled then return end

        local offered = {}
        for _, op in ipairs(self.available_operations) do
            if op.type == OperationTypes.ESCORT then offered[escortKey(op)] = true end
        end
        for _, op in ipairs(self.active_operations) do
            if op.type == OperationTypes.ESCORT then offered[escortKey(op)] = true end
        end

        local now = timer.getTime()
        for _, flight in ipairs(AICommander:getPlannedFlights(self.side)) do
            if not offered["AI:" .. tostring(flight.id)]
            and not self:flightHasLiveEscort(flight)
            and self:isEscortableTaskType(flight.ai_task_type)
            and flight.launch_time - now >= (escort_config.min_lead_time or 0) then
                table.insert(self.available_operations, self:createESCORTOperationForFlight(flight))
            end
        end

        for _, active_op in ipairs(self.active_operations) do
            if active_op.type ~= OperationTypes.ESCORT
            and active_op.status == OperationStatus.ACTIVE
            and not offered["PLAYER:" .. tostring(active_op.code)]
            and self:isEscortableTaskType(active_op.type) then
                local op = self:createESCORTOperationForPlayers(active_op)
                if op then
                    table.insert(self.available_operations, op)
                end
            end
        end
    end

    ---@param op Operation
    ---@return string
    function OperationManager:formatEscortBriefing(op)
        local lines = { briefRow("Flight", string.format("%s      %dx",
            op.escort_aircraft_type or "aircraft", op.escort_aircraft_count or 1)) }
        if op.escort_source == "AI" and op.launch_abs_time then
            table.insert(lines, briefRow("Launch", formatClock(op.launch_abs_time)))
            table.insert(lines, briefRow("Route", string.format("%s to and from %s",
                op.escort_destination_name or "unknown", op.escort_departure_name or "nearest airbase")))
        elseif op.escort_destination_name then
            table.insert(lines, briefRow("Destination", op.escort_destination_name))
        end
        return table.concat(lines, "\n")
    end

    ---Bearing / range / altitude from a participant to the escorted lead.
    ---@param op Operation
    ---@param unit Unit participant
    ---@return string
    function OperationManager:formatEscortStatus(op, unit)
        local lead = self:getEscortedLead(op)
        if not lead then
            if op.escort_source == "AI" and not op.escort_launched then
                return "Awaiting launch"
            end
            return "No contact"
        end

        local lead_pos = lead:getPoint()
        local own_pos = unit:getPoint()
        ---@diagnostic disable-next-line: deprecated
        local bearing = math.deg(math.atan2(lead_pos.z - own_pos.z, lead_pos.x - own_pos.x)) % 360
        local range_nm = mist.utils.metersToNM(mist.utils.get2DDist(own_pos, lead_pos))

        local alt_txt = "ALT ON GROUND"
        if lead:inAir() then
            local alt_ft = math.floor(mist.utils.metersToFeet(lead_pos.y) / 100 + 0.5) * 100
            alt_txt = string.format("ALT %d ft", alt_ft)
        end
        return string.format("Lead BRG %03d / %.1f NM / %s", math.floor(bearing + 0.5) % 360, range_nm, alt_txt)
    end

    ---Accepting an escort: hook it to the queued flight, or start tracking the players.
    ---@param op Operation
    function OperationManager:activateEscort(op)
        if op.escort_source == "AI" then
            local flight = AICommander:findPlannedFlight(self.side, op.planned_flight_id)
            if not flight then
                self:failEscortOperation(op, "the escorted flight is no longer planned")
                return
            end
            flight.escort_code = op.code
            -- Launch from the base given in the briefing
            flight.pin_departure = true
            -- The escort op owns the flight's single callback slot
            flight.on_launched = function(f)
                self:onEscortedFlightLaunched(op, f)
            end
            flight.on_cancelled = function(_, reason)
                self:failEscortOperation(op, "escorted flight cancelled (" .. tostring(reason) .. ")")
            end
            return
        end

        local escorted_op = self:findActiveOperationByCode(op.escorted_op_code)
        op.escorted_unit_names = escorted_op and self:getOperationPlayerUnits(escorted_op) or {}
        if #op.escorted_unit_names == 0 then
            self:failEscortOperation(op, "escorted pilots no longer flying")
            return
        end
        op.escort_launched = true
        for _, unit_name in ipairs(op.escorted_unit_names) do
            local unit = Unit.getByName(unit_name)
            if unit and unit:isExist() and unit:inAir() then
                op.escort_airborne = true
            end
        end
        self:startEscortTracker(op)
    end

    ---@param op Operation
    ---@param flight PlannedFlight
    function OperationManager:onEscortedFlightLaunched(op, flight)
        if not self:isOperationActive(op) then
            self:releaseEscortFlight(op, flight)
            return
        end

        op.escort_launched = true
        op.escorted_group_name = flight.group_name
        op.escorted_unit_names = {}
        local group = flight.group_name and Group.getByName(flight.group_name)
        if group and group:isExist() then
            for _, unit in ipairs(group:getUnits() or {}) do
                table.insert(op.escorted_unit_names, unit:getName())
            end
        end
        if #op.escorted_unit_names == 0 then
            self:failEscortOperation(op, "escorted flight could not be tracked")
            return
        end

        local lead = Unit.getByName(op.escorted_unit_names[1])
        op.escort_aircraft_count = #op.escorted_unit_names
        op.escort_aircraft_type = (lead and lead:getTypeName()) or op.escort_aircraft_type
        if flight.departure_zone and flight.pin_departure then
            op.escort_departure_name = flight.departure_zone.name
        end

        self:notifyParticipants(op, string.format("%s: %s is starting up at %s",
            op.operation_name, escortFlightLabel(op), op.escort_departure_name or "its airbase"), 15, "radio_txrx.ogg")
        self:startEscortTracker(op)
    end

    ---Detach the escort from its queued flight so the flight launches normally.
    ---@param op Operation
    ---@param flight PlannedFlight|nil
    function OperationManager:releaseEscortFlight(op, flight)
        if op.escort_source ~= "AI" then return end
        flight = flight or AICommander:findPlannedFlight(self.side, op.planned_flight_id)
        if not flight or flight.escort_code ~= op.code then return end
        flight.escort_code = nil
        flight.pin_departure = false
        flight.on_launched = nil
        flight.on_cancelled = nil
    end

    ---@param op Operation
    ---@param reason string
    function OperationManager:failEscortOperation(op, reason)
        if not self:isOperationActive(op) then return end
        op.status = OperationStatus.FAILED
        self:announceOperationResult(op, false, reason)
        self:forEachParticipant(op, function(unit_id)
            trigger.action.outSoundForUnit(unit_id, "chatter3.ogg")
        end)
        self:releaseEscortFlight(op)
        self:removeOperationMarker(op)
        for i = #self.active_operations, 1, -1 do
            if self.active_operations[i] == op then
                table.remove(self.active_operations, i)
            end
        end
        MissionLogger:info(string.format("[ESCORT] %s (%s) failed: %s", op.operation_name, op.escort_label or "?", reason))
    end

    ---Reports bearing/range/altitude to every escort every tracker_interval seconds.
    ---@param op Operation
    function OperationManager:startEscortTracker(op)
        local interval = Config.operations.escort.tracker_interval or 30
        timer.scheduleFunction(function(_, time)
            if MISSION_ENDED == true then return nil end
            if op.escort_landed or not self:isOperationActive(op) then return nil end
            self:escortTrackerTick(op)
            if op.escort_landed or not self:isOperationActive(op) then return nil end
            return time + interval
        end, nil, timer.getTime() + 1)
    end

    ---@param op Operation
    function OperationManager:escortTrackerTick(op)
        local alive = 0
        for _, unit_name in ipairs(op.escorted_unit_names or {}) do
            local unit = Unit.getByName(unit_name)
            if unit and unit:isExist() then
                alive = alive + 1
                if unit:inAir() then op.escort_airborne = true end
            end
        end
        -- A unit that vanished without a death event (despawned, stuck-on-ramp
        -- replacement, ...) cannot be protected anymore.
        if alive < #(op.escorted_unit_names or {}) then
            self:failEscortOperation(op, "contact lost with escorted flight")
            return
        end

        self:forEachParticipant(op, function(unit_id, unit)
            trigger.action.outTextForUnit(unit_id, op.operation_name .. "\n" .. briefRow("SITUATION", self:formatEscortStatus(op, unit)), 10)
        end)
    end

    ---@param place Airbase|nil
    ---@return boolean
    function OperationManager:isFriendlyBase(place)
        if not place or not place.getCoalition then return false end
        return place:getCoalition() == self.side
    end

    ---@param op Operation
    ---@return boolean
    local function allEscortedAlive(op)
        for _, unit_name in ipairs(op.escorted_unit_names or {}) do
            local unit = Unit.getByName(unit_name)
            if not unit or not unit:isExist() or unit:getLife() < 1 then return false end
        end
        return true
    end

    -- Built by loop so an event id missing from an older DCS build is skipped, not a nil key.
    local escort_loss_events = {}
    for _, event_name in ipairs({"S_EVENT_DEAD", "S_EVENT_CRASH", "S_EVENT_EJECTION", "S_EVENT_PILOT_DEAD", "S_EVENT_UNIT_LOST"}) do
        if world.event[event_name] then
            escort_loss_events[world.event[event_name]] = true
        end
    end

    ---Success/failure of escort ops, driven by events on the escorted units.
    ---@param event table
    function OperationManager:onEscortEvent(event)
        local id = event.id
        if not (escort_loss_events[id] or id == world.event.S_EVENT_LAND
        or id == world.event.S_EVENT_TAKEOFF or id == world.event.S_EVENT_PLAYER_LEAVE_UNIT) then
            return
        end
        if not event.initiator or not event.initiator.getName then return end
        local unit_name = event.initiator.unit_name or event.initiator:getName()
        if not unit_name then return end

        local completed = false
        for i = #self.active_operations, 1, -1 do
            local op = self.active_operations[i]
            if op and op.type == OperationTypes.ESCORT and not op.escort_landed
            and utils.tableContains(op.escorted_unit_names or {}, unit_name) then
                if id == world.event.S_EVENT_TAKEOFF then
                    op.escort_airborne = true
                elseif id == world.event.S_EVENT_LAND then
                    if op.escort_airborne and self:isFriendlyBase(event.place) and allEscortedAlive(op) then
                        op.escort_landed = true
                        completed = true
                        local base_name = event.place.getName and event.place:getName() or "a friendly base"
                        MissionLogger:info(string.format("[ESCORT] %s (%s) escorted flight landed at %s", op.operation_name, op.escort_label or "?", base_name))
                    end
                elseif id == world.event.S_EVENT_PLAYER_LEAVE_UNIT then
                    self:failEscortOperation(op, "escorted pilot left the aircraft")
                else
                    self:failEscortOperation(op, "escorted aircraft lost")
                end
            end
        end

        -- Rewards are handed out by the regular objective check
        if completed then
            self:checkObjectives()
        end
    end

    ---@param unit Unit
    ---@param show_joint_op_only boolean|nil -- If true, only show operations that support joint operations
    function OperationManager:showAvailableOperations(unit, show_joint_op_only)
        if not unit or not unit:isExist() or not unit.getPlayerName or not unit.hasAttribute then return end

        self:generateOperations()
        -- Not behind the generation cooldown: escort offers follow the dispatcher queue
        self:syncEscortOperations()

        ---@type Operation[]
        local unit_supported_operations = {}
        local unit_type = unit:getTypeName()
        local unit_id = unit:getID()

        -- Sort by distance from the requesting player, so each pilot is offered the front
        -- they are actually on
        local anchor = self:getOperationAnchor(unit)
        local sort_distance = {}
        local ordered_ops = {}
        for _, op in ipairs(self.available_operations) do
            local point
            if op.type == OperationTypes.ESCORT or op.type == OperationTypes.HELO_ESCORT then
                point = self:getOperationTargetPoint(op)
            else
                local zone = ZoneHandler.getFromName(op.target_zone_name)
                point = zone and zone.zone and zone.zone.point
            end
            sort_distance[op] = point and mist.utils.get2DDist(anchor, point) or math.huge
            table.insert(ordered_ops, op)
        end
        table.sort(ordered_ops, function(a, b)
            return sort_distance[a] < sort_distance[b]
        end)

        -- Filter operations based on aircraft_filter configuration
        for _, op in ipairs(ordered_ops) do
            local is_allowed = true

            -- Do not offer pilots an escort of their own operation
            if op.type == OperationTypes.ESCORT and op.escorted_op_code then
                local escorted_op = self:findActiveOperationByCode(op.escorted_op_code)
                if escorted_op and (escorted_op.assigned_player_id == unit_id
                or (escorted_op.joint_op_members and escorted_op.joint_op_members[unit_id])) then
                    is_allowed = false
                end
            end

            -- Check if there's a filter for this operation type, if not allow it
            if Config.operations.aircraft_filter and Config.operations.aircraft_filter[op.type] then
                -- Filter exists for this operation type, check if unit type is in the list
                is_allowed = false
                for _, allowed_type in ipairs(Config.operations.aircraft_filter[op.type]) do
                    if unit_type == allowed_type then
                        is_allowed = true
                        break
                    end
                end
            end
            -- If no filter exists for this operation type, all aircraft are allowed (is_allowed remains true)

            -- Convoy escort stays helicopter only, even with an older config lacking its filter
            if op.type == OperationTypes.HELO_ESCORT and not unit:hasAttribute("Helicopters") then
                is_allowed = false
            end

            if is_allowed then
                table.insert(unit_supported_operations, op)
            end
        end
        

        local outtext = "Available Operations"
        if #unit_supported_operations == 0 then
            outtext = "No operations available at this time."
        end
        

        local operation_types_displayed = {}
        local operations_displayed = 0
        for _, op in ipairs(unit_supported_operations) do
            if operations_displayed >= 8 then
                break
            end

            local display_key = (op.type == OperationTypes.ESCORT) and (op.escort_label or op.operation_name) or op.type
            if show_joint_op_only and not op.is_joint_op then
                -- Skip non-joint operations if filtering for joint ops only
            elseif not utils.tableContains(operation_types_displayed, display_key) then
                if op.type == OperationTypes.ESCORT then
                    local subject = (op.escort_label and op.escort_label:match("^Escort %- (.+)$"))
                        or op.escort_task_type or "flight"
                    outtext = outtext .. "\n\n " .. (op.escort_label or "Escort")
                    outtext = outtext .. "\n - Escort " .. subject
                        .. " until it lands at a friendly airbase with every aircraft intact."
                else
                    local tgt_zone = op.target_zone_name
                    if op.type == OperationTypes.RECON or op.type == OperationTypes.DEEP_RECON then
                        tgt_zone = "Undiscovered Location"
                    elseif op.type == OperationTypes.CSAR then
                        tgt_zone = "Emergency Rescue"
                    elseif op.type == OperationTypes.HELO_ESCORT then
                        tgt_zone = string.format("%s to %s", op.convoy_source_name or "?", op.convoy_destination_name or "?")
                    end
                    outtext = outtext .. string.format("\n\n %s - %s", op.type, tgt_zone)
                    for _, obj in ipairs(op.objectives) do
                        outtext = outtext .. "\n - " .. obj.description
                    end
                end

                outtext = outtext .. "\n Reward: " .. (op.xp_reward or 500) .. " XP"
                outtext = outtext .. "\n Operation code: " .. op.code
                operations_displayed = operations_displayed + 1
                table.insert(operation_types_displayed, display_key)
            end
        end
        trigger.action.outTextForUnit(unit_id, outtext, 30)
        trigger.action.outSoundForUnit(unit_id,"radio_txrx.ogg")
    end

    ---@param unit Unit
    function OperationManager:cancelOperation(unit)
        if not unit then return end
        if not unit.getPlayerName then return end
        local unit_id = unit:getID()

        for i, active_op in ipairs(self.active_operations) do
            if active_op.assigned_player_id == unit:getID() then
                -- Leader is cancelling - notify all joint op members if applicable
                if active_op.is_joint_op and active_op.joint_op_members then
                    for member_id, _ in pairs(active_op.joint_op_members) do
                        trigger.action.outTextForUnit(member_id, "Operation " .. active_op.operation_name .. " has been cancelled by the leader.", 10)
                        trigger.action.outSoundForUnit(member_id, "chatter3.ogg")
                    end
                end

                if active_op.type == OperationTypes.STRATEGIC_AIRLIFT then
                    self:cancelStrategicAirliftOperation(active_op, true)
                elseif active_op.type == OperationTypes.ESCORT then
                    self:releaseEscortFlight(active_op)
                elseif active_op.operation_id then
                    ctld.clearOperationContextForOperation(active_op.operation_id)
                end

                self:removeOperationMarker(active_op)
                table.remove(self.active_operations, i)
                self:applyLeaveTimeout(unit)
                trigger.action.outSoundForUnit(unit_id,"chatter3.ogg")
                trigger.action.outTextForUnit(unit_id, "Operation " .. active_op.operation_name .. " cancelled.", 10)
                return
            end
            
            -- Check if this player is a joint op member
            if active_op.is_joint_op and active_op.joint_op_members and active_op.joint_op_members[unit_id] then
                self:leaveJointOperation(unit, active_op)
                return
            end
        end

        trigger.action.outTextForUnit(unit_id, "You have no active operation to cancel.", 10)
        trigger.action.outSoundForUnit(unit_id,"radio_txrx.ogg")
    end

    ---@param unit Unit
    ---@param join_code number
    function OperationManager:joinJointOperation(unit, join_code)
        if not unit or not unit.getPlayerName then return end
        local unit_id = unit:getID()

        -- Block players who recently left an operation
        if self:checkLeaveTimeout(unit) then return end

        -- Check if player already has an active operation
        for _, active_op in ipairs(self.active_operations) do
            if active_op.assigned_player_id == unit_id or 
               (active_op.joint_op_members and active_op.joint_op_members[unit_id]) then
                trigger.action.outTextForUnit(unit_id, "An operation is already active.", 10)
                trigger.action.outSoundForUnit(unit_id,"radio_txrx.ogg")
                return
            end
        end
        
        -- Find the operation with matching join code
        local target_op = nil
        for _, active_op in ipairs(self.active_operations) do
            if active_op.is_joint_op and active_op.joint_op_join_code == join_code then
                target_op = active_op
                break
            end
        end
        
        if not target_op then
            trigger.action.outTextForUnit(unit_id, "Invalid joint operation join code.", 10)
            trigger.action.outSoundForUnit(unit_id,"radio_txrx.ogg")
            return
        end
        
        -- Check if operation is still active (not completed/failed)
        if target_op.status ~= OperationStatus.ACTIVE then
            trigger.action.outTextForUnit(unit_id, "Operation is no longer active.", 10)
            trigger.action.outSoundForUnit(unit_id,"radio_txrx.ogg")
            return
        end
        
        -- Verify leader still exists
        local leader_unit = Unit.getByName(target_op.assigned_unit_name)
        if not leader_unit or not leader_unit:isExist() then
            trigger.action.outTextForUnit(unit_id, "Operation leader is no longer available.", 10)
            trigger.action.outSoundForUnit(unit_id,"radio_txrx.ogg")
            return
        end
        
        -- Check max joint operation members
        local current_members = 1 -- leader
        if target_op.joint_op_members then
            for _ in pairs(target_op.joint_op_members) do
                current_members = current_members + 1
            end
        end
        
        local max_members = Config.operations.joint_op_max_members or 4
        if current_members >= max_members then
            trigger.action.outTextForUnit(unit_id, "Joint operation is at maximum operating capacity.", 10)
            trigger.action.outSoundForUnit(unit_id,"radio_txrx.ogg")
            return
        end
        
        -- Add player to joint operation members
        if not target_op.joint_op_members then
            target_op.joint_op_members = {}
        end
        target_op.joint_op_members[unit_id] = unit:getName()
        
        -- Notify all participants
        local join_msg = string.format("%s has joined Operation %s", unit:getPlayerName(), target_op.operation_name)
        trigger.action.outTextForUnit(target_op.assigned_player_id, join_msg, 10)
        trigger.action.outSoundForUnit(target_op.assigned_player_id, "radio_txrx.ogg")
        for member_id, _ in pairs(target_op.joint_op_members) do
            if member_id ~= unit_id then
                trigger.action.outTextForUnit(member_id, join_msg, 10)
                trigger.action.outSoundForUnit(member_id, "radio_txrx.ogg")
            end
        end
        
        trigger.action.outSoundForUnit(unit_id,"chatter1.ogg")
        self:showActiveOperation(unit)
    end
    
    ---@param unit Unit
    ---@param operation Operation|nil
    function OperationManager:leaveJointOperation(unit, operation)
        if not unit or not unit.getPlayerName then return end
        local unit_id = unit:getID()

        local target_op = operation
        if not target_op then
            -- Find the operation this player is in
            for _, active_op in ipairs(self.active_operations) do
                if active_op.joint_op_members and active_op.joint_op_members[unit_id] then
                    target_op = active_op
                    break
                end
            end
        end
        
        if not target_op then
            trigger.action.outTextForUnit(unit_id, "You are not in a joint operation.", 10)
            trigger.action.outSoundForUnit(unit_id, "radio_txrx.ogg")
            return
        end

        if target_op.assigned_player_id == unit_id then
            trigger.action.outTextForUnit(unit_id, "You are the operation leader. Use 'Cancel Operation' to abort.", 10)
            trigger.action.outSoundForUnit(unit_id, "radio_txrx.ogg")
            return
        end

        if not target_op.joint_op_members or not target_op.joint_op_members[unit_id] then
            trigger.action.outTextForUnit(unit_id, "You are not in a joint operation.", 10)
            trigger.action.outSoundForUnit(unit_id, "radio_txrx.ogg")
            return
        end
        
        -- Remove player from joint operation members
        target_op.joint_op_members[unit_id] = nil
        
        -- Notify all participants
        local leave_msg = string.format("%s has left Operation %s", unit:getPlayerName(), target_op.operation_name)
        
        -- Notify leader if still exists
        local leader_unit = Unit.getByName(target_op.assigned_unit_name)
        if leader_unit and leader_unit:isExist() then
            trigger.action.outTextForUnit(target_op.assigned_player_id, leave_msg, 10)
            trigger.action.outSoundForUnit(target_op.assigned_player_id, "radio_txrx.ogg")
        end

        -- Notify remaining members
        for member_id, _ in pairs(target_op.joint_op_members) do
            trigger.action.outTextForUnit(member_id, leave_msg, 10)
            trigger.action.outSoundForUnit(member_id, "radio_txrx.ogg")
        end
        
        self:applyLeaveTimeout(unit)
        trigger.action.outSoundForUnit(unit_id,"radio_txrx.ogg")
        trigger.action.outTextForUnit(unit_id, "You have left the joint operation.", 10)
    end
    
    ---@param unit Unit
    function OperationManager:showJointOperationStatus(unit)
        if not unit or not unit.getPlayerName then return end
        local unit_id = unit:getID()

        -- Find if player is leader or member of a joint operation
        local player_op = nil
        local is_leader = false
        
        for _, active_op in ipairs(self.active_operations) do
            if active_op.is_joint_op then
                if active_op.assigned_player_id == unit_id then
                    player_op = active_op
                    is_leader = true
                    break
                elseif active_op.joint_op_members and active_op.joint_op_members[unit_id] then
                    player_op = active_op
                    is_leader = false
                    break
                end
            end
        end
        
        if not player_op then
            trigger.action.outSoundForUnit(unit_id,"radio_txrx.ogg")
            trigger.action.outTextForUnit(unit_id, "You are not in a joint operation.", 10)
            return
        end
        
        local outtext = string.format("Joint Operation %s\nType: %s", player_op.operation_name, player_op.type)
        
        if is_leader then
            outtext = outtext .. string.format("\n\nJoin Code: %d", player_op.joint_op_join_code)
        end
        
        -- List all participants
        outtext = outtext .. string.format("\n\nLeader: %s", player_op.joint_op_leader_name)
        
        if player_op.joint_op_members then
            local member_count = 0
            for member_id, member_name in pairs(player_op.joint_op_members) do
                member_count = member_count + 1
                local member_unit = Unit.getByName(member_name)
                if member_unit and member_unit:isExist() and member_unit.getPlayerName then
                    outtext = outtext .. string.format("\nParticipant %d: %s", member_count, member_unit:getPlayerName())
                end
            end
        end
        
        -- Show bonus info
        local joint_op_bonus_pct = (Config.reward_system.joint_op_xp_bonus or 0.25) * 100
        outtext = outtext .. string.format("\n\nJoint Operation bonus: +%d%% XP", joint_op_bonus_pct)
        
        trigger.action.outTextForUnit(unit_id, outtext, 30)
        trigger.action.outSoundForUnit(unit_id,"radio_txrx.ogg")
    end

    ---@param zone_name any
    function OperationManager:isZoneActive(zone_name)
        return false
        -- for _, op in ipairs(self.active_operations) do
        --     if op.target_zone_name == zone_name then
        --         return true
        --     end
        -- end
        -- return false
    end

    ---@param zone_name string
        function OperationManager:isMissionProposed(zone_name)
            for _, op in ipairs(self.available_operations) do
                if op.target_zone_name == zone_name then
                    return true
                end
            end
            return false
        end

    ---@param zone_name string
    function OperationManager:hasActiveReconOnZone(zone_name)
        for _, op in ipairs(self.active_operations) do
            if op.target_zone_name == zone_name
            and (op.type == OperationTypes.RECON or op.type == OperationTypes.DEEP_RECON) then
                return true
            end
        end
        return false
    end

    ---@param unit Unit
    ---@param code any
    function OperationManager:initiateOperation(unit, code)
        if not unit then return end
        if not unit.getPlayerName then return end
        local unit_id = unit:getID()
        -- Block players who recently left an operation
        if self:checkLeaveTimeout(unit) then return end
        -- Check if player already has a mission or is a member of a joint operation
        for _, active_op in ipairs(self.active_operations) do
            if active_op.assigned_player_id == unit_id or
               (active_op.joint_op_members and active_op.joint_op_members[unit_id]) then
                trigger.action.outTextForUnit(unit_id, "You are already in an operation: " .. active_op.operation_name, 10)
                trigger.action.outSoundForUnit(unit_id,"radio_txrx.ogg")
                return
            end
        end

        local accepted_mission = nil
        local mission_index = nil
        for i, mission in ipairs(self.available_operations) do
            if mission.code == code then
                accepted_mission = mission
                mission_index = i
                break
            end
        end

        if not accepted_mission then
            trigger.action.outTextForUnit(unit_id, "Invalid operation code.", 10)
            trigger.action.outSoundForUnit(unit_id,"radio_txrx.ogg")
            return
        end

        

        -- Check if the target zone was taken by someone else between the time the menu was generated and now.
        -- Skip this check for CSAR operations
        if accepted_mission.type ~= OperationTypes.CSAR and self:isZoneActive(accepted_mission.target_zone_name) then
            trigger.action.outTextForUnit(unit_id, "Operation Aborted: Target zone " .. accepted_mission.target_zone_name .. " is already being engaged by another unit.", 10)
            trigger.action.outSoundForUnit(unit_id,"radio_txrx.ogg")

            table.remove(self.available_operations, mission_index)
            return
        end

        -- Recon operations are only valid on undiscovered enemy zones.
        if accepted_mission.type == OperationTypes.RECON or accepted_mission.type == OperationTypes.DEEP_RECON then
            local is_discovered = false
            if self.side == coalition.side.BLUE then
                is_discovered = utils.tableContains(stats.blue_discovered_zones, accepted_mission.target_zone_name)
            elseif self.side == coalition.side.RED then
                is_discovered = utils.tableContains(stats.red_discovered_zones, accepted_mission.target_zone_name)
            end

            if is_discovered then
                trigger.action.outTextForUnit(unit_id, "Operation Aborted: target is already discovered.", 10)
                trigger.action.outSoundForUnit(unit_id,"radio_txrx.ogg")
                table.remove(self.available_operations, mission_index)
                self:forceRegenerateOperations()
                return
            end
        end

        if accepted_mission.type == OperationTypes.ESCORT and not self:isEscortOfferValid(accepted_mission, true) then
            trigger.action.outTextForUnit(unit_id, "Operation Aborted: the escorted flight is no longer available.", 10)
            trigger.action.outSoundForUnit(unit_id, "radio_txrx.ogg")
            table.remove(self.available_operations, mission_index)
            return
        end

        if accepted_mission.type == OperationTypes.HELO_ESCORT then
            local desc = unit:getDesc()
            if not (desc and desc.category == Unit.Category.HELICOPTER) then
                trigger.action.outTextForUnit(unit_id, "Convoy escort requires a helicopter.", 10)
                trigger.action.outSoundForUnit(unit_id, "radio_txrx.ogg")
                return
            end
            if not self:isConvoyEscortOfferValid(accepted_mission) then
                trigger.action.outTextForUnit(unit_id, "Operation Aborted: the convoy route is no longer available.", 10)
                trigger.action.outSoundForUnit(unit_id, "radio_txrx.ogg")
                table.remove(self.available_operations, mission_index)
                return
            end
        end

        if accepted_mission.type == OperationTypes.STRATEGIC_AIRLIFT then
            if not ctld or not ctld.getAircraftLimit then
                trigger.action.outTextForUnit(unit_id, "Strategic Airlift unavailable: CTLD is not initialized.", 10)
                trigger.action.outSoundForUnit(unit_id, "radio_txrx.ogg")
                return
            end

            local acft_limit = ctld.getAircraftLimit(unit)
            if not acft_limit then
                trigger.action.outTextForUnit(unit_id, "Strategic Airlift requires a CTLD-supported transport aircraft.", 10)
                trigger.action.outSoundForUnit(unit_id, "radio_txrx.ogg")
                return
            end
        end

        if accepted_mission.type == OperationTypes.REINFORCEMENT then
            if not ctld or not ctld.getAircraftLimit then
                trigger.action.outTextForUnit(unit_id, "Reinforcement unavailable: CTLD is not initialized.", 10)
                trigger.action.outSoundForUnit(unit_id, "radio_txrx.ogg")
                return
            end

            local desc = unit:getDesc()
            if not (desc and desc.category == Unit.Category.HELICOPTER) then
                trigger.action.outTextForUnit(unit_id, "Reinforcement requires a helicopter.", 10)
                trigger.action.outSoundForUnit(unit_id, "radio_txrx.ogg")
                return
            end

            local acft_limit = ctld.getAircraftLimit(unit)
            if not acft_limit then
                trigger.action.outTextForUnit(unit_id, "Reinforcement requires a CTLD-supported helicopter.", 10)
                trigger.action.outSoundForUnit(unit_id, "radio_txrx.ogg")
                return
            end
        end

        -- For CSAR operations, handle differently
        local zone_tgt = nil
        if accepted_mission.type == OperationTypes.ESCORT or accepted_mission.type == OperationTypes.HELO_ESCORT then
            -- No target zone: the escorted flight / convoy is the objective
        elseif accepted_mission.type == OperationTypes.CSAR then
            -- CSAR doesn't need a zone, it uses pilot_position
            if not accepted_mission.pilot_position then
                trigger.action.outTextForUnit(unit_id, "Error: Pilot position not found.", 10)
                return
            end
        else
            zone_tgt = ZoneHandler.getFromName(accepted_mission.target_zone_name)
        end

        -- Move from available to active
        table.remove(self.available_operations, mission_index)
        accepted_mission.status = OperationStatus.ACTIVE
        accepted_mission.assigned_player_id = unit_id
        accepted_mission.assigned_unit_name = unit:getName()
        accepted_mission.operation_id = string.format("airlift_%d_%d", accepted_mission.code or 0, math.floor(timer.getTime()))
        
        if accepted_mission.type == OperationTypes.STRATEGIC_AIRLIFT then
            local load_zone = ZoneHandler.getFromName(accepted_mission.load_zone_name)
            local target_zone = ZoneHandler.getFromName(accepted_mission.target_zone_name)
            if not load_zone or not target_zone then
                trigger.action.outTextForUnit(unit_id, "Strategic Airlift aborted: area unavailable.", 10)
                trigger.action.outSoundForUnit(unit_id, "radio_txrx.ogg")
                accepted_mission.status = OperationStatus.AVAILABLE
                table.insert(self.available_operations, accepted_mission)
                return
            end

            local aircraft_category = nil
            if unit and unit.hasAttribute and unit:hasAttribute("Helicopters") then
                aircraft_category = UserAircraftCategories.HELICOPTER
            else
                aircraft_category = UserAircraftCategories.FIXED_WING
            end

            if not aircraft_category then return end


            accepted_mission.aircraft_category = aircraft_category
            accepted_mission.time_limit_seconds = self:computeStrategicAirliftTimeLimit(load_zone, target_zone, aircraft_category)
            accepted_mission.deadline_time = timer.getTime() + accepted_mission.time_limit_seconds
            accepted_mission.xp_reward = self:computeStrategicAirliftReward(load_zone, target_zone, aircraft_category)

            ctld.setOperationContextForUnit(unit, {
                operation_id = accepted_mission.operation_id,
                operation_type = accepted_mission.type,
                load_zone_name = accepted_mission.load_zone_name,
                target_zone_name = accepted_mission.target_zone_name,
            })

            ctld.airlift_operation_tracking[unit_id] = {
                operation_id = accepted_mission.operation_id,
                operation_type = accepted_mission.type,
                load_zone_name = accepted_mission.load_zone_name,
                target_zone_name = accepted_mission.target_zone_name,
                manifest = accepted_mission.strategic_manifest,
                loaded_parts = {}
            }
        end

        if accepted_mission.type == OperationTypes.REINFORCEMENT then
            accepted_mission.operation_id = string.format("reinforce_%d_%d", accepted_mission.code or 0, math.floor(timer.getTime()))
            ctld.setOperationContextForUnit(unit, {
                operation_id = accepted_mission.operation_id,
                operation_type = accepted_mission.type,
                target_zone_name = accepted_mission.target_zone_name,
            })
        end

        -- Initialize joint operation fields if this is a joint operation
        if accepted_mission.is_joint_op then
            accepted_mission.joint_op_leader_id = unit_id
            accepted_mission.joint_op_leader_name = unit:getPlayerName() or unit:getName()
            accepted_mission.joint_op_join_code = self:createOperationCode()
            if not accepted_mission.joint_op_members then
                accepted_mission.joint_op_members = {}
            end
        end

        table.insert(self.active_operations, accepted_mission)

        if accepted_mission.type == OperationTypes.ESCORT then
            self:activateEscort(accepted_mission)
            -- activateEscort fails the op when the escorted flight vanished meanwhile
            if not self:isOperationActive(accepted_mission) then return end
        end

        if accepted_mission.type == OperationTypes.HELO_ESCORT then
            self:activateConvoyEscort(accepted_mission)
            -- activateConvoyEscort fails the op when the convoy could not be spawned
            if not self:isOperationActive(accepted_mission) then return end
        end

        local outtxt = string.format("\n%s Operation %s Initiated", accepted_mission.type, accepted_mission.operation_name)

        if accepted_mission.type == OperationTypes.ESCORT then
            outtxt = outtxt .. "\n\n" .. self:formatEscortBriefing(accepted_mission)
            local meet_point = self:getOperationTargetPoint(accepted_mission)
            if meet_point then
                local lat, lon = coord.LOtoLL(meet_point)
                local mgrs = coord.LLtoMGRS(lat, lon)
                local label = (accepted_mission.escort_source == "AI" and not accepted_mission.escort_launched)
                    and "Departure" or "Escorted lead position"
                outtxt = outtxt .. string.format("\n\n%s\n%s\n%s\nMGRS: %s", label,
                    mist.tostringLL(lat, lon, 4), mist.tostringLL(lat, lon, 4, true), mist.tostringMGRS(mgrs, 4))
            end
            outtxt = outtxt .. "\n\nBearing, range and altitude to the escorted lead are transmitted once it has launched."
        elseif accepted_mission.type == OperationTypes.HELO_ESCORT then
            outtxt = outtxt .. "\n\n" .. self:formatConvoyEscortBriefing(accepted_mission)
            local meet_point = self:getOperationTargetPoint(accepted_mission)
            if meet_point then
                local lat, lon = coord.LOtoLL(meet_point)
                local mgrs = coord.LLtoMGRS(lat, lon)
                outtxt = outtxt .. string.format("\n\nConvoy position\n%s\n%s\nMGRS: %s",
                    mist.tostringLL(lat, lon, 4), mist.tostringLL(lat, lon, 4, true), mist.tostringMGRS(mgrs, 4))
            end
            local cfg = Config.operations.helo_escort or {}
            outtxt = outtxt .. string.format("\n\nThe convoy departs once you are within %.1f km of it. Expect ambushes along the road.",
                (cfg.departure_radius or 3000) / 1000)
        -- Handle CSAR-specific activation
        elseif accepted_mission.type == OperationTypes.CSAR then
            -- Spawn smoke at pilot location
            if not accepted_mission.smoke_spawned then
                trigger.action.smoke(accepted_mission.pilot_position, trigger.smokeColor.Blue)
                accepted_mission.smoke_spawned = true
            end

            local lat, lon = coord.LOtoLL(accepted_mission.pilot_position)
            local mgrs = coord.LLtoMGRS(lat, lon)
            outtxt = outtxt .. string.format("\n\nApproximate pilot location:\n%s\n%s\nMGRS: %s", 
                mist.tostringLL(lat, lon, 4), mist.tostringLL(lat, lon, 4, true), mist.tostringMGRS(mgrs, 4))
            outtxt = outtxt .. "\n\nSmoke has been deployed near the pilot's location."
            outtxt = outtxt .. string.format("\n\nLand within %dm of the pilot to complete the rescue.", Config.operations.csar_rescue_radius or 50)
        elseif accepted_mission.type == OperationTypes.STRATEGIC_AIRLIFT then


            local load_zone = ZoneHandler.getFromName(accepted_mission.load_zone_name)
            local unload_zone = ZoneHandler.getFromName(accepted_mission.target_zone_name)
            if not (load_zone and unload_zone) then return end

            local slat, slon = coord.LOtoLL(load_zone.zone.point)
            local smgrs = coord.LLtoMGRS(slat, slon)


            local lat, lon = coord.LOtoLL(unload_zone.zone.point)
            local mgrs = coord.LLtoMGRS(lat, lon)

            outtxt = outtxt .. string.format("\n\nLoad Area: %s", accepted_mission.load_zone_name)
            outtxt = outtxt .. string.format("\nUnload Area: %s", accepted_mission.target_zone_name)
            outtxt = outtxt .. string.format("\n\nLoad Coordinates:\n%s\n%s\nMGRS: %s", mist.tostringLL(slat, slon, 4), mist.tostringLL(slat, slon, 4, true), mist.tostringMGRS(smgrs, 4))
            outtxt = outtxt .. string.format("\n\nUnload coordinates:\n%s\n%s\nMGRS: %s", mist.tostringLL(lat, lon, 4), mist.tostringLL(lat, lon, 4, true), mist.tostringMGRS(mgrs, 4))

            outtxt = outtxt .. string.format("\n\nTime limit: %d minutes", math.floor((accepted_mission.time_limit_seconds or 0) / 60))
            outtxt = outtxt .. string.format("\nExpected reward: %d XP", accepted_mission.xp_reward or 0)
            outtxt = outtxt .. "\n\nManifest:\n" .. (accepted_mission.strategic_manifest_text or "- None")
        else
            if not zone_tgt then
                trigger.action.outTextForUnit(unit_id, "Target zone not found for this operation.", 10)
                return
            end
            if not utils.tableContains({OperationTypes.RECON, OperationTypes.DEEP_RECON, OperationTypes.INTERCEPT}, accepted_mission.type) then
                outtxt = outtxt .. "\n\nArea: " .. accepted_mission.target_zone_name
            end

            if accepted_mission.type == OperationTypes.STRIKE then
                -- Strike targets are fixed statics: give the exact position
                local target_point = self:getOperationTargetPoint(accepted_mission) or zone_tgt.zone.point
                local lat, lon = coord.LOtoLL(target_point)
                local mgrs = coord.LLtoMGRS(lat, lon)
                outtxt = outtxt .. string.format("\n\nExact coordinates:\n%s\n%s\nMGRS: %s\n%s",
                    mist.tostringLL(lat, lon, 5), mist.tostringLL(lat, lon, 5, true), mist.tostringMGRS(mgrs, 5),
                    self:formatElevation(target_point))
            elseif accepted_mission.type ~= OperationTypes.INTERCEPT then
                local lat, lon = coord.LOtoLL(zone_tgt.zone.point)
                local mgrs = coord.LLtoMGRS(lat, lon)
                outtxt = outtxt .. string.format("\n\nApproximate location coordinates:\n%s\n%s\nMGRS: %s\n%s",
                    mist.tostringLL(lat, lon, 4), mist.tostringLL(lat, lon, 4, true), mist.tostringMGRS(mgrs, 4),
                    self:formatElevation(zone_tgt.zone.point))
            end
        end

        -- Add joint operation join code if this is a joint operation
        if accepted_mission.is_joint_op then
            outtxt = outtxt .. string.format("\n\nJoint operation code: %d", accepted_mission.joint_op_join_code)
        end
        trigger.action.outTextForUnit(accepted_mission.assigned_player_id, outtxt, 60)

        -- Text for coalition
        trigger.action.outSoundForCoalition(self.side,"chatter1.ogg")
        trigger.action.outTextForCoalition(self.side, accepted_mission.type .. " Operation " .. accepted_mission.operation_name .. " has been initiated.", 15)
        -- Create briefing/markers if needed
    end

    function OperationManager:checkObjectives(player_unit_for_cap)
        for i = #self.active_operations, 1, -1 do
            local op = self.active_operations[i]
            if op then
                local all_objectives_complete = true
                local skip_operation = false

                if op.type == OperationTypes.STRATEGIC_AIRLIFT
                and op.deadline_time
                and timer.getTime() > op.deadline_time then
                    local leader_unit = Unit.getByName(op.assigned_unit_name)
                    if leader_unit and leader_unit:isExist() then
                        trigger.action.outSoundForUnit(leader_unit:getID(), "chatter3.ogg")
                    end
                    self:announceOperationResult(op, false, "mission timer expired")
                    self:cancelStrategicAirliftOperation(op, true)
                    self:removeOperationMarker(op)
                    table.remove(self.active_operations, i)
                    skip_operation = true
                end

                ---@type Unit
                local player_unit = player_unit_for_cap or Unit.getByName(op.assigned_unit_name)

                -- AIRDROP operations can be checked even if player unit doesn't exist
                -- (crates can land after player RTB/ejects/crashes).
                -- ESCORT success comes from the escorted flight, not the leader.
                local can_check_objectives = (player_unit and player_unit:isExist())
                    or op.type == OperationTypes.AIRDROP
                    or op.type == OperationTypes.ESCORT
                
                if can_check_objectives and not skip_operation then
                    for _, obj in ipairs(op.objectives) do
                        if not obj.completed then

                            if obj.check(obj, player_unit,op) then
                                obj.completed = true
                            else
                                all_objectives_complete = false
                            end
                        end
                    end

                    if all_objectives_complete then
                        -- Collect all active participants at completion time (only those alive and existing)
                        local participants_to_reward = {}
                        
                        -- Add leader if alive
                        if player_unit and player_unit:isExist() and player_unit:isActive() then
                            table.insert(participants_to_reward, player_unit)
                        end
                        
                        -- Add joint operation members if alive and existing
                        if op.is_joint_op and op.joint_op_members then
                            for _, member_unit_name in pairs(op.joint_op_members) do
                                local member_unit = Unit.getByName(member_unit_name)
                                if member_unit and member_unit:isExist() and member_unit:isActive() then
                                    table.insert(participants_to_reward, member_unit)
                                end
                            end
                        end

                        -- Count actual participants and determine bonus
                        local joint_op_participant_count = #participants_to_reward

                        -- If no participants are alive, operation fails silently
                        if joint_op_participant_count == 0 then
                            self:removeOperationMarker(op)
                            table.remove(self.active_operations, i)
                        else

                            -- Mark operation as completed only if we have participants
                            op.status = OperationStatus.COMPLETED

                            local joint_op_bonus_multiplier = 1.0

                            -- Only apply bonus if 2 or more players are actually participating
                            if joint_op_participant_count >= 2 then
                                joint_op_bonus_multiplier = 1.0 + (Config.reward_system.joint_op_xp_bonus or 0.25)
                            end

                            self:announceOperationResult(op, true, nil, 20)

                            -- Award XP to all participants
                            for _, participant_unit in ipairs(participants_to_reward) do
                                local participant_unit_id = participant_unit:getID()
                                trigger.action.outSoundForUnit(participant_unit_id,"chatter2.ogg")

                                local user = ExperienceManager:fetchUser(participant_unit)
                                if user then
                                    user.missions_completed = user.missions_completed + 1

                                    -- Apply base XP with joint operation bonus (only if 2+ players)
                                    local base_xp = op.xp_reward or 500
                                    local total_xp = math.floor(base_xp * joint_op_bonus_multiplier)
                                    user.unclaimed_xp = user.unclaimed_xp + total_xp

                                    local reward_msg = "+" .. total_xp .. " XP"

                                    -- Only show bonus message if there were actually 2+ players
                                    if joint_op_participant_count >= 2 then
                                        local bonus_pct = math.floor((joint_op_bonus_multiplier - 1.0) * 100)
                                        reward_msg = reward_msg .. string.format("\n[+%d%% Joint Operation Bonus with %d players]", bonus_pct, joint_op_participant_count)
                                    end

                                    reward_msg = reward_msg .. "\nReturn to base to claim your rewards."

                                    trigger.action.outTextForUnit(participant_unit_id, reward_msg, 10)
                                end
                            end

                            if op.type == OperationTypes.STRATEGIC_AIRLIFT then
                                local target_zone = ZoneHandler.getFromName(op.target_zone_name)
                                if target_zone then
                                    local bonus = Config.operations.strategic_airlift.completion_supply_bonus
                                    local variance = Config.operations.strategic_airlift.completion_supply_bonus_variance
                                    if variance > 0 then
                                        bonus = bonus + math.random(-variance, variance)
                                    end
                                    bonus = math.max(0, bonus)

                                    if bonus > 0 and target_zone.ammo_depot_intact == true then
                                        local local_cap = Config.supplies.supplies_cap[target_zone.level or 1] or 0
                                        target_zone.local_supplies = math.min((target_zone.local_supplies or 0) + bonus, local_cap)
                                        target_zone:drawF10()

                                        trigger.action.outTextForCoalition(self.side,string.format("Airlift delivered %d supplies to %s", bonus, target_zone.name), 12)
                                        trigger.action.outSoundForCoalition(self.side, "radio_beep3.ogg")

                                    end
                                end

                                self:cancelStrategicAirliftOperation(op, true)
                            end

                        if op.operation_id then
                            ctld.clearOperationContextForOperation(op.operation_id)
                        end

                            -- For CSAR operations, remove the rescued pilot from the downed_pilots list
                            if op.type == OperationTypes.CSAR and op.pilot_position then
                                for j = #self.downed_pilots, 1, -1 do
                                    local pilot_pos = self.downed_pilots[j]
                                    -- Check if this is the same pilot (within 1 meter tolerance)
                                    if pilot_pos and mist.utils.get3DDist(pilot_pos, op.pilot_position) < 1 then
                                        table.remove(self.downed_pilots, j)
                                        MissionLogger:info("Removed rescued pilot from downed_pilots list")
                                        break
                                    end
                                end
                            end

                            self:removeOperationMarker(op)
                            table.remove(self.active_operations, i)
                        end

                    end
                end
            end
        end
    end

    function OperationManager:tick()
        self:checkObjectives()
    end
    
    -- Force regeneration of operations (call when zones change ownership)
    function OperationManager:forceRegenerateOperations()
        self.available_operations = {}
        self.last_generation_time = 0
        self:generateOperations()
    end

    ---------------------------------------------------------------------------
    -- CONVOY ESCORT (helicopters): a friendly ground convoy drives by road from a
    -- logistics zone or airbase to a friendly zone near the frontline; enemy
    -- ambush groups spawn along the route once the convoy gets close to them.
    ---------------------------------------------------------------------------

    local CONVOY_ESCORT_TARGET = "Convoy Escort"
    local CONVOY_ESCORT_TICK = 10 -- (seconds) convoy / ambush check interval
    local CONVOY_ROUTE_SAMPLE = 500 -- (meters) spacing of the stored road route points
    local CONVOY_MAX_PATH_SEARCHES = 3 -- road path searches per generation pass
    local CONVOY_FAILED_PAIR_TTL = 900 -- (seconds) how long a pair without a valid road route is skipped

    local DEFAULT_AMBUSH_COMPOSITION = {
        { role = "INFANTRY_AT", count = 2 },
        { role = "INFANTRY", count = 2 },
        { role = "APC", count = 1 },
    }

    ---@return table
    local function heloEscortConfig()
        return (Config.operations and Config.operations.helo_escort) or {}
    end

    ---@param zone ZoneHandler
    ---@return boolean
    local function isConvoySourceZone(zone)
        return (zone.zone_type == ZoneTypes.LOGISTICS or zone.zone_type == ZoneTypes.AIRBASE)
            and not zone.lha_source
    end

    ---@param a table vec2
    ---@param b table vec2
    ---@return number
    local function dist2D(a, b)
        local dx, dy = a.x - b.x, a.y - b.y
        return math.sqrt(dx * dx + dy * dy)
    end

    ---Road route between two zone centres, sampled every CONVOY_ROUTE_SAMPLE meters.
    ---@param from_point vec3
    ---@param to_point vec3
    ---@return table[]|nil route vec2 points, number road_length meters
    function OperationManager:findConvoyRoadRoute(from_point, to_point)
        local sx, sy = land.getClosestPointOnRoads('roads', from_point.x, from_point.z)
        local ex, ey = land.getClosestPointOnRoads('roads', to_point.x, to_point.z)
        if not (sx and sy and ex and ey) then return nil, 0 end

        local ok, path = pcall(land.findPathOnRoads, 'roads', sx, sy, ex, ey)
        if not ok or type(path) ~= "table" or #path < 2 then return nil, 0 end

        local route = { { x = path[1].x, y = path[1].y } }
        local length, since_last = 0, 0
        for i = 2, #path do
            local seg = dist2D(path[i], path[i - 1])
            length = length + seg
            since_last = since_last + seg
            if since_last >= CONVOY_ROUTE_SAMPLE or i == #path then
                route[#route + 1] = { x = path[i].x, y = path[i].y }
                since_last = 0
            end
        end
        return route, length
    end

    ---@param op Operation
    ---@return boolean
    function OperationManager:isConvoyEscortOfferValid(op)
        local source = ZoneHandler.getFromName(op.convoy_source_name)
        local destination = ZoneHandler.getFromName(op.convoy_destination_name)
        return source ~= nil and destination ~= nil
            and source.side == self.side and destination.side == self.side
            and (destination.level or 1) < 4
    end

    ---@param source ZoneHandler
    ---@param destination ZoneHandler
    ---@param route table[]
    ---@param road_length number
    ---@return Operation
    function OperationManager:createConvoyEscortOperation(source, destination, route, road_length)
        local cfg = heloEscortConfig()
        local ratio = cfg.min_survival_ratio or 0.5
        ---@type Operation
        local op = {
            type = OperationTypes.HELO_ESCORT,
            code = self:createOperationCode(),
            status = OperationStatus.AVAILABLE,
            xp_reward = math.random(cfg.min_xp or 12, cfg.max_xp or 16) * 100,
            target_zone_name = CONVOY_ESCORT_TARGET,
            operation_name = operations_name[math.random(#operations_name)],
            is_joint_op = true,
            joint_op_leader_id = nil,
            joint_op_leader_name = nil,
            joint_op_members = {},
            joint_op_join_code = nil,
            convoy_source_name = source.name,
            convoy_destination_name = destination.name,
            convoy_route = route,
            convoy_road_length = road_length,
            objectives = {
                {
                    description = string.format("Escort the ground convoy from %s to %s (%d km by road). At least %d%% of its vehicles must arrive.",
                        source.name, destination.name, math.floor(road_length / 1000 + 0.5), math.floor(ratio * 100 + 0.5)),
                    completed = false,
                    -- Arrival is detected by the convoy tracker (convoyEscortTick)
                    check = function(_, _, o)
                        return o.convoy_arrived == true
                    end
                }
            }
        }
        return op
    end

    ---Offers one convoy escort at a time: friendly logistics zone / airbase to a
    ---friendly zone near the frontline that is below tier 4.
    ---@param discovered_set table<string, boolean>
    function OperationManager:generateConvoyEscortOperations(discovered_set)
        local offered = false
        for i = #self.available_operations, 1, -1 do
            local op = self.available_operations[i]
            if op.type == OperationTypes.HELO_ESCORT then
                if self:isConvoyEscortOfferValid(op) then
                    offered = true
                else
                    table.remove(self.available_operations, i)
                end
            end
        end

        local cfg = heloEscortConfig()
        if offered or cfg.enabled == false or not EraSystem.isHelicopterEraCapable() then return end

        local busy = {}
        local active_count = 0
        for _, op in ipairs(self.active_operations) do
            if op.type == OperationTypes.HELO_ESCORT then
                active_count = active_count + 1
                busy[op.convoy_destination_name or ""] = true
            end
        end
        if active_count >= (cfg.max_active or 2) then return end

        local min_road = cfg.min_road_distance or 10000
        local max_road = cfg.max_road_distance or 40000
        local max_front = cfg.max_distance_to_frontline or 60000

        local sources, destinations, front_dist = {}, {}, {}
        for _, zone in ipairs(zones) do
            if zone.side == self.side and discovered_set[zone.name] and zone.zone and zone.zone.point then
                if isConvoySourceZone(zone) then
                    table.insert(sources, zone)
                end
                if (zone.level or 1) < 4 and not zone.lha_source and not busy[zone.name] then
                    local front = Frontline.distanceToFrontline(zone.zone.point)
                    if front <= max_front then
                        front_dist[zone] = front
                        table.insert(destinations, zone)
                    end
                end
            end
        end
        if #sources == 0 or #destinations == 0 then return end

        -- Zones closest to the fighting first
        table.sort(destinations, function(a, b) return front_dist[a] < front_dist[b] end)

        -- Pairs whose road route failed recently are skipped, so each pass tries new pairs
        local now = timer.getTime()
        self.convoy_failed_pairs = self.convoy_failed_pairs or {}
        local failed = self.convoy_failed_pairs
        for key, expires in pairs(failed) do
            if expires <= now then failed[key] = nil end
        end

        local searches = 0
        for _, destination in ipairs(destinations) do
            local candidates = {}
            for _, source in ipairs(sources) do
                if source.name ~= destination.name and not failed[source.name .. ">" .. destination.name] then
                    -- A road is never shorter than the straight line
                    local straight = mist.utils.get2DDist(source.zone.point, destination.zone.point)
                    if straight <= max_road then
                        table.insert(candidates, { zone = source, dist = straight })
                    end
                end
            end
            table.sort(candidates, function(a, b) return a.dist < b.dist end)

            for _, candidate in ipairs(candidates) do
                if searches >= CONVOY_MAX_PATH_SEARCHES then return end
                searches = searches + 1
                local route, road_length = self:findConvoyRoadRoute(candidate.zone.zone.point, destination.zone.point)
                if route and road_length >= min_road and road_length <= max_road then
                    table.insert(self.available_operations,
                        self:createConvoyEscortOperation(candidate.zone, destination, route, road_length))
                    return
                end
                failed[candidate.zone.name .. ">" .. destination.name] = now + CONVOY_FAILED_PAIR_TTL
            end
        end
    end

    ---@param op Operation
    ---@return string
    function OperationManager:formatConvoyEscortBriefing(op)
        local lines = {
            briefRow("Route", string.format("%s to %s", op.convoy_source_name or "?", op.convoy_destination_name or "?")),
            briefRow("Road", string.format("%d km", math.floor((op.convoy_road_length or 0) / 1000 + 0.5))),
        }
        if op.convoy_initial_count then
            table.insert(lines, briefRow("Convoy", string.format("%d vehicles, %d must arrive",
                op.convoy_initial_count, op.convoy_required_count or 1)))
        end
        return table.concat(lines, "\n")
    end

    ---@param op Operation
    ---@return number alive, Unit|nil lead
    local function countConvoyAlive(op)
        local alive, lead = 0, nil
        for _, unit_name in ipairs(op.escorted_unit_names or {}) do
            local unit = Unit.getByName(unit_name)
            if unit and unit:isExist() then
                alive = alive + 1
                lead = lead or unit
            end
        end
        return alive, lead
    end

    ---Bearing / range to the convoy lead, vehicles left, distance to go, time left.
    ---@param op Operation
    ---@param unit Unit participant
    ---@return string
    function OperationManager:formatConvoyEscortStatus(op, unit)
        local lines = { briefRow("SITUATION", self:formatEscortStatus(op, unit)) }
        if not op.escorted_unit_names then
            return lines[1]
        end

        local alive, lead = countConvoyAlive(op)
        table.insert(lines, briefRow("Convoy", op.convoy_departed and "En route"
            or string.format("Waiting for escort at %s", op.convoy_source_name or "?")))
        table.insert(lines, briefRow("Vehicles", string.format("%d / %d (%d needed)",
            alive, op.convoy_initial_count or alive, op.convoy_required_count or 1)))

        local destination = ZoneHandler.getFromName(op.convoy_destination_name)
        if lead and destination then
            table.insert(lines, briefRow("Destination", string.format("%s %.1f km",
                destination.name, mist.utils.get2DDist(lead:getPoint(), destination.zone.point) / 1000)))
        end
        if op.convoy_deadline then
            table.insert(lines, briefRow("Time left", string.format("%d min",
                math.max(0, math.floor((op.convoy_deadline - timer.getTime()) / 60)))))
        end
        return table.concat(lines, "\n")
    end

    ---Ambush positions spread along the road ahead of the convoy, off the road shoulder.
    ---@param op Operation
    ---@return table[]
    function OperationManager:planConvoyAmbushes(op)
        local cfg = heloEscortConfig()
        local route = op.convoy_route or {}
        local ambushes = {}
        if #route < 3 then return ambushes end

        local min_count = math.max(0, cfg.min_ambushes or 1)
        local max_count = math.max(min_count, cfg.max_ambushes or 3)
        local count = math.random(min_count, max_count)

        for i = 1, count do
            -- Between 25% and 85% of the route, one slice per ambush
            local frac = 0.25 + 0.6 * (i - 0.5) / count + (math.random() - 0.5) * 0.1
            local idx = math.min(#route - 1, math.max(2, math.floor(frac * #route + 0.5)))
            local road = route[idx]
            local prev, nxt = route[idx - 1], route[idx + 1]
            local dir_x, dir_y = nxt.x - prev.x, nxt.y - prev.y
            local len = math.sqrt(dir_x * dir_x + dir_y * dir_y)
            if len < 1 then dir_x, dir_y, len = 1, 0, 1 end
            -- Perpendicular to the road, random side
            local side_sign = (math.random(0, 1) == 0) and -1 or 1
            local offset = math.random(100, 180)
            local point = {
                x = road.x - dir_y / len * offset * side_sign,
                y = road.y + dir_x / len * offset * side_sign,
            }
            local surface = land.getSurfaceType(point)
            if surface == land.SurfaceType.WATER or surface == land.SurfaceType.SHALLOW_WATER then
                point = { x = road.x, y = road.y }
            end
            table.insert(ambushes, { point = point, road = { x = road.x, y = road.y }, spawned = false })
        end
        return ambushes
    end

    ---Spawns one enemy ambush group facing the road and free to engage.
    ---@param op Operation
    ---@param ambush table
    function OperationManager:spawnConvoyAmbush(op, ambush)
        ambush.spawned = true
        local cfg = heloEscortConfig()
        local enemy_side = utils.getEnemyCoalition(self.side)
        local pool = (Config.era_system.coalition_selector and Config.era_system.coalition_selector[enemy_side]) or {}

        local unit_types = {}
        local function addRole(role, count)
            local candidates = {}
            for _, country_id in ipairs(pool) do
                for _, entry in ipairs(EraSystem.getGroundUnits({ role = role, country = country_id })) do
                    candidates[#candidates + 1] = entry.type
                end
            end
            if #candidates == 0 then return end
            for _ = 1, (count or 1) do
                unit_types[#unit_types + 1] = candidates[math.random(#candidates)]
            end
        end
        for _, slot in ipairs(cfg.ambush_composition or DEFAULT_AMBUSH_COMPOSITION) do
            if slot.role then addRole(slot.role, slot.count) end
        end
        if math.random(1, 100) <= (cfg.manpads_chance or 30) then
            addRole("MANPADS", 1)
        end
        if #unit_types == 0 then
            MissionLogger:error("[CONVOY ESCORT] no ambush unit type available for the enemy coalition")
            return
        end

        ---@diagnostic disable-next-line: deprecated
        local heading = math.atan2(ambush.road.y - ambush.point.y, ambush.road.x - ambush.point.x)
        local group_name = string.format("Convoy Ambush %d-%d_%d", op.code or 0, #(op.convoy_ambush_groups or {}) + 1,
            math.floor(timer.getTime()))
        local units = {}
        for i, unit_type in ipairs(unit_types) do
            local a = math.random() * 2 * math.pi
            local r = math.random(5, 40)
            units[i] = {
                ["type"] = unit_type,
                ["name"] = group_name .. "_u" .. i,
                ["unitId"] = mist.getNextUnitId(),
                ["x"] = ambush.point.x + r * math.cos(a),
                ["y"] = ambush.point.y + r * math.sin(a),
                ["heading"] = heading,
                ["skill"] = Config.ground_units_skill or "High",
                ["playerCanDrive"] = false,
            }
        end
        local group_table = {
            ["name"] = group_name,
            ["groupId"] = mist.getNextGroupId(),
            ["task"] = "Ground Nothing",
            ["hidden"] = false,
            ["units"] = units,
        }
        local spawn_country = (enemy_side == coalition.side.BLUE) and country.id.CJTF_BLUE or country.id.CJTF_RED
        local group = coalition.addGroup(spawn_country, Group.Category.GROUND, group_table)
        if not group then
            MissionLogger:error("[CONVOY ESCORT] ambush spawn failed: " .. group_name)
            return
        end
        op.convoy_ambush_groups = op.convoy_ambush_groups or {}
        table.insert(op.convoy_ambush_groups, group_name)

        local ctrl = group:getController()
        if ctrl then
            ctrl:setOption(AI.Option.Ground.id.ROE, AI.Option.Ground.val.ROE.OPEN_FIRE)
            ctrl:setOption(AI.Option.Ground.id.ALARM_STATE, AI.Option.Ground.val.ALARM_STATE.RED)
        end
        MissionLogger:info(string.format("[CONVOY ESCORT] %s ambush spawned (%d units)", op.operation_name, #units))
    end

    ---Keeps the convoy at its departure point until an escort shows up.
    ---@param group Group
    local function holdConvoy(group)
        local pos = mist.getLeadPos(group)
        local ctrl = group:getController()
        if not pos or not ctrl then return end
        ctrl:setTask({ id = 'Mission', params = { route = { points = {
            { type = AI.Task.WaypointType.TURNING_POINT, x = pos.x, y = pos.z, speed = 0, action = AI.Task.VehicleFormation.OFF_ROAD },
        } } } })
    end

    ---Accepting a convoy escort: spawn the convoy at its departure zone and track it.
    ---@param op Operation
    function OperationManager:activateConvoyEscort(op)
        local cfg = heloEscortConfig()
        local source = ZoneHandler.getFromName(op.convoy_source_name)
        local side_assets = (self.side == coalition.side.BLUE) and GroupData.COMMON_ASSETS.BLUE or GroupData.COMMON_ASSETS.RED
        local template_name = side_assets and EraSystem.resolveTaskTemplateName(side_assets[cfg.convoy_template or "attack_convoy"])
        if not source or not template_name then
            self:failConvoyEscortOperation(op, "no convoy available")
            return
        end

        local spawned = mist.cloneInZone(template_name, source.zone.name)
        if not spawned or not spawned.name then
            self:failConvoyEscortOperation(op, "the convoy could not be formed")
            return
        end
        op.convoy_group_name = spawned.name
        op.convoy_spawn_time = timer.getTime()
        op.convoy_ambushes = self:planConvoyAmbushes(op)
        op.convoy_ambush_groups = {}
        MissionLogger:info(string.format("[CONVOY ESCORT] %s convoy %s from %s to %s, %d ambushes planned",
            op.operation_name, spawned.name, op.convoy_source_name, op.convoy_destination_name, #op.convoy_ambushes))

        timer.scheduleFunction(function(_, time)
            if MISSION_ENDED == true then return nil end
            if not self:convoyEscortTick(op) then return nil end
            return time + CONVOY_ESCORT_TICK
        end, nil, timer.getTime() + 5)
    end

    ---Removes the convoy and its ambush groups after a short delay.
    ---@param op Operation
    ---@param delay number|nil seconds
    function OperationManager:cleanupConvoyEscort(op, delay)
        if op.convoy_cleaned then return end
        op.convoy_cleaned = true
        local group_names = { op.convoy_group_name }
        for _, group_name in ipairs(op.convoy_ambush_groups or {}) do
            table.insert(group_names, group_name)
        end
        timer.scheduleFunction(function()
            for _, group_name in ipairs(group_names) do
                local group = group_name and Group.getByName(group_name)
                if group and group:isExist() then group:destroy() end
            end
        end, nil, timer.getTime() + (delay or 30))
    end

    ---@param op Operation
    ---@param reason string
    function OperationManager:failConvoyEscortOperation(op, reason)
        if self:isOperationActive(op) then
            op.status = OperationStatus.FAILED
            self:announceOperationResult(op, false, reason)
            self:forEachParticipant(op, function(unit_id)
                trigger.action.outSoundForUnit(unit_id, "chatter3.ogg")
            end)
            self:removeOperationMarker(op)
            for i = #self.active_operations, 1, -1 do
                if self.active_operations[i] == op then
                    table.remove(self.active_operations, i)
                end
            end
        end
        self:cleanupConvoyEscort(op)
        MissionLogger:info(string.format("[CONVOY ESCORT] %s failed: %s", op.operation_name or "?", reason))
    end

    ---Convoy arrived with enough vehicles: one tier for the destination, or supplies
    ---when it is already at tier 4 (same effect as a reinforcement convoy).
    ---@param op Operation
    ---@param destination ZoneHandler
    function OperationManager:onConvoyEscortArrived(op, destination)
        if (destination.level or 1) < 4 then
            destination.level = (destination.level or 1) + 1
            UnitHandler.updateZoneUnits(destination)
            destination:drawF10()
            trigger.action.outTextForCoalition(self.side, string.format("SITREP: Escorted convoy reached %s, the sector has reached operational tier %d/4",
                destination.name, destination.level), 10)
        else
            local supplies = Config.operations.upgrade_required_supplies or 300
            local cap = (Config.supplies.supplies_cap and Config.supplies.supplies_cap[destination.level or 1]) or supplies
            destination.local_supplies = math.min((destination.local_supplies or 0) + supplies, cap)
            destination:drawF10()
            trigger.action.outTextForCoalition(self.side, string.format("SITREP: Escorted convoy delivered %d supplies to %s",
                supplies, destination.name), 10)
        end
        trigger.action.outSoundForCoalition(self.side, "radio_beep3.ogg")
        MissionLogger:info(string.format("[CONVOY ESCORT] %s convoy arrived at %s", op.operation_name, destination.name))
    end

    ---One check of a running convoy escort. Returns false once the tracker can stop.
    ---@param op Operation
    ---@return boolean keep_running
    function OperationManager:convoyEscortTick(op)
        -- Cancelled, leader lost / left, completed: remove what was spawned
        if not self:isOperationActive(op) then
            self:cleanupConvoyEscort(op)
            return false
        end

        local cfg = heloEscortConfig()
        local now = timer.getTime()

        if not op.escorted_unit_names then
            local group = Group.getByName(op.convoy_group_name)
            local units = group and group:isExist() and group:getUnits() or {}
            local max_vehicles = cfg.max_convoy_vehicles or 6
            op.escorted_unit_names = {}
            for i, unit in ipairs(units) do
                if max_vehicles > 0 and i > max_vehicles then
                    unit:destroy()
                else
                    table.insert(op.escorted_unit_names, unit:getName())
                end
            end
            op.convoy_initial_count = #op.escorted_unit_names
            op.convoy_required_count = math.max(1, math.ceil(op.convoy_initial_count * (cfg.min_survival_ratio or 0.5)))
            if op.convoy_initial_count == 0 then
                self:failConvoyEscortOperation(op, "the convoy could not be formed")
                return false
            end
            holdConvoy(group)
        end

        local alive, lead = countConvoyAlive(op)
        if alive < (op.convoy_required_count or 1) or not lead then
            self:failConvoyEscortOperation(op, string.format("convoy destroyed (%d of %d vehicles left)", alive, op.convoy_initial_count or 0))
            return false
        end

        local destination = ZoneHandler.getFromName(op.convoy_destination_name)
        if not destination or destination.side ~= self.side then
            self:failConvoyEscortOperation(op, "convoy destination lost")
            return false
        end

        local lead_pos = lead:getPoint()
        local closest_escort = math.huge
        self:forEachParticipant(op, function(_, unit)
            closest_escort = math.min(closest_escort, mist.utils.get2DDist(unit:getPoint(), lead_pos))
        end)

        if not op.convoy_departed then
            if closest_escort <= (cfg.departure_radius or 3000) then
                op.convoy_departed = true
                op.convoy_stuck_since = nil
                op.convoy_deadline = now + (op.convoy_road_length or 0) / 1000 * (cfg.seconds_per_km or 150) + (cfg.extra_time or 600)
                TaskManager:ConvoyToPoint(lead:getGroup(), destination.zone.point)
                self:notifyParticipants(op, string.format("%s: escort on station, the convoy is rolling out to %s.",
                    op.operation_name, destination.name), 15, "radio_txrx.ogg")
            elseif now - (op.convoy_spawn_time or now) > (cfg.max_wait_time or 900) then
                self:failConvoyEscortOperation(op, "no escort joined the convoy")
                return false
            end
        else
            if destination:isPointInsideZone(lead_pos) then
                op.convoy_arrived = true
                self:onConvoyEscortArrived(op, destination)
                -- Rewards are handed out by the regular objective check
                self:checkObjectives()
                if self:isOperationActive(op) then
                    -- No participant left to reward
                    op.status = OperationStatus.COMPLETED
                    self:removeOperationMarker(op)
                    for i = #self.active_operations, 1, -1 do
                        if self.active_operations[i] == op then table.remove(self.active_operations, i) end
                    end
                end
                self:cleanupConvoyEscort(op)
                return false
            end

            if op.convoy_deadline and now > op.convoy_deadline then
                self:failConvoyEscortOperation(op, "convoy time limit expired")
                return false
            end

            if UnitHandler.checkConvoyMoving(lead:getGroup()) then
                op.convoy_stuck_since = nil
            elseif not op.convoy_stuck_since then
                op.convoy_stuck_since = now
            elseif now - op.convoy_stuck_since > (cfg.stuck_timeout or 300) then
                self:failConvoyEscortOperation(op, "convoy stuck en route")
                return false
            end

            if closest_escort <= (cfg.max_escort_distance or 10000) then
                op.convoy_escort_away_since = nil
            elseif not op.convoy_escort_away_since then
                op.convoy_escort_away_since = now
                self:notifyParticipants(op, string.format("%s: you are too far from the convoy, return to it.", op.operation_name), 10, "radio_txrx.ogg")
            elseif now - op.convoy_escort_away_since > (cfg.escort_distance_grace or 120) then
                self:failConvoyEscortOperation(op, "escort left the convoy")
                return false
            end

            local lead_2d = { x = lead_pos.x, y = lead_pos.z }
            for _, ambush in ipairs(op.convoy_ambushes or {}) do
                if not ambush.spawned and dist2D(lead_2d, ambush.point) <= (cfg.ambush_trigger_distance or 3000) then
                    self:spawnConvoyAmbush(op, ambush)
                end
            end
        end

        if now - (op.convoy_last_status or -math.huge) >= (cfg.status_interval or 30) then
            op.convoy_last_status = now
            self:forEachParticipant(op, function(unit_id, unit)
                trigger.action.outTextForUnit(unit_id, op.operation_name .. "\n" .. self:formatConvoyEscortStatus(op, unit), 10)
            end)
        end
        return true
    end
end