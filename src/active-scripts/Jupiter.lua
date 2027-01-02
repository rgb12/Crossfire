--[[
    Jupiter is desiged to help missions admins and developers by implementing tools directly in game.
]]
Jupiter = {}

-- Helper to get Color Enums safely
local function getSmokeColor(colorStr)
    local c = colorStr and colorStr:lower() or "red"
    if c == "green" then return trigger.smokeColor.Green
    elseif c == "white" then return trigger.smokeColor.White
    elseif c == "orange" then return trigger.smokeColor.Orange
    elseif c == "blue" then return trigger.smokeColor.Blue
    else return trigger.smokeColor.Red end
end

local function getFlareColor(colorStr)
    local c = colorStr and colorStr:lower() or "red"
    if c == "green" then return trigger.flareColor.Green
    elseif c == "white" then return trigger.flareColor.White
    elseif c == "yellow" then return trigger.flareColor.Yellow
    else return trigger.flareColor.Red end
end

local function getClosestZone(vec3)
    local closest_zone = nil
    local closest_dist = math.huge
    for _, zone in pairs(zones) do
        local dist = mist.utils.get2DDist(vec3, zone.zone.point)
        if dist < closest_dist then
            closest_dist = dist
            closest_zone = zone
        end
    end
    return closest_zone, closest_dist
end

Jupiter.user_ids = {}

function Jupiter:onEvent(event)
    -- Only handle Mark Added events
    if event.id == world.event.S_EVENT_MARK_CHANGE then

        local text = event.text
        local vec3 = event.pos
        local markId = event.idx
        MissionLogger:info(text)

        -- 1. Check for password if set
        if Config.jupiter_password and Config.jupiter_password ~= "" then
            local password_prefix = Config.jupiter_password .. "-"
            if text:sub(1, #password_prefix) ~= password_prefix then
                return
            else
                text = "-" .. text:sub(#password_prefix + 1)
            end
        end

        -- 2. Validation: Must have text and start with "-"
        if not text or text:sub(1, 1) ~= "-" then
            return
        end

        -- 3. Parse command and arguments.
        -- Colon-delimited params are preferred, e.g. "-explosion:300" or "-setxpmult:2:5".
        local args = {}
        if text:find(":") then
            for part in text:gmatch("[^:]+") do
                table.insert(args, part)
            end
        else
            for word in text:gmatch("%S+") do
                table.insert(args, word)
            end
        end

        local command = args[1] and args[1]:lower() or nil
        local param1 = args[2]
        local param2 = args[3]

        local cmd_executed = false

        if command == "-explosion" then
            local power = tonumber(param1) or 100 -- Default 100kg HE
            trigger.action.explosion(vec3, power)
            trigger.action.outText("Jupiter: Boom!", 5)
            cmd_executed = true

        elseif command == "-moab" then
            -- Full scripted MOAB blast at the marker (no XP awarded)
            local gz = { x = vec3.x, y = land.getHeight({ x = vec3.x, y = vec3.z }), z = vec3.z }
            moabDetonate(gz, nil, nil)
            trigger.action.outText("Jupiter: MOAB inbound!", 5)
            cmd_executed = true

        elseif command == "-smoke" then
            local color = getSmokeColor(param1)
            trigger.action.smoke(vec3, color)
            trigger.action.outText("Jupiter: Smoke marker deployed.", 5)
            cmd_executed = true

        elseif command == "-flare" then
            local color = getFlareColor(param1)
            local azimuth = 0
            trigger.action.signalFlare(vec3, color, azimuth)
            trigger.action.outText("Jupiter: Flare deployed.", 5)
            cmd_executed = true
        elseif command == "-levelup" then
            -- Level up the closest zone within 10km
            local closest_zone, dist = getClosestZone(vec3)
            if closest_zone and dist <= 10000 then
                closest_zone.level = closest_zone.level + 1
                UnitHandler.updateZoneUnits(closest_zone)
                closest_zone:drawF10()
                trigger.action.outText("Jupiter: Leveled up zone: "..closest_zone.name, 5)
                cmd_executed = true
            else
                trigger.action.outText("Jupiter: No zone found within 10km to level up.", 5)
            end
        elseif command == "-resetmission" then
            if PersistenceManager and PersistenceManager.enabled then
                PersistenceManager:deleteSaveFile()
                trigger.action.outText("Jupiter: Mission save file deleted. Restarting mission...", 5)
                timer.scheduleFunction(function ()
                    TheatreCommander:restartMission()
                end, nil, timer.getTime() + 5)
            end
        elseif command == "-restock" then
            WarehouseManager:handleIncomingSupplies(coalition.side.BLUE, {StockTypes.INITIAL})
            WarehouseManager:handleIncomingSupplies(coalition.side.RED, {StockTypes.INITIAL})
            cmd_executed = true
        elseif command == "-setlevel" then
            local level = tonumber(param1) or 1
            -- Set level of the closest zone within 10km
            local closest_zone, dist = getClosestZone(vec3)
            if closest_zone and dist <= 10000 then
                closest_zone.level = level
                UnitHandler.updateZoneUnits(closest_zone)
                closest_zone:drawF10()
                trigger.action.outText("Jupiter: Set zone "..closest_zone.name.." to level: "..level, 5)
                cmd_executed = true
            else
                trigger.action.outText("Jupiter: No zone found within 10km to set level.", 5)
            end
        elseif command == "-clearctldassets" then
            ctld.placed_assets = {}
            ctld.FARPs = {}
            trigger.action.outText("Jupiter: Cleared all CTLD cached placed assets.", 5)
            cmd_executed = true
        elseif command == "-spawncontainer" then
            local wanted_size = param1 and param1:lower() or "all"
            local side = coalition.side.BLUE
            if args[4] and args[4]:lower() == "red" then
                side = coalition.side.RED
            end

            local spawned_count = 0
            for _, size in ipairs(Config.ctld.supply_containers.sizes) do
                local part = ctld.findPartByName("supply_" .. size.id)
                if part and (wanted_size == "all" or wanted_size == size.id) then
                    local container = ctld.createSupplyContainer(part, tonumber(param2) or size.supplies, side)
                    ctld.spawnSupplyContainer(container, { x = vec3.x + spawned_count * 15, y = vec3.y, z = vec3.z })
                    spawned_count = spawned_count + 1
                end
            end

            if spawned_count > 0 then
                trigger.action.outText("Jupiter: Spawned "..spawned_count.." supply container(s).", 5)
                cmd_executed = true
            else
                trigger.action.outText("Jupiter: Usage -spawncontainer:<small, medium, large or all>:<supplies>:<blue or red>", 8)
            end
        elseif command == "-containers" then
            ctld.refreshSupplyContainers()
            local containers_text = "Jupiter: "..#ctld.supply_containers.." supply containers, "..#ctld.placed_assets.." CTLD assets"
            for _, container in ipairs(ctld.supply_containers) do
                local state = "not found"
                if container.carrier_id then
                    state = "in a helicopter"
                elseif container.is_on_ground then
                    state = "on the ground"
                elseif ctld.getContainerObject(container) then
                    state = "in a cargo bay or in the air"
                end

                local side_name = "BLUE"
                if container.side == coalition.side.RED then
                    side_name = "RED"
                end

                containers_text = containers_text .. string.format("\n%s #%d  |  %d  |  %s  |  %s", container.part.desc, container.number, container.supplies, side_name, state)
            end
            MissionLogger:info(containers_text)
            trigger.action.outText(containers_text, 25)
            cmd_executed = true
        elseif command == "-clearcontainers" then
            for i = #ctld.supply_containers, 1, -1 do
                if not ctld.supply_containers[i].carrier_id then
                    ctld.removeSupplyContainer(ctld.supply_containers[i])
                end
            end
            ctld.drawSupplyContainers()
            trigger.action.outText("Jupiter: Removed all supply containers on the map.", 5)
            cmd_executed = true
        elseif command == "-ctldlimit" then
            Config.ctld.max_placed_assets = tonumber(param1) or 500
            trigger.action.outText("Jupiter: CTLD asset limit set to "..Config.ctld.max_placed_assets..", "..#ctld.placed_assets.." used.", 5)
            cmd_executed = true
        elseif command == "-upgradeop" then
            local closest_zone, dist = getClosestZone(vec3)
            if closest_zone and dist <= 10000 and closest_zone.side ~= coalition.side.NEUTRAL then
                local manager = (closest_zone.side == coalition.side.BLUE) and TheatreCommander.blue_op_manager or TheatreCommander.red_op_manager
                local operation = nil
                if param1 and param1:lower() == "airdrop" then
                    operation = manager:createAIRDROPOperation(closest_zone)
                else
                    operation = manager:createREINFORCEMENTOperation(closest_zone)
                end
                table.insert(manager.available_operations, 1, operation)
                CommandHandler.requestMenuRefresh(closest_zone.side)
                trigger.action.outText("Jupiter: Added "..operation.type.." operation "..operation.operation_name.." ("..operation.code..") at "..closest_zone.name..".", 10)
                cmd_executed = true
            else
                trigger.action.outText("Jupiter: No friendly or enemy zone found within 10km for an upgrade operation.", 5)
            end
        elseif command == "-logstats" then
            MissionLogger:info(stats)
            cmd_executed = true
        elseif command == "-discover" then
            -- Add all zones to discovered_zones within radius
            local radius = tonumber(param1) or 10000 -- Default 10km radius
            if type(param1) == "string" and param1:lower() == "all" then
                radius = math.huge
            end
            for _, zone in pairs(zones) do
                if mist.utils.get2DDist(vec3, zone.zone.point) <= radius then
                    if not utils.tableContains(stats.blue_discovered_zones,zone.name) then
                        table.insert(stats.blue_discovered_zones,zone.name)
                        zone:drawF10()
                        CommandHandler.requestMenuRefresh(coalition.side.BLUE)
                        cmd_executed = true
                    elseif not utils.tableContains(stats.red_discovered_zones,zone.name) then
                        table.insert(stats.red_discovered_zones,zone.name)
                        zone:drawF10()
                        CommandHandler.requestMenuRefresh(coalition.side.RED)
                        cmd_executed = true
                        -- trigger.action.outTextForCoalition(unit_coalition, "Recon reports newly detected targets in: "..zone.name,15)
                    end
                end
            end
        elseif command == "-dispatch" then
            AICommander:evaluateAITasks(coalition.side.BLUE)
            AICommander:evaluateAITasks(coalition.side.RED)
            cmd_executed = true
        elseif command == "-save" then
            PersistenceManager:saveMissionToFile()
            PersistenceManager:saveUserDataToFile()
            trigger.action.outText("Jupiter: Mission saved.", 15)
            cmd_executed = true
        elseif command == "-sendattackconvoy" then
            local closest_zone, dist = getClosestZone(vec3)
            if closest_zone and dist <= 10000 then
                TaskManager:initiateAITask(AITaskTypes.ATTACK_CONVOY,closest_zone.side,true,nil,closest_zone,true)
                cmd_executed = true
            else
                trigger.action.outText("Jupiter: No zone found within 10km for Attack Convoy tasking.", 5)
            end
        elseif command == "-sendrhelo" then
              local closest_zone, dist = getClosestZone(vec3)
            if closest_zone and dist <= 10000 then
                local from_z,_ = closest_zone:getClosestZone(closest_zone.side,nil,{ZoneTypes.LOGISTICS},true)
                if from_z then
                    MissionLogger:info(from_z.name)
                    TaskManager:initiateAITask(AITaskTypes.REINFORCEMENT_HELO,closest_zone.side,false,closest_zone,from_z,true)
                    cmd_executed = true
                end
            else
                trigger.action.outText("Jupiter: No zone found within 10km for Attack Convoy tasking.", 5)
            end
        elseif command == "-sendmajoroffensive" then
            local side_arg = param1 and param1:lower() or "both"
            local function launch(side)
                AICommander:launchOffensive(side, true)
            end
            if side_arg == "blue" then
                launch(coalition.side.BLUE)
                trigger.action.outText("Jupiter: BLUFOR major offensive launched.", 5)
            elseif side_arg == "red" then
                launch(coalition.side.RED)
                trigger.action.outText("Jupiter: REDFOR major offensive launched.", 5)
            else
                launch(coalition.side.BLUE)
                launch(coalition.side.RED)
                trigger.action.outText("Jupiter: BLUFOR and REDFOR major offensives launched.", 5)
            end
            cmd_executed = true
        elseif command == "-addunclaimedxp" then
            local xp_to_add = tonumber(param1) or 1000
            local volS = {
                id = world.VolumeType.SPHERE,
                params = { point = vec3, radius = 500 }
            }
            local players_found = 0
            local total_units = 0
            local function addUnclaimedXPToPlayer(obj)
                total_units = total_units + 1
                if obj and obj:isExist() and obj.getPlayerName and obj:getPlayerName() then
                    local user = ExperienceManager:fetchUser(obj)
                    if user then
                        user.unclaimed_xp = (user.unclaimed_xp or 0) + xp_to_add
                        trigger.action.outTextForUnit(obj:getID(), string.format("Jupiter: +%d unclaimed XP (now %d).", xp_to_add, user.unclaimed_xp), 10)
                        players_found = players_found + 1
                    end
                end
                return true
            end

            world.searchObjects({Object.Category.UNIT}, volS, addUnclaimedXPToPlayer)
            MissionLogger:info(string.format("Jupiter -addunclaimedxp: Found %d units, %d were players", total_units, players_found))
            trigger.action.outText(string.format("Jupiter: Added %d unclaimed XP to %d players within 500m.", xp_to_add, players_found), 5)
            cmd_executed = true
        elseif command == "-additemwarehouse" then
            local item_flag = param1
            local quantity = tonumber(args[3]) or 10
            if item_flag then
                for _, zone in pairs(zones) do
                    if mist.utils.get2DDist(vec3, zone.zone.point) <= 2000 and zone.zone_type == ZoneTypes.AIRBASE then
                        local airbase = Airbase.getByName(zone.airbase_name)
                        if airbase then
                            local wh = airbase:getWarehouse()
                            wh:addItem(item_flag, quantity)
                        end
                        trigger.action.outText("Jupiter: Added "..quantity.." of "..item_flag.." to "..zone.airbase_name.." warehouse.", 5)
                        cmd_executed = true
                    end
                end
            end
        elseif command == "-tick" then
            TheatreCommander:tick_15s(false)
            TheatreCommander:tick_1m()
            TheatreCommander:tick_5m()
            TheatreCommander:tick_10m()
            cmd_executed = true
        elseif command == "-profiler" then
            if Profiler and Profiler.markCommand then
                Profiler.markCommand(param1)
                cmd_executed = true
            end
        elseif command == "-eras" then
            trigger.action.outText("Jupiter: selected eras are "..mist.utils.tableShow(Config.era_system.eras_selected), 5)
            cmd_executed = true
        elseif command == "-listtriggerzones" then
            local zone_names = {}
            for k, v in ipairs(env.mission.triggers.zones) do
                table.insert(zone_names, v.name)
            end
            MissionLogger:info(zone_names)
            trigger.action.outText(mist.utils.tableShow(zone_names),25)
            cmd_executed = true
        elseif command == "-getwarehouse" then
            -- param1 = Airbases.Caucasus.Beslan
            if param1 then
                local airbase = Airbase.getByName(param1)
                if airbase then
                    local wh = airbase:getWarehouse():getInventory()
                    MissionLogger:info(wh)
                    trigger.action.outText("Jupiter: warehouse inventory logged", 5)
                    trigger.action.outText(mist.utils.tableShow(wh),25)
                    cmd_executed = true
                else
                    trigger.action.outText("Jupiter: No airbase found for airbase "..param1, 5)
                end
            end
            if not cmd_executed then
                for _, zone in pairs(zones) do
                    if mist.utils.get2DDist(vec3, zone.zone.point) <= 2000 and zone.zone_type == ZoneTypes.AIRBASE then
                        local airbase = Airbase.getByName(zone.airbase_name)
                        if airbase then
                            local wh = airbase:getWarehouse():getInventory()
                            MissionLogger:info("Warehouse inventory for "..zone.airbase_name..":")
                            MissionLogger:info(wh)
                            trigger.action.outText("Jupiter: .."..zone.name.." warehouse inventory", 5)
                            trigger.action.outText(mist.utils.tableShow(wh),25)
                            cmd_executed = true
                        end
                    end
                end
            end

        elseif command == "-logzones" then
            MissionLogger:info(zones)
            cmd_executed = true
        elseif command == "-logenroutes" then
            MissionLogger:info(EnrouteManager.enroutes)
            cmd_executed = true
        elseif command == "-logtriggerzones" then
            local zone_names = {}
            for k, v in ipairs(env.mission.triggers.zones) do
                table.insert(zone_names, v.name)
            end
            MissionLogger:info(zone_names)
            cmd_executed = true
        elseif command == "-activeunits" then
            local b_gr = coalition.getGroups(coalition.side.BLUE)
            local r_gr = coalition.getGroups(coalition.side.RED)

            local units = 0
            for _,gr in pairs(b_gr) do
                if gr and gr.isExist and gr:isExist() then
                    units = units + #gr:getUnits()
                end
            end
            for _,gr in pairs(r_gr) do
                if gr and gr.isExist and gr:isExist() then
                    units = units + #gr:getUnits()
                end
            end

            trigger.action.outText("Active groups: "..#b_gr+#r_gr.."\nActive units: "..units,15)
            cmd_executed = true

        elseif command == "-airkill" then
            local radius = tonumber(param1) or 5000 -- Default 5000m radius
            local count = 0

            -- Define search volume
            local volS = {
                id = world.VolumeType.SPHERE,
                params = { point = vec3, radius = radius }
            }

            -- Callback function to destroy found objects
            local function killObject(obj, val)
                if obj and obj:isExist() and obj:inAir() then
                    obj:destroy()
                    count = count + 1
                end
                return true
            end

            world.searchObjects({Object.Category.UNIT,Object.Category.STATIC}, volS, killObject)

            trigger.action.outText(string.format("Jupiter: Destroyed %d airborne objects in %dm radius.", count, radius), 5)
            cmd_executed = true
        elseif command == "-destroy" then
            local radius = tonumber(param1) or 5000 -- Default 5000m radius
            local count = 0

            -- Define search volume
            local volS = {
                id = world.VolumeType.SPHERE,
                params = { point = { x = vec3.x, y = land.getHeight({ x = vec3.x, y = vec3.z }), z = vec3.z }, radius = radius }
            }

            -- Callback function to destroy found objects
            local function killObject(obj, val)
                if obj and obj:isExist() and not (obj.getPlayerName and obj:getPlayerName()) then
                    local object_name = obj:getName()
                    obj:destroy()
                    ctld.handleContainerDestroyed(object_name)
                    count = count + 1
                end
                return true
            end

            world.searchObjects({Object.Category.UNIT,Object.Category.STATIC,Object.Category.CARGO}, volS, killObject)

            trigger.action.outText(string.format("Jupiter: Destroyed %d objects in %dm radius.", count, radius), 5)
            cmd_executed = true
        elseif command == "-sendcas" then
            local side_sending = coalition.side.BLUE
            if param1 == "blue" then
                side_sending = coalition.side.BLUE
            elseif param1 == "red" then
                side_sending = coalition.side.RED
            end
            local closest_zone, dist = getClosestZone(vec3)
            if closest_zone and dist <= 10000 and side_sending ~= closest_zone.side then
                TaskManager:initiateAITask(AITaskTypes.CAS,side_sending,true,closest_zone,nil,true)
                cmd_executed = true
            else
                trigger.action.outText("Jupiter: No zone found within 10km for CAS tasking.", 5)
            end
        elseif command == "-queue" then
            local task_type ---@type AITaskTypes?
            if param1 then
                local wanted = param1:upper():gsub("^%s+", ""):gsub("%s+$", "")
                for key, value in pairs(AITaskTypes) do
                    if wanted == key or wanted == value then
                        task_type = value
                        break
                    end
                end
            end
            if not task_type then
                trigger.action.outText("Jupiter: Usage -queue:<task> (e.g. cas, sead, recon, strike; marker on a friendly airbase).", 5)
            else
                local airbase, dist = getClosestZone(vec3)
                if airbase and dist <= 10000 and airbase.zone_type == ZoneTypes.AIRBASE
                and (airbase.side == coalition.side.BLUE or airbase.side == coalition.side.RED) then
                    local side = airbase.side
                    ---@cast side coalition.side
                    local target = airbase:getClosestZone(utils.getEnemyCoalition(side))
                    if target then
                        local flight = AICommander:planFlight(side, task_type, target, airbase)
                        flight.departure_zone = airbase
                        flight.pin_departure = true
                        local manager = (side == coalition.side.BLUE) and TheatreCommander.blue_op_manager or TheatreCommander.red_op_manager
                        manager:syncEscortOperations()
                        trigger.action.outText(string.format("Jupiter: Queued %s from %s to %s.", task_type, airbase.name, target.name), 5)
                        cmd_executed = true
                    else
                        trigger.action.outText("Jupiter: No enemy zone found to target.", 5)
                    end
                else
                    trigger.action.outText("Jupiter: No friendly airbase found within 10km of marker.", 5)
                end
            end
        elseif command == "-sendjtac" then
            local closest_zone, dist = getClosestZone(vec3)
            if closest_zone and dist <= 10000 then
                TaskManager:initiateAITask(AITaskTypes.JTAC,coalition.side.BLUE,true,closest_zone,nil,true)
                cmd_executed = true
            else
                trigger.action.outText("Jupiter: No zone found within 10km for JTAC tasking.", 5)
            end
        elseif command == "-sendconvoy" then
            local closest_zone, dist = getClosestZone(vec3)
            if closest_zone and dist <= 10000 then
                local enemy_zone = closest_zone:getClosestZone(utils.getEnemyCoalition(closest_zone.side))
                if not enemy_zone then return end

                TaskManager:initiateAITask(AITaskTypes.ATTACK_CONVOY,enemy_zone.side,true,closest_zone,enemy_zone,true)
                cmd_executed = true
            else
                trigger.action.outText("Jupiter: No zone found within 10km for JTAC tasking.", 5)
            end

            cmd_executed = true
        elseif command == "-sendstrike" then
            local side_sending = coalition.side.BLUE
            if param1 == "blue" then
                side_sending = coalition.side.BLUE
            elseif param1 == "red" then
                side_sending = coalition.side.RED
            end
            local closest_zone, dist = getClosestZone(vec3)
            if closest_zone and dist <= 10000 then
                TaskManager:initiateAITask(AITaskTypes.STRIKE,side_sending,true,closest_zone,nil,true)
                cmd_executed = true
            else
                trigger.action.outText("Jupiter: No zone found within 10km for Strike tasking.", 5)
            end
        elseif command == "-sendsead" then
            local closest_zone, dist = getClosestZone(vec3)
            if closest_zone and dist <= 10000 then
                TaskManager:initiateAITask(AITaskTypes.SEAD,coalition.side.BLUE,true,closest_zone,nil,true)
                cmd_executed = true
            else
                trigger.action.outText("Jupiter: No zone found within 10km for SEAD tasking.", 5)
            end
        elseif command == "-sendcap" then
            local closest_zone, dist = getClosestZone(vec3)
            if closest_zone and dist <= 10000 then
                TaskManager:initiateAITask(AITaskTypes.CAP,coalition.side.BLUE,true,closest_zone,nil,true)
                cmd_executed = true
            else
                trigger.action.outText("Jupiter: No zone found within 10km for CAP tasking.", 5)
            end
        elseif command == "-sendawacs" then
            local closest_zone, dist = getClosestZone(vec3)
            if closest_zone and dist <= 10000 then
                TaskManager:initiateAITask(AITaskTypes.AWACS,coalition.side.BLUE,true,nil,closest_zone,true)
                cmd_executed = true
            else
                trigger.action.outText("Jupiter: No zone found within 10km for AWACS tasking.", 5)
            end
        elseif command == "-sendrecon" then
            local closest_zone, dist = getClosestZone(vec3)
            if closest_zone and dist <= 10000 then
                TaskManager:initiateAITask(AITaskTypes.RECON,coalition.side.BLUE,true,closest_zone,nil,true)
                cmd_executed = true
            else
                trigger.action.outText("Jupiter: No zone found within 10km for Recon tasking.", 5)
            end
        elseif command == "-regenops" then
            TheatreCommander.blue_op_manager:forceRegenerateOperations()
            TheatreCommander.red_op_manager:forceRegenerateOperations()
            trigger.action.outText("Jupiter: Operations regenerated.",5)
            cmd_executed = true
        elseif command == "-sendresupply" then
            TheatreCommander.sendWarehouseResupply(coalition.side.BLUE,false)
            TheatreCommander.sendWarehouseResupply(coalition.side.RED,false)
            cmd_executed = true
        elseif command == "-spawntanker" then
            local zone = ZoneHandler.getFromName("VAZIANI")
            TaskManager:initiateAITask(AITaskTypes.TANKER, coalition.side.BLUE, false, nil,zone , true)
            cmd_executed = true
        elseif command == "-resupply" then
            if param1 == "help" then
                trigger.action.outText(mist.utils.tableShow(StockTypes),25)
                cmd_executed = true
            else
                local stocktype_num = tonumber(param1) or 1
                local closest_zone, dist = getClosestZone(vec3)
                if closest_zone and dist <= 10000 and (closest_zone.zone_type == ZoneTypes.AIRBASE or closest_zone.zone_type == ZoneTypes.FARP
                    or closest_zone.zone_type == ZoneTypes.ROADBASE) then

                    if (closest_zone.zone_type == ZoneTypes.FARP or closest_zone.zone_type == ZoneTypes.ROADBASE) and closest_zone.linked_farp then
                        WarehouseManager:attributeAirbaseStock(closest_zone.linked_farp,closest_zone.side,{stocktype_num})
                    elseif closest_zone.zone_type == ZoneTypes.AIRBASE then
                        WarehouseManager:attributeAirbaseStock(closest_zone.airbase_name,closest_zone.side,{stocktype_num})
                    end
                    cmd_executed = true
                    trigger.action.outText("Jupiter: Resupply completed", 5)
                else
                    trigger.action.outText("Jupiter: No airbase found within 10km for giving stock.", 5)
                end
            end
        elseif command == "-addsupplies" then
            local added_supplies = tonumber(param1) or 1000
            local closest_zone, dist = getClosestZone(vec3)
            if closest_zone and dist <= 10000 then
                closest_zone.local_supplies = closest_zone.local_supplies + added_supplies
                cmd_executed = true
                trigger.action.outText("Jupiter: Added "..added_supplies.." to "..closest_zone.name, 5)
            else
                trigger.action.outText("Jupiter: No zone found within 10km for capture.", 5)
            end
        elseif command == "-capture" then
            local closest_zone, dist = getClosestZone(vec3)
            if closest_zone and dist <= 10000 then
                closest_zone:capture(param1 == "red" and coalition.side.RED or coalition.side.BLUE)
                cmd_executed = true
            else
                trigger.action.outText("Jupiter: No zone found within 10km for capture.", 5)
            end
        elseif command == "-addxp" then
            local xp_to_add = tonumber(param1) or 1000
            -- Find all players within 500m of the marker
            local volS = {
                id = world.VolumeType.SPHERE,
                params = { point = vec3, radius = 500 }
            }
            local players_found = 0
            local total_units = 0
            local function addXPToPlayer(obj, val)
                total_units = total_units + 1
                if obj and obj:isExist() and obj.getPlayerName and obj:getPlayerName() then
                    local player_name = obj:getPlayerName()
                    if player_name then
                        local user = ExperienceManager:fetchUser(obj)
                        if user then
                            if ExperienceManager:addXP(user, xp_to_add) then
                                trigger.action.outTextForUnit(obj:getID(), string.format("Jupiter: You have been awarded %d XP!", xp_to_add), 10)
                                players_found = players_found + 1
                            end
                        end
                    end
                end
                return true
            end

            world.searchObjects({Object.Category.UNIT}, volS, addXPToPlayer)
            MissionLogger:info(string.format("Jupiter -addxp: Found %d units, %d were players", total_units, players_found))
            trigger.action.outText(string.format("Jupiter: Added %d XP to %d players within 500m. (Found %d units total)", xp_to_add, players_found, total_units), 5)
            cmd_executed = true
        elseif command == "-replace" then
            local group_name = param1
            local force = param2 and param2:lower() == "force"
            local group = group_name and Group.getByName(group_name)

            local template, country_id, group_category
            local category_ids = {
                plane = Group.Category.AIRPLANE, helicopter = Group.Category.HELICOPTER,
                vehicle = Group.Category.GROUND, ship = Group.Category.SHIP,
            }
            for _, coalition_data in pairs(env.mission.coalition) do
                for _, country_data in pairs(coalition_data.country or {}) do
                    for category_name, category_id in pairs(category_ids) do
                        local category_table = country_data[category_name]
                        for _, group_data in pairs(category_table and category_table.group or {}) do
                            if group_data.name == group_name then
                                template = mist.utils.deepCopy(group_data)
                                country_id, group_category = country_data.id, category_id
                            end
                        end
                    end
                end
            end

            -- Script-spawned groups (zones, CTLD, tasks) aren't in env.mission: copy the live units instead
            if not template and group and group:isExist() then
                template = { name = group_name, units = {} }
                country_id, group_category = group:getUnit(1):getCountry(), group:getCategory()
                for _, live_unit in ipairs(group:getUnits()) do
                    table.insert(template.units, {
                        type = live_unit:getTypeName(), name = live_unit:getName(),
                        unitId = live_unit:getID(), skill = "Excellent",
                    })
                end
            end

            local is_air = group_category == Group.Category.AIRPLANE or group_category == Group.Category.HELICOPTER
            local error_msg
            if not (group and group:isExist() and template) then
                error_msg = "no active group named '" .. tostring(group_name) .. "'"
            end

            local alive_units, inventories, players_on_deck = {}, {}, 0
            local live_shift_x, live_shift_z -- current position -> marker
            for _, unit_data in ipairs(not error_msg and template.units or {}) do
                local unit = Unit.getByName(unit_data.name)
                if unit_data.skill == "Client" or unit_data.skill == "Player" then
                    error_msg = "player slots can't be respawned"
                elseif unit and unit:isExist() then
                    local position = unit:getPosition()
                    -- The first surviving unit lands on the marker, the others keep their spacing to it
                    if not live_shift_x then
                        live_shift_x, live_shift_z = vec3.x - position.p.x, vec3.z - position.p.z
                    end
                    unit_data.x, unit_data.y = position.p.x + live_shift_x, position.p.z + live_shift_z
                    ---@diagnostic disable-next-line: deprecated
                    local heading = math.atan2(position.x.z, position.x.x) % (2 * math.pi)
                    unit_data.heading, unit_data.psi = heading, -heading
                    if is_air then
                        unit_data.alt, unit_data.alt_type = position.p.y, "BARO"
                        unit_data.speed = mist.vec.mag(unit:getVelocity())
                    end

                    local surface = land.getSurfaceType({ x = unit_data.x, y = unit_data.y })
                    if group_category == Group.Category.SHIP and surface ~= land.SurfaceType.WATER then
                        error_msg = unit_data.name .. " would end up out of open water"
                    elseif group_category == Group.Category.GROUND
                    and (surface == land.SurfaceType.WATER or surface == land.SurfaceType.SHALLOW_WATER) then
                        error_msg = unit_data.name .. " would end up in water"
                    end

                    -- Units with a deck/warehouse: keep the stock, and don't drown parked players
                    local unit_airbase = Airbase.getByName(unit_data.name)
                    if unit_airbase and unit_airbase:getWarehouse() then
                        inventories[unit_data.name] = unit_airbase:getWarehouse():getInventory()
                        world.searchObjects(Object.Category.UNIT,
                            { id = world.VolumeType.SPHERE, params = { point = position.p, radius = 400 } },
                            function(parked_unit)
                                if parked_unit:getPlayerName() and not parked_unit:inAir() then
                                    players_on_deck = players_on_deck + 1
                                end
                                return true
                            end)
                    end
                    table.insert(alive_units, unit_data)
                end
            end
            if not error_msg and #alive_units == 0 then error_msg = "group has no surviving units" end
            if not error_msg and players_on_deck > 0 and not force then
                error_msg = players_on_deck .. " player(s) parked on deck would be destroyed, add :force to proceed"
            end

            if error_msg then
                trigger.action.outText("Jupiter: cannot replace group: " .. error_msg, 10)
            else
                template.units = alive_units
                template.x, template.y = alive_units[1].x, alive_units[1].y
                template.lateActivation, template.start_time = false, 0

                -- Drop route but keep only the first waypoint it carries the start tasks such as
                -- TACAN/ICLS/Link4 beacons and options)
                local start_point = template.route and template.route.points and template.route.points[1]
                if start_point then
                    start_point.x, start_point.y = template.x, template.y
                    start_point.ETA, start_point.ETA_locked = 0, false
                    if is_air then
                        -- Respawn airborne instead of on the editor's airfield/ramp
                        start_point.type, start_point.action = "Turning Point", "Turning Point"
                        start_point.airdromeId, start_point.helipadId, start_point.linkUnit = nil, nil, nil
                        start_point.alt, start_point.alt_type = alive_units[1].alt, "BARO"
                    end
                    template.route.points = { start_point }
                end

                group:destroy()
                timer.scheduleFunction(function()
                    coalition.addGroup(country_id, group_category, template)
                    timer.scheduleFunction(function()
                        for unit_name, inventory in pairs(inventories) do
                            local new_airbase = Airbase.getByName(unit_name)
                            local warehouse = new_airbase and new_airbase:getWarehouse()
                            if warehouse then
                                local new_inventory = warehouse:getInventory()
                                for _, item_category in ipairs({ "weapon", "aircraft" }) do
                                    for item_name in pairs(new_inventory[item_category] or {}) do
                                        if not (inventory[item_category] and inventory[item_category][item_name]) then
                                            warehouse:setItem(item_name, 0)
                                        end
                                    end
                                    for item_name, count in pairs(inventory[item_category] or {}) do
                                        warehouse:setItem(item_name, count)
                                    end
                                end
                                for liquid_type, amount in pairs(inventory.liquids or {}) do
                                    warehouse:setLiquidAmount(tonumber(liquid_type), amount)
                                end
                            else
                                MissionLogger:error("Jupiter -replace: warehouse of " .. unit_name .. " not found after respawn")
                            end
                        end
                    end, nil, timer.getTime() + 1)
                end, nil, timer.getTime() + 1)

                trigger.action.outText("Jupiter: " .. group_name .. " replaced at marker.", 10)
                cmd_executed = true
            end
        elseif command == "-setxpmult" then
            local multiplier = tonumber(param1)
            local time = tonumber(param2) or 5
            if not multiplier then
                trigger.action.outText("Jupiter: Invalid multiplier. Usage: -setxpmult:<number>:<time>", 8)
            else
                ExperienceManager.xp_multiplier = math.max(multiplier,1)
                timer.scheduleFunction(function ()
                    ExperienceManager.xp_multiplier = 1
                    trigger.action.outText("XP multiplier ended!",10)
                end,nil,timer.getTime()+(time*60)) -- time given in minutes
                trigger.action.outText("XP multiplier (x"..multiplier..") active for "..time.." minutes!",10)
                cmd_executed=true
            end
        else
            trigger.action.outText("Jupiter: unknown command",5)
        end


        if cmd_executed then
            trigger.action.removeMark(markId)
        end

    end
end

-- Register the event handler
world.addEventHandler(Jupiter)
--trigger.action.outText("< Jupiter Command Handler Loaded >", 3)
