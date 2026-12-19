CommandHandler = {}
do
    local player_cooldowns = {}

    CommandHandler.jtac_main_submenu = nil
    CommandHandler.tasking_main_submenu = nil

    -- Track group menus: group_menus[group_id] = { {path=..., type=...}, ... }
    CommandHandler.group_menus = {}
    CommandHandler.temp_select_menu = {}

    CommandHandler.destroy_page = 1

    -- On-Demand nearest roadbase illumination logic:
    ---@param group_id number
    ---@param side coalition.side
    function CommandHandler.illuminateNearestRoadbase(group_id, side)
        ---@type RoadbaseZone|nil
        local best_zone = nil
        local best_dist = Config.roadbase.illumination.max_request_range

        -- Find any live unit in this group to measure distance from
        local ref_pos = nil
        for _, u in ipairs(coalition.getPlayers(side) or {}) do
            if u and u:isExist() then
                local g = u:getGroup()
                if g and g:getID() == group_id then
                    ref_pos = u:getPoint()
                    break
                end
            end
        end

        if not ref_pos then
            trigger.action.outTextForGroup(group_id, "Unable to determine aircraft position.", 8)
            return
        end

        for _, z in ipairs(zones or {}) do
            if z.zone_type == ZoneTypes.ROADBASE and z.side == side then
                ---@cast z RoadbaseZone
                if z.runway_quad and #z.runway_quad == 4 then
                    local dx = z.zone.point.x - ref_pos.x
                    local dz = z.zone.point.z - ref_pos.z
                    local dist = math.sqrt(dx * dx + dz * dz)
                    if dist < best_dist then
                        best_dist = dist
                        best_zone = z
                    end
                end
            end
        end

        if not best_zone then
            trigger.action.outTextForGroup(group_id, "No friendly roadbase within " .. math.floor(Config.roadbase.illumination.max_request_range / 1000) .. " km to illuminate.", 8)
            trigger.action.outSoundForGroup(group_id, "Radio squelch.ogg")
            return
        end

        local now = timer.getTime()
        if best_zone._last_illum_time and (now - best_zone._last_illum_time) < Config.roadbase.illumination.cooldown then
            trigger.action.outTextForGroup(group_id, best_zone.name .. " runway is already illuminated.", 8)
            trigger.action.outSoundForGroup(group_id, "Radio squelch.ogg")
            return
        end
        best_zone._last_illum_time = now

        -- Launch a flare every ~flare_spacing meters. Depends on the runway_length, defined in scenarios.lua:
        local quad = best_zone.runway_quad
        local q1, q2, q3, q4 = quad[1], quad[2], quad[3], quad[4]
        local start_mid = { x = (q1.x + q2.x) * 0.5, z = (q1.z + q2.z) * 0.5 }
        local end_mid   = { x = (q3.x + q4.x) * 0.5, z = (q3.z + q4.z) * 0.5 }

        local rwy_len = best_zone.runway_length or 1000
        local num_flares = math.max(Config.roadbase.illumination.min_flares, math.ceil(rwy_len / Config.roadbase.illumination.flare_spacing))

        for i = 0, num_flares - 1 do
            local t = i / (num_flares - 1)
            local px = start_mid.x + (end_mid.x - start_mid.x) * t
            local pz = start_mid.z + (end_mid.z - start_mid.z) * t
            local ground_y = land.getHeight({ x = px, y = pz })
            trigger.action.illuminationBomb({ x = px, y = ground_y + Config.roadbase.illumination.flare_height_agl, z = pz }, Config.roadbase.illumination.flare_power)
        end

        trigger.action.outTextForGroup(group_id, "Illumination flares deployed over " .. best_zone.name .. " (" .. (best_zone.runway_label or "RWY") .. ").", 10)
        trigger.action.outSoundForGroup(group_id, "radio_txrx.ogg")
    end


    ---@param target_unit_name string
    ---@return table|nil
    local function getNavalNavaids(target_unit_name)
        for _, coal_data in pairs((env.mission and env.mission.coalition) or {}) do
            for _, ctry in pairs(coal_data.country or {}) do
                for _, grp in pairs((ctry.ship and ctry.ship.group) or {}) do
                    local matched_unit = nil
                    for _, u in pairs(grp.units or {}) do
                        if u.name == target_unit_name then
                            matched_unit = u
                            break
                        end
                    end

                    if matched_unit then
                        local info = {
                            atc = matched_unit.frequency and string.format("%.3f MHz", matched_unit.frequency / 1e6) or nil,
                            tacan = nil,
                            icls = nil,
                            link4 = nil,
                            acls = false,
                        }

                        local wp1 = grp.route and grp.route.points and grp.route.points[1]
                        local tasks = wp1 and wp1.task and wp1.task.params and wp1.task.params.tasks or {}
                        for _, t in pairs(tasks) do
                            if type(t) == "table" and t.enabled ~= false and t.params and t.params.action then
                                local act = t.params.action
                                local p = act.params or {}
                                if p.unitId == nil or tonumber(p.unitId) == tonumber(matched_unit.unitId) then
                                    if act.id == "ActivateBeacon" and p.channel then
                                        local mode = p.modeChannel or "X"
                                        local cs = (p.callsign and p.callsign ~= "") and (" (" .. p.callsign .. ")") or ""
                                        info.tacan = tostring(p.channel) .. mode .. cs
                                    elseif act.id == "ActivateICLS" and p.channel then
                                        info.icls = "Ch " .. tostring(p.channel)
                                    elseif act.id == "ActivateLink4" and p.frequency then
                                        local freq_mhz = p.frequency > 10000 and (p.frequency / 1e6) or p.frequency
                                        info.link4 = string.format("%.1f MHz", freq_mhz)
                                    elseif act.id == "ActivateACLS" then
                                        info.acls = true
                                    end
                                end
                            end
                        end
                        return info
                    end
                end
            end
        end
        return nil
    end


    ---@param group_id number
    ---@param side coalition.side
    function CommandHandler.showCommsInfo(group_id, side)
        local lines = { "COMMS & FREQUENCIES\n" }

        -- 1. Active AWACS (Dynamic)
        local found_awacs = false
        for group_name, orbit in pairs(TaskManager.AWACSOrbitArea or {}) do
            if orbit and orbit.side == side then
                local grp = Group.getByName(group_name)
                if grp and grp:isExist() then
                    found_awacs = true
                    local status = orbit.on_station and "On Station" or "Enroute"
                    table.insert(lines, string.format("AWACS (%s): %.2f MHz AM", status, orbit.frequency or 0))
                end
            end
        end
        if not found_awacs then
            table.insert(lines, "AWACS: None active")
        end

        table.insert(lines, "")

        -- 2. Active Tanker Sectors (Dynamic)
        local found_tanker = false
        for _, sector in pairs(TaskManager.TankerSectors or {}) do
            if sector and sector.active and sector.side == side then
                found_tanker = true
                local drogue_freq = sector.frequencies[TankerRoles.DROGUE] or 0
                local drogue_tcn  = sector.tacan[TankerRoles.DROGUE] or 0
                if sector.boom_capable == false then
                    table.insert(lines, string.format("Tanker Sector #%d: Drogue %.2f MHz AM | TCN %dX",
                        sector.serial or 1, drogue_freq, drogue_tcn))
                else
                    local boom_freq = sector.frequencies[TankerRoles.BOOM] or 0
                    local boom_tcn  = sector.tacan[TankerRoles.BOOM] or 0
                    table.insert(lines, string.format("Tanker Sector #%d: Drogue %.2f MHz AM (%dX) | Boom %.2f MHz AM (%dX)",
                        sector.serial or 1, drogue_freq, drogue_tcn, boom_freq, boom_tcn))
                end
            end
        end
        if not found_tanker then
            table.insert(lines, "Tankers: None active")
        end

        -- 3. Friendly Carriers & LHA (ATC, TACAN, ICLS, Link-4, ACLS)
        if side == coalition.side.BLUE then
            local ships = {}
            if Config.carrier_setup and Config.carrier_setup.enabled then
                if Config.carrier_setup.carrier_unit_name then
                    table.insert(ships, Config.carrier_setup.carrier_unit_name)
                end
                if Config.carrier_setup.supercarrier_unit_name then
                    table.insert(ships, Config.carrier_setup.supercarrier_unit_name)
                end
            end
            if Config.lha_setup and Config.lha_setup.enabled and Config.lha_setup.lha_unit_name then
                table.insert(ships, Config.lha_setup.lha_unit_name)
            end

            local ship_lines = {}
            for _, ship_name in ipairs(ships) do
                local ship_unit = Unit.getByName(ship_name)
                if ship_unit and ship_unit:isExist() then
                    local info = getNavalNavaids(ship_name)
                    if info then
                        local details = {}
                        if info.atc   then table.insert(details, "ATC " .. info.atc) end
                        if info.tacan then table.insert(details, "TCN " .. info.tacan) end
                        if info.icls  then table.insert(details, "ICLS " .. info.icls) end
                        if info.link4 then table.insert(details, "Link4 " .. info.link4) end
                        table.insert(details, info.acls and "ACLS ON" or "ACLS OFF")
                        table.insert(ship_lines, string.format("- %s: %s", ship_name, table.concat(details, " | ")))
                    else
                        table.insert(ship_lines, string.format("- %s: Active", ship_name))
                    end
                end
            end

            if #ship_lines > 0 then
                table.insert(lines, "")
                table.insert(lines, "Naval Assets:")
                for _, sl in ipairs(ship_lines) do
                    table.insert(lines, sl)
                end
            end
        end

        -- 4. Allied FARPs (Zone FARPs + Player-Constructed CTLD FARPs)
        local farp_callsigns = {
            "London", "Dallas", "Paris", "Moscow", "Berlin",
            "Rome", "Madrid", "Warsaw", "Dublin", "Perth"
        }
        local farp_lines = {}

        for _, zone in ipairs(zones or {}) do
            if zone.side == side and (zone.zone_type == ZoneTypes.FARP or zone.zone_type == ZoneTypes.ROADBASE) then
                if zone.zone_type == ZoneTypes.ROADBASE and not zone.linked_farp then
                    UnitHandler.resolveRoadbaseFARPName(zone)
                end
                if zone.linked_farp then
                    local pad = Airbase.getByName(zone.linked_farp)
                    if pad then
                        local callsign_id = ((zone.zone.id - 1) % 10) + 1
                        local freq = 127.5 + (callsign_id - 1)
                        local cs_name = farp_callsigns[callsign_id] or ("FARP " .. callsign_id)
                        local tag = (zone.zone_type == ZoneTypes.ROADBASE) and " [Roadbase]" or ""
                        local tcn_str = zone.tacan_channel and string.format(" | TCN %dX (%s)", zone.tacan_channel, zone.tacan_callsign or "RDB") or ""
                        table.insert(farp_lines, string.format("- %s%s (%s): %.1f MHz AM%s", zone.name, tag, cs_name, freq, tcn_str))
                    end
                end
            end
        end

        for _, farp in ipairs(ctld.FARPs or {}) do
            if farp.coalition == side and farp.farp_name then
                local pad = Airbase.getByName(farp.farp_name)
                if pad then
                    local callsign_id = 1
                    for i, candidate in ipairs(Config.ctld.FARP_names or {}) do
                        if farp.farp_name == "FARP " .. candidate or farp.display_name == "FARP " .. candidate then
                            callsign_id = i
                            break
                        end
                    end
                    local freq = 127.5 + (callsign_id - 1)
                    local cs_name = farp_callsigns[callsign_id] or ("FARP " .. callsign_id)
                    local label = farp.display_name or farp.farp_name
                    table.insert(farp_lines, string.format("- %s (%s): %.1f MHz AM", label, cs_name, freq))
                end
            end
        end

        if #farp_lines > 0 then
            table.insert(lines, "")
            table.insert(lines, "Allied FARPs:")
            for _, fl in ipairs(farp_lines) do
                table.insert(lines, fl)
            end
        end

        -- 5. Lazur GCI (KRU) Stations (full-fidelity MiG-29 Fulcrum only)
        local player_unit = nil
        for _, u in ipairs(coalition.getPlayers(side) or {}) do
            if u and u:isExist() then
                local g = u:getGroup()
                if g and g:getID() == group_id then
                    player_unit = u
                    break
                end
            end
        end

        local show_gci = true
        if Config.gci and Config.gci.comms_mig29_only then
            show_gci = (player_unit ~= nil)
                and (player_unit:getTypeName() == (Stocks.Aircraft.MIG29_FULCRUM or "MiG-29 Fulcrum"))
        end

        if show_gci and player_unit and player_unit:isExist() then
            local tracker = UnitHandler.gci_trackers[side]
            local p_pos = player_unit:getPoint()
            local px, pz = p_pos.x, p_pos.z

            local home_base    = (side == coalition.side.BLUE) and blue_airbase or red_airbase
            local hostile_base = (side == coalition.side.BLUE) and red_airbase or blue_airbase

            if home_base and hostile_base and home_base.zone and hostile_base.zone and tracker and tracker.alive_count > 0 then
                local function getBaseCode(z)
                    local clean = string.upper(z.airbase_name or z.name or "BAS")
                    clean = clean:gsub("%s+A[FB]B?$", ""):gsub("%s+AIRBASE$", ""):gsub("[^%a]", "")
                    return (#clean >= 3) and clean:sub(1, 3) or "BAS"
                end

                local code_hostile = getBaseCode(hostile_base)
                local code_home    = getBaseCode(home_base)
                if code_hostile == code_home then
                    code_hostile = string.upper((hostile_base.name or "H"):gsub("[^%a]", "")):sub(1, 4)
                    code_home    = string.upper((home_base.name or "B"):gsub("[^%a]", "")):sub(1, 4)
                end

                local hx, hz = hostile_base.zone.point.x, hostile_base.zone.point.z
                local bx, bz = home_base.zone.point.x, home_base.zone.point.z

                local function calcBR(from_x, from_z, to_x, to_z)
                    local dx = to_x - from_x
                    local dz = to_z - from_z
                    local dist_km = math.floor(math.sqrt(dx * dx + dz * dz) / 1000 + 0.5)
                    ---@diagnostic disable-next-line: deprecated
                    local brg = math.floor((math.deg(math.atan2(dz, dx)) % 360) + 0.5)
                    if brg == 0 then brg = 360 end
                    return string.format("%03d/%dkm", brg, dist_km), dist_km
                end

                -- True if station K lies within a +/- 45 deg forward cone from player P toward destination D
                local function isBetween(kx, kz, dest_x, dest_z)
                    local pdx, pdz = dest_x - px, dest_z - pz
                    local pkx, pkz = kx - px, kz - pz
                    local kdx, kdz = dest_x - kx, dest_z - kz
                    local dist_pd = math.sqrt(pdx * pdx + pdz * pdz)
                    local dist_pk = math.sqrt(pkx * pkx + pkz * pkz)
                    local dist_kd = math.sqrt(kdx * kdx + kdz * kdz)
                    if dist_pd < 1000 or dist_pk < 100 then return false end
                    if dist_kd >= dist_pd then return false end
                    local cos_angle = (pdx * pkx + pdz * pkz) / (dist_pd * dist_pk)
                    return cos_angle >= 0.7071
                end

                -- Conflict axis vector pointing from Home -> Hostile
                local axis_x, axis_z = hx - bx, hz - bz
                local toward_hostile = {}
                local toward_home    = {}

                for ch = 1, 20 do
                    if tracker.alive[ch] then
                        local grp = Group.getByName(tracker.group_name[ch])
                        local kru = grp and grp:isExist() and grp:getUnit(1)
                        if kru and kru:isExist() and kru:getLife() > 0 then
                            local kx, kz = tracker.x[ch], tracker.y[ch]
                            local br_player, dist_player = calcBR(px, pz, kx, kz)
                            local br_from_hostile, _     = calcBR(hx, hz, kx, kz)
                            local br_from_home, _        = calcBR(bx, bz, kx, kz)

                            local is_active, radar_cnt = UnitHandler.checkGCIRadarCoverage(side, kx, kz)
                            local status_str = is_active
                                and string.format("[ACTIVE - %d radars]", radar_cnt)
                                or string.format("[INACTIVE - %d/3 radars]", radar_cnt)

                            local entry = {
                                ch              = ch,
                                dist_player     = dist_player,
                                br_player       = br_player,
                                br_from_hostile = br_from_hostile,
                                br_from_home    = br_from_home,
                                between_hostile = isBetween(kx, kz, hx, hz),
                                between_home    = isBetween(kx, kz, bx, bz),
                                status_str      = status_str,
                            }

                            local pkx, pkz = kx - px, kz - pz
                            local proj = pkx * axis_x + pkz * axis_z
                            if proj >= 0 then
                                table.insert(toward_hostile, entry)
                            else
                                table.insert(toward_home, entry)
                            end
                        else
                            UnitHandler.releaseGCIChannel(side, ch)
                        end
                    end
                end

                local function sortByRange(a, b)
                    if a.dist_player == b.dist_player then return a.ch < b.ch end
                    return a.dist_player < b.dist_player
                end
                table.sort(toward_hostile, sortByRange)
                table.sort(toward_home, sortByRange)

                if #toward_hostile > 0 or #toward_home > 0 then
                    table.insert(lines, "")
                    table.insert(lines, "Lazur GCI (KRU):")

                    if #toward_hostile > 0 then
                        table.insert(lines, "Towards " .. code_hostile .. ":")
                        for _, s in ipairs(toward_hostile) do
                            local tag = s.between_hostile and (" [Between You & " .. code_hostile .. "]") or ""
                            table.insert(lines, string.format("KRU#%d %s | %s | %s From %s | %s From %s%s",
                                s.ch, s.status_str, s.br_player, s.br_from_hostile, code_hostile, s.br_from_home, code_home, tag))
                        end
                    end

                    if #toward_home > 0 then
                        table.insert(lines, "Towards " .. code_home .. ":")
                        for _, s in ipairs(toward_home) do
                            local tag = s.between_home and (" [Between You & " .. code_home .. "]") or ""
                            table.insert(lines, string.format("KRU#%d %s | %s | %s From %s | %s From %s%s",
                                s.ch, s.status_str, s.br_player, s.br_from_hostile, code_hostile, s.br_from_home, code_home, tag))
                        end
                    end
                end
            end
        end

        trigger.action.outTextForGroup(group_id, table.concat(lines, "\n"), 25)
        trigger.action.outSoundForGroup(group_id, "Radio squelch.ogg")
    end

    CommandHandler.jtac_submenu = {
        [coalition.side.RED] = {},
        [coalition.side.BLUE] = {}
    }
    ---@param unit Unit
    function CommandHandler.init(unit)
        -- SITMAP
        if unit and unit.isExist and unit:isExist() and unit.getCoalition then
            local group = unit:getGroup()
            if not group then return end
            local group_id = group:getID()
            if not group_id then return end

            local sitmap_path = missionCommands.addCommandForGroup(group_id, "SITMAP", nil, function()
                local out_text = "SITMAP\n\n"
                out_text = out_text .. "REDFOR controls " .. stats.red_zones .. " areas.\n"
                out_text = out_text .. "BLUFOR controls " .. stats.blue_zones .. " areas.\n"
                out_text = out_text .. "Neutral areas: " .. stats.neutral_zones .. "\n\n"

                local total_zones = stats.red_zones + stats.blue_zones + stats.neutral_zones

                if unit:getCoalition() == coalition.side.RED then
                    out_text = out_text .. "Your forces control " .. stats.red_zones .. "/" .. total_zones .. " areas.\n"
                else
                    out_text = out_text .. "Your forces control " .. stats.blue_zones .. "/" .. total_zones .. " areas.\n"
                end
                trigger.action.outTextForGroup(group_id, out_text, 15)
                trigger.action.outSoundForGroup(group_id, "Radio squelch.ogg")
            end, nil)

            CommandHandler.addToMenuTracking(group_id, sitmap_path, "sitmap")

            local side = unit:getCoalition()
            local comms_path = missionCommands.addCommandForGroup(group_id, "Comms / Frequencies", nil, function()
                CommandHandler.showCommsInfo(group_id, side)
            end, nil)
            CommandHandler.addToMenuTracking(group_id, comms_path, "comms_info")

            local illum_path = missionCommands.addCommandForGroup(group_id, "Illuminate Nearest Roadbase", nil, function()
                CommandHandler.illuminateNearestRoadbase(group_id, side)
            end, nil)
            CommandHandler.addToMenuTracking(group_id, illum_path, "roadbase_illum")

            ctld.initF10RadioMenu(group)
        end
    end

    local refresh_timer = nil
    local pending_refresh_sides = {
        [coalition.side.RED] = false,
        [coalition.side.BLUE] = false
    }

    -- Enforce a specific F10 commands order for macros and muscle memory
    CommandHandler.persistent_roots = {}

    ---@param gr_id number
    ---@param menu_type string
    ---@param title string
    ---@return table path
    function CommandHandler.resetPersistentRoot(gr_id, menu_type, title)
        local roots = CommandHandler.persistent_roots[gr_id]
        if not roots then
            roots = {}
            CommandHandler.persistent_roots[gr_id] = roots
        end

        local root = roots[menu_type]
        if root then
            for i = #root.children, 1, -1 do
                missionCommands.removeItemForGroup(gr_id, root.children[i])
            end
            root.children = {}
            return root.path
        end

        local path = missionCommands.addSubMenuForGroup(gr_id, title, nil)
        CommandHandler.addToMenuTracking(gr_id, path, menu_type)
        roots[menu_type] = { path = path, children = {} }
        return path
    end

    --- Remember a direct child of a persistent root so the next refresh removes it
    ---@param gr_id number
    ---@param menu_type string
    ---@param child_path table|nil
    ---@return table|nil child_path
    function CommandHandler.trackRootChild(gr_id, menu_type, child_path)
        local roots = CommandHandler.persistent_roots[gr_id]
        local root = roots and roots[menu_type]
        if root and child_path then
            table.insert(root.children, child_path)
        end
        return child_path
    end

    function CommandHandler.clearMenu(gr, type)
        if not gr then return end
        local gr_id = gr:getID()

        if CommandHandler.persistent_roots[gr_id] then
            CommandHandler.persistent_roots[gr_id][type] = nil
        end

        if type == "tasking_main" or type == "tasking_temp_zone" then
            CommandHandler.destroySelectMenu(gr_id)
        end

        if type == "jtac" then
            JTAC.forgetGroupMenus(gr_id)
        end

        if CommandHandler.group_menus[gr_id] then
            -- Remove existing menus.
            for i = #CommandHandler.group_menus[gr_id], 1, -1 do
                if CommandHandler.group_menus[gr_id][i].type == type then
                    missionCommands.removeItemForGroup(gr_id, CommandHandler.group_menus[gr_id][i].path)
                    table.remove(CommandHandler.group_menus[gr_id], i)
                end
            end
        end
    end

    ---@param gr Group
    function CommandHandler.clearF10(gr)
        if not gr or not gr.isExist or not gr:isExist() then return end
        local gr_id = gr:getID()

        CommandHandler.destroySelectMenu(gr_id)
        JTAC.forgetGroupMenus(gr_id)
        CommandHandler.persistent_roots[gr_id] = nil

        if CommandHandler.group_menus[gr_id] then
            -- Remove existing menus.
            for i = #CommandHandler.group_menus[gr_id], 1, -1 do
                missionCommands.removeItemForGroup(gr_id, CommandHandler.group_menus[gr_id][i].path)
                table.remove(CommandHandler.group_menus[gr_id], i)
            end
        end
    end

    function CommandHandler.addToMenuTracking(gr_id, menu_path, menu_type)
        if not CommandHandler.group_menus[gr_id] then
            CommandHandler.group_menus[gr_id] = {}
        end
        table.insert(CommandHandler.group_menus[gr_id], {path=menu_path, type=menu_type})
    end

    ---@param gr_id number
    ---@param menu_path any
    function CommandHandler.removeTrackedMenuPath(gr_id, menu_path)
        local tracked_menus = CommandHandler.group_menus[gr_id]
        if not tracked_menus then return end

        for i = #tracked_menus, 1, -1 do
            if tracked_menus[i].path == menu_path then
                table.remove(tracked_menus, i)
                break
            end
        end
    end

    ---@param gr_id number
    function CommandHandler.destroySelectMenu(gr_id)
        local select_menu = CommandHandler.temp_select_menu[gr_id]
        if not select_menu then return end

        missionCommands.removeItemForGroup(gr_id, select_menu.path)
        CommandHandler.removeTrackedMenuPath(gr_id, select_menu.path)
        CommandHandler.temp_select_menu[gr_id] = nil
    end

    ---@param gr_id number
    ---@param token number
    ---@param ttl_sec number
    function CommandHandler.scheduleTempRequestSubmenuCleanup(gr_id, token, ttl_sec)
        timer.scheduleFunction(function(args)
            local select_menu = CommandHandler.temp_select_menu[args.gr_id]
            if not select_menu then return end
            if select_menu.token ~= args.token then return end
            CommandHandler.destroySelectMenu(args.gr_id)
        end, {gr_id = gr_id, token = token}, timer.getTime() + ttl_sec)
    end

    ---@param unit Unit|nil
    ---@param gr_id number|nil
    ---@return boolean
    function CommandHandler.isGrounded(unit, gr_id)
        if not unit or not unit.isExist or not unit:isExist() then
            return false
        end

        if unit:inAir() then
            local message = "Unavailable while airborne."
            if gr_id then
                trigger.action.outTextForGroup(gr_id, message, 8)
                trigger.action.outSoundForGroup(gr_id, "Radio squelch.ogg")
            end
            return false
        end

        return true
    end

    ---@param gr Group
    ---@param unit Unit
    function CommandHandler.operationsMenu(gr,unit)
        if not gr or not gr.isExist or not gr:isExist() then return end
        if not unit or not unit:isExist() then return end
        if unit.getPlayerName and unit:getPlayerName() and unit.getCoalition then

            local operation_manager = nil
            if unit:getCoalition() == coalition.side.RED then
                operation_manager = TheatreCommander.red_op_manager
            elseif unit:getCoalition() == coalition.side.BLUE then
                operation_manager = TheatreCommander.blue_op_manager
            end
            if not operation_manager then return end

            local group_id = gr:getID()
            local group_name = gr:getName()

            local function getCurrentPlayerUnit()
                local live_group = Group.getByName(group_name)
                if not live_group or not live_group.isExist or not live_group:isExist() then
                    return nil
                end

                local group_size = live_group:getSize() or 0
                for i = 1, group_size do
                    local member = live_group:getUnit(i)
                    if member and member:isExist() and member.getPlayerName and member:getPlayerName() then
                        return member
                    end
                end

                local fallback = live_group:getUnit(1)
                if fallback and fallback:isExist() then
                    return fallback
                end
                return nil
            end

            local missions_submenu = missionCommands.addSubMenuForGroup(group_id, "Operations")
            CommandHandler.addToMenuTracking(group_id, missions_submenu, "operations_menu")

            missionCommands.addCommandForGroup(group_id, "Available Operations", missions_submenu,function()
                local live_unit = getCurrentPlayerUnit()
                if live_unit then
                    operation_manager:showAvailableOperations(live_unit)
                end
            end)

            missionCommands.addCommandForGroup(group_id, "Active Operation", missions_submenu,function()
                local live_unit = getCurrentPlayerUnit()
                if live_unit then
                    operation_manager:showActiveOperation(live_unit)
                end
            end)

            missionCommands.addCommandForGroup(group_id, "Request Marker", missions_submenu,function()
                local live_unit = getCurrentPlayerUnit()
                if live_unit then
                    operation_manager:requestMarker(live_unit)
                end
            end)

            local cancel_op_menu = missionCommands.addSubMenuForGroup(group_id, "Cancel Active Operation",missions_submenu)

            missionCommands.addCommandForGroup(group_id, "Confirm (Cancel Active Operation)", cancel_op_menu,function()
                local live_unit = getCurrentPlayerUnit()
                if live_unit then
                    operation_manager:cancelOperation(live_unit)
                end
            end)


            local join_operation_menu = missionCommands.addSubMenuForGroup(group_id, "Initiate Operation", missions_submenu)

            -- Aligned with F-keys: F1..F9 = 1..9, F10 = 0
            local digit_order = {1, 2, 3, 4, 5, 6, 7, 8, 9, 0}
            for i1 = 1, 9 do
                local digit1 = missionCommands.addSubMenuForGroup(group_id, i1 .. ' _ _', join_operation_menu)

                for _, i2 in ipairs(digit_order) do
                    local digit2 = missionCommands.addSubMenuForGroup(group_id, i1 .. i2 .. ' _', digit1)
                    for _, i3 in ipairs(digit_order) do
                        local code = tonumber(i1 .. i2 .. i3)
                        missionCommands.addCommandForGroup(group_id,tostring(code), digit2,
                            function(c)
                                local live_unit = getCurrentPlayerUnit()
                                if live_unit and live_unit:getCoalition() == operation_manager.side then
                                    operation_manager:initiateOperation(live_unit, c)
                                end
                            end, code)
                    end
                end
            end

            -- Joint Operations Menu
            local joint_op_submenu = missionCommands.addSubMenuForGroup(group_id, "Joint Operations", missions_submenu)

            local join_joint_op_menu = missionCommands.addSubMenuForGroup(group_id, "Join Joint Operation", joint_op_submenu)

            for i1 = 1, 9 do
                local digit1 = missionCommands.addSubMenuForGroup(group_id, i1 .. ' _ _', join_joint_op_menu)
                for _, i2 in ipairs(digit_order) do
                    local digit2 = missionCommands.addSubMenuForGroup(group_id, i1 .. i2 .. ' _', digit1)
                    for _, i3 in ipairs(digit_order) do
                        local join_code = tonumber(i1 .. i2 .. i3)
                        missionCommands.addCommandForGroup(group_id, tostring(join_code), digit2,
                            function(code)
                                local live_unit = getCurrentPlayerUnit()
                                if live_unit and live_unit:getCoalition() == operation_manager.side then
                                    operation_manager:joinJointOperation(live_unit, code)
                                end
                            end, join_code)
                    end
                end
            end

            missionCommands.addCommandForGroup(group_id, "Leave Joint Operation", joint_op_submenu, function()
                local live_unit = getCurrentPlayerUnit()
                if live_unit then
                    operation_manager:leaveJointOperation(live_unit)
                end
            end)

            missionCommands.addCommandForGroup(group_id, "Joint Operation Status", joint_op_submenu, function()
                local live_unit = getCurrentPlayerUnit()
                if live_unit then
                    operation_manager:showJointOperationStatus(live_unit)
                end
            end)
        end
    end


    -- unit names of player airplanes with a capture in progress, prevents repeated requests
    local airplane_captures = {}

    ---@param unit Unit
    ---@return boolean
    local function isStopped(unit)
        local v = unit:getVelocity()
        return math.sqrt(v.x*v.x + v.z*v.z) <= Config.airplane_capture.max_stopped_speed
    end

    --- "Capture Area" logistics command for airplanes: when stopped on the ground in a neutral zone,
    --- forces deploy and the zone is captured if the aircraft is still there once they are in place
    ---@param unit Unit|nil
    function CommandHandler.requestAirplaneCapture(unit)
        if not (unit and unit:isExist() and unit.getPlayerName and unit:getPlayerName()) then return end
        local u_id = unit:getID()
        local unit_name = unit:getName()
        local player_name = unit:getPlayerName()
        local unit_coalition = unit:getCoalition()

        if airplane_captures[unit_name] then
            trigger.action.outTextForUnit(u_id, "Capture already in progress. Hold position.", 10)
            return
        end

        if unit:inAir() then
            trigger.action.outTextForUnit(u_id, "Unable while airborne.", 10)
            trigger.action.outSoundForUnit(u_id, "transmission1.ogg")
            return
        end

        if not isStopped(unit) then
            trigger.action.outTextForUnit(u_id, "Full stop on the ground required to capture.", 10)
            trigger.action.outSoundForUnit(u_id, "transmission1.ogg")
            return
        end

        local zone = nil
        local unit_pos = unit:getPoint()
        for _, z in ipairs(zones) do
            if z.side == coalition.side.NEUTRAL and z:isPointInsideZone(unit_pos) then
                zone = z
                break
            end
        end
        if not zone then
            trigger.action.outTextForUnit(u_id, "Unable, no neutral area to capture here.", 10)
            trigger.action.outSoundForUnit(u_id, "transmission1.ogg")
            return
        end

        local hold_time = Config.airplane_capture.hold_time
        airplane_captures[unit_name] = true
        trigger.action.outTextForUnit(u_id, "Allied forces deploying at ".. zone.name ..". Hold position for ".. hold_time .."s.", 15)
        trigger.action.outSoundForUnit(u_id, "radio click.ogg")

        timer.scheduleFunction(function ()
            airplane_captures[unit_name] = nil

            local unit_check = Unit.getByName(unit_name)
            if not (unit_check and unit_check:isExist() and unit_check:getLife() > 0) then return end
            if unit_check:getPlayerName() ~= player_name then return end
            if unit_check:inAir() or not isStopped(unit_check) or not zone:isPointInsideZone(unit_check:getPoint())
            or zone.side ~= coalition.side.NEUTRAL then
                trigger.action.outTextForUnit(u_id, "Capture of ".. zone.name .." failed, position not held.", 10)
                trigger.action.outSoundForUnit(u_id, "transmission1.ogg")
                return
            end

            zone:capture(unit_coalition)
            MissionLogger:info(player_name .. " captured " .. zone.name .. " with " .. unit_check:getTypeName())

            local user = ExperienceManager:fetchUser(unit_check)
            if not user then return end
            local capture_xp = Config.reward_system.xp_per_zone_captured or 0
            if capture_xp > 0 then
                trigger.action.outTextForUnit(u_id, "Captured, +" .. capture_xp .. "XP", 5)
                user.unclaimed_xp = user.unclaimed_xp + capture_xp
            end
            if zone.zone_type == ZoneTypes.AIRBASE or zone.zone_type == ZoneTypes.FARP or zone.zone_type == ZoneTypes.ROADBASE then
                ExperienceManager:debrief(unit_check, timer.getTime())
            end
        end, {}, timer.getTime() + hold_time)
    end

    ---@param gr Group
    function CommandHandler.resourcesRequests(gr)

        if not gr or not gr.isExist or not gr:isExist() then return end
        local gr_id = gr:getID()
        local unit = gr:getUnit(1)
        if not unit or not unit:isExist() or not unit.getCoalition then
            CommandHandler.clearMenu(gr, "logistics_main")
            return
        end

        local logistics_main_submenu = CommandHandler.resetPersistentRoot(gr_id, "logistics_main", "Logistics")
        local function addLogisticsChild(path)
            return CommandHandler.trackRootChild(gr_id, "logistics_main", path)
        end
        do
            local side = unit:getCoalition()

            addLogisticsChild(missionCommands.addCommandForGroup(gr_id, "List Supplies", logistics_main_submenu, function ()
                ctld.listSupplies(unit)
            end))

            if Config.airplane_capture and utils.tableContains(Config.airplane_capture.aircraft_types, unit:getTypeName()) then
                local unit_name = unit:getName()
                addLogisticsChild(missionCommands.addCommandForGroup(gr_id, "Capture Area", logistics_main_submenu, function ()
                    CommandHandler.requestAirplaneCapture(Unit.getByName(unit_name))
                end))
            end

            -----------------------------------------------------------------------
            -- RESUPPLY REQUEST LOGIC

            -- Build list of friendly airbases for resupply target selection
            local friendly_airbases = {}
            for _, zone in ipairs(zones) do
                if zone.side == side and zone.zone_type == ZoneTypes.AIRBASE and zone.airbase_name then
                    table.insert(friendly_airbases, zone)
                end
            end

            -- Helper function to build airbase submenu for a stock type
            local function suppliesZoneHasAmmoDepot(supplies_zone)
                if not supplies_zone then return false end
                return supplies_zone.ammo_depot_intact == true
            end

            local function buildAirbaseSubmenu(stock_types, cost, stock_name)
                local airbase_list = {}
                for _, ab_zone in ipairs(friendly_airbases) do
                    table.insert(airbase_list, {
                        name = ab_zone.name,
                        func = function(args)
                            local u = args.u
                            local target_zone = args.target_zone
                            local stock = args.stock_types
                            local cost = args.cost
                            if not CommandHandler.isGrounded(unit,gr_id) then return end

                            -- Checks if max resupply per theatre has been reached
                            local enroutes = EnrouteManager:findByTaskType(AITaskTypes.RESUPPLY_CARGO, side)
                            if enroutes and #enroutes >= Config.tasking.theatre_limits[AITaskTypes.RESUPPLY_CARGO] then
                                trigger.action.outTextForGroup(gr_id,"Unavailable until the next resupply aircraft arrives.",8)
                                trigger.action.outSoundForGroup(gr_id, "radio_beep3.ogg")
                                return
                            end

                            -- Check if airbase is still friendly before sending
                            local ab = ZoneHandler.getFromName(target_zone.name)
                            if not ab then return end
                            if ab.side ~= side then
                                trigger.action.outTextForGroup(gr_id,"Unavailable, " .. target_zone.name .. " area lost. Stand by for next resupply or capture additional zones.",8)
                                trigger.action.outSoundForGroup(gr_id, "radio_beep3.ogg")
                                return
                            end

                            local supplies_zone = utils.fetchSuppliesZoneFromUnit(u)
                            if not supplies_zone then
                                trigger.action.outTextForGroup(gr_id,"Action cannot be executed from your position.",8)
                                trigger.action.outSoundForGroup(gr_id, "radio_beep3.ogg")
                                return
                            end

                            if not suppliesZoneHasAmmoDepot(supplies_zone) then
                                trigger.action.outTextForGroup(gr_id, "Unavailable, no operational Ammunition Depot in your current supply zone.", 5)
                                trigger.action.outSoundForGroup(gr_id, "Radio squelch.ogg")
                                return false
                            end

                            local local_supplies = supplies_zone.local_supplies or 0
                            if local_supplies < cost then
                                trigger.action.outTextForGroup(gr_id,"Not enough local supplies    (" .. local_supplies .. "/" .. cost .. ")",8)
                                trigger.action.outSoundForGroup(gr_id, "radio_beep3.ogg")
                                return
                            else
                                supplies_zone.local_supplies = math.max(supplies_zone.local_supplies-cost,0)
                            end

                            TheatreCommander.sendWarehouseResupply(side, false, stock, target_zone)
                            trigger.action.outTextForGroup(gr_id,"Request accepted. Aircraft dispatched for " .. target_zone.name .. " - " .. args.stock_name,10)
                            trigger.action.outSoundForGroup(gr_id, "radio_beep3.ogg")
                        end,
                        arg = {u = unit, target_zone = ab_zone, stock_types = stock_types, cost = cost, stock_name = stock_name}
                    })
                end
                return airbase_list
            end

            local resupply_menu = addLogisticsChild(missionCommands.addSubMenuForGroup(gr_id, "Request Resupply", logistics_main_submenu))

            local resupply_stock_list = {}


            -- AA Aircraft
            local aa_aircraft_airbases = buildAirbaseSubmenu({StockTypes.AA_AIRCRAFT}, Config.supplies.resupply_costs.AA_AIRCRAFT, "AA Aircraft")
            if #aa_aircraft_airbases > 0 then
                table.insert(resupply_stock_list, {
                    name = "AA Aircraft (" .. Config.supplies.resupply_costs.AA_AIRCRAFT .. ")",
                    submenu = aa_aircraft_airbases
                })
            end

            -- AG Aircraft
            local ag_aircraft_airbases = buildAirbaseSubmenu({StockTypes.AG_AIRCRAFT}, Config.supplies.resupply_costs.AG_AIRCRAFT, "AG Aircraft")
            if #ag_aircraft_airbases > 0 then
                table.insert(resupply_stock_list, {
                    name = "AG Aircraft (" .. Config.supplies.resupply_costs.AG_AIRCRAFT .. ")",
                    submenu = ag_aircraft_airbases
                })
            end

            -- VSTOL Aircraft
            local vstol_aircraft_airbases = buildAirbaseSubmenu({StockTypes.VSTOL_AIRCRAFT}, Config.supplies.resupply_costs.VSTOL_AIRCRAFT, "VSTOL Aircraft")
            if #vstol_aircraft_airbases > 0 then
                table.insert(resupply_stock_list, {
                    name = "VSTOL Aircraft (" .. Config.supplies.resupply_costs.VSTOL_AIRCRAFT .. ")",
                    submenu = vstol_aircraft_airbases
                })
            end

            -- STOL Aircraft
            local stol_aircraft_airbases = buildAirbaseSubmenu({StockTypes.STOL_AIRCRAFT}, Config.supplies.resupply_costs.STOL_AIRCRAFT, "STOL Aircraft")
            if #stol_aircraft_airbases > 0 then
                table.insert(resupply_stock_list, {
                    name = "STOL Aircraft (" .. Config.supplies.resupply_costs.STOL_AIRCRAFT .. ")",
                    submenu = stol_aircraft_airbases
                })
            end

            -- Multirole Aircraft
            local multirole_aircraft_airbases = buildAirbaseSubmenu({StockTypes.MULTIROLE_AIRCRAFT}, Config.supplies.resupply_costs.MULTIROLE_AIRCRAFT, "Multirole Aircraft")
            if #multirole_aircraft_airbases > 0 then
                table.insert(resupply_stock_list, {
                    name = "Multirole Aircraft (" .. Config.supplies.resupply_costs.MULTIROLE_AIRCRAFT .. ")",
                    submenu = multirole_aircraft_airbases
                })
            end

            -- Recon Aircraft
            local recon_aircraft_airbases = buildAirbaseSubmenu({StockTypes.RECON_AIRCRAFT}, Config.supplies.resupply_costs.RECON_AIRCRAFT, "Recon Aircraft")
            if #recon_aircraft_airbases > 0 then
                table.insert(resupply_stock_list, {
                    name = "Recon Aircraft (" .. Config.supplies.resupply_costs.RECON_AIRCRAFT .. ")",
                    submenu = recon_aircraft_airbases
                })
            end

            -- Cargo Aircraft
            local cargo_aircraft_airbases = buildAirbaseSubmenu({StockTypes.CARGO_AIRCRAFT}, Config.supplies.resupply_costs.CARGO_AIRCRAFT, "Cargo Aircraft")
            if #cargo_aircraft_airbases > 0 then
                table.insert(resupply_stock_list, {
                    name = "Cargo Aircraft (" .. Config.supplies.resupply_costs.CARGO_AIRCRAFT .. ")",
                    submenu = cargo_aircraft_airbases
                })
            end

            -- Logistics Helicopter
            local logistics_helicopter_airbases = buildAirbaseSubmenu({StockTypes.LOGISTICS_HELICOPTER}, Config.supplies.resupply_costs.LOGISTICS_HELICOPTER, "Logistics Helicopter")
            if #logistics_helicopter_airbases > 0 then
                table.insert(resupply_stock_list, {
                    name = "Logistics Helicopter (" .. Config.supplies.resupply_costs.LOGISTICS_HELICOPTER .. ")",
                    submenu = logistics_helicopter_airbases
                })
            end

            -- Long Range AA
            local aa_lr_airbases = buildAirbaseSubmenu({StockTypes.AIR_AIR_LONG_RANGE}, Config.supplies.resupply_costs.AIR_AIR_LONG_RANGE, "Long Range AA")
            if #aa_lr_airbases > 0 then
                table.insert(resupply_stock_list, {
                    name = "Long Range AA (" .. Config.supplies.resupply_costs.AIR_AIR_LONG_RANGE .. ")",
                    submenu = aa_lr_airbases
                })
            end

            -- Short Range AA
            local aa_sr_airbases = buildAirbaseSubmenu({StockTypes.AIR_AIR_SHORT_RANGE}, Config.supplies.resupply_costs.AIR_AIR_SHORT_RANGE, "Short Range AA")
            if #aa_sr_airbases > 0 then
                table.insert(resupply_stock_list, {
                    name = "Short Range AA (" .. Config.supplies.resupply_costs.AIR_AIR_SHORT_RANGE .. ")",
                    submenu = aa_sr_airbases
                })
            end

            -- AG Bombs
            local ag_bombs_airbases = buildAirbaseSubmenu({StockTypes.AIR_GROUND_BOMBS}, Config.supplies.resupply_costs.AIR_GROUND_BOMBS, "AG Bombs")
            if #ag_bombs_airbases > 0 then
                table.insert(resupply_stock_list, {
                    name = "AG Bombs (" .. Config.supplies.resupply_costs.AIR_GROUND_BOMBS .. ")",
                    submenu = ag_bombs_airbases
                })
            end

            -- AG Rockets
            local ag_rockets_airbases = buildAirbaseSubmenu({StockTypes.AIR_GROUND_ROCKETS, StockTypes.FARP_AG_ROCKETS}, Config.supplies.resupply_costs.AIR_GROUND_ROCKETS, "AG Rockets")
            if #ag_rockets_airbases > 0 then
                table.insert(resupply_stock_list, {
                    name = "AG Rockets (" .. Config.supplies.resupply_costs.AIR_GROUND_ROCKETS .. ")",
                    submenu = ag_rockets_airbases
                })
            end

            -- Fuel Tanks
            local fuel_tanks_airbases = buildAirbaseSubmenu({StockTypes.FUEL_TANKS}, Config.supplies.resupply_costs.FUEL_TANKS, "Fuel Tanks")
            if #fuel_tanks_airbases > 0 then
                table.insert(resupply_stock_list, {
                    name = "Fuel Tanks (" .. Config.supplies.resupply_costs.FUEL_TANKS .. ")",
                    submenu = fuel_tanks_airbases
                })
            end

            -- AG Guided Bombs
            local ag_guided_bombs_airbases = buildAirbaseSubmenu({StockTypes.AIR_GROUND_GUIDED_BOMBS}, Config.supplies.resupply_costs.AIR_GROUND_GUIDED_BOMBS, "AG Guided Bombs")
            if #ag_guided_bombs_airbases > 0 then
                table.insert(resupply_stock_list, {
                    name = "AG Guided Bombs (" .. Config.supplies.resupply_costs.AIR_GROUND_GUIDED_BOMBS .. ")",
                    submenu = ag_guided_bombs_airbases
                })
            end

            -- AG Missiles
            local ag_missiles_airbases = buildAirbaseSubmenu({StockTypes.AIR_GROUND_GUIDED_MISSILES, StockTypes.FARP_MISSILES}, Config.supplies.resupply_costs.AIR_GROUND_GUIDED_MISSILES, "AG Missiles")
            if #ag_missiles_airbases > 0 then
                table.insert(resupply_stock_list, {
                    name = "AG Missiles (" .. Config.supplies.resupply_costs.AIR_GROUND_GUIDED_MISSILES .. ")",
                    submenu = ag_missiles_airbases
                })
            end

            -- ECM
            local ecm_airbases = buildAirbaseSubmenu({StockTypes.ECM}, Config.supplies.resupply_costs.ECM, "ECM")
            if #ecm_airbases > 0 then
                table.insert(resupply_stock_list, {
                    name = "ECM (" .. Config.supplies.resupply_costs.ECM .. ")",
                    submenu = ecm_airbases
                })
            end

            -- TGP, Misc
            local tgp_misc_airbases = buildAirbaseSubmenu({StockTypes.TGP, StockTypes.MISC, StockTypes.FARP_MISC, StockTypes.FARP_GUNS}, Config.supplies.resupply_costs.TGP_MISC, "TGP/Misc")
            if #tgp_misc_airbases > 0 then
                table.insert(resupply_stock_list, {
                    name = "TGP, Misc (" .. Config.supplies.resupply_costs.TGP_MISC .. ")",
                    submenu = tgp_misc_airbases
                })
            end

            -- Initial Stock
            local initial_airbases = buildAirbaseSubmenu({StockTypes.INITIAL}, Config.supplies.resupply_costs.INITIAL, "Initial Stock")
            if #initial_airbases > 0 then
                table.insert(resupply_stock_list, {
                    name = "Initial Stock (" .. Config.supplies.resupply_costs.INITIAL .. ")",
                    submenu = initial_airbases
                })
            end

            if #resupply_stock_list > 0 then
                CommandHandler.buildPagedMenuForGroup(gr_id, resupply_menu, resupply_stock_list, 1)
            else
                missionCommands.addCommandForGroup(gr_id, "No Airbases Available", resupply_menu, function() end, nil)
            end



            local farps_resupply_list = {}
            -- Add FARP & Roadbase zones
            for _,zone in ipairs(zones) do
                if zone.side == side and (zone.zone_type == ZoneTypes.FARP or zone.zone_type == ZoneTypes.ROADBASE) then
                    if zone.zone_type == ZoneTypes.ROADBASE and not zone.linked_farp then
                        UnitHandler.resolveRoadbaseFARPName(zone)
                    end
                    if zone.linked_farp then
                        local is_rb = (zone.zone_type == ZoneTypes.ROADBASE)
                        local cost = is_rb and (Config.supplies.resupply_costs.ROADBASE or Config.supplies.resupply_costs.FARP) or Config.supplies.resupply_costs.FARP
                        local stock_pkg = is_rb and StockTypes.ROADBASE or StockTypes.FARP
                        local prefix = is_rb and "Roadbase " or "FARP "
                        table.insert(farps_resupply_list, {
                            name = zone.name .. " - " .. cost .. " supplies",
                            func = function (args)
                                if not CommandHandler.isGrounded(unit,gr_id) then return end
                                local coal = args.side
                                local farp = args.farp_name
                                local name = args.name

                                local supplies_zone = utils.fetchSuppliesZoneFromUnit(unit)
                                if not supplies_zone then
                                    trigger.action.outTextForGroup(gr_id,"CMD-HQ - Negative, action cannot be executed from your position.",8)
                                    trigger.action.outSoundForGroup(gr_id, "radio_beep3.ogg")
                                    return
                                end

                                local local_supplies = supplies_zone.local_supplies or 0
                                if local_supplies < args.cost then
                                    trigger.action.outTextForGroup(gr_id,"CMD-HQ - Negative resupply response for " .. name .. ", not enough supplies    (" .. local_supplies .. "/" .. args.cost .. ")",8)
                                    trigger.action.outSoundForGroup(gr_id, "radio_beep3.ogg")
                                    return
                                else
                                    supplies_zone.local_supplies = math.max(local_supplies - args.cost,0)
                                end
                                WarehouseManager:attributeAirbaseStock(farp,coal, {args.stock_pkg})
                                trigger.action.outTextForCoalition(coal, args.prefix .. name .. " has been resupplied.", 10)
                                trigger.action.outSoundForCoalition(coal,"radio_txrx.ogg")
                            end,
                            arg = {side = side, farp_name = zone.linked_farp, name = zone.name, cost = cost, stock_pkg = stock_pkg, prefix = prefix}})
                    end
                end
            end

            -- Add CTLD FARPs
            for _,farp in ipairs(ctld.FARPs) do
                if farp.coalition == side then
                    table.insert(farps_resupply_list, {
                        name = farp.display_name .. " - " .. Config.supplies.resupply_costs.FARP .. " supplies",
                        func = function (args)
                            if not CommandHandler.isGrounded(unit,gr_id) then return end
                            local coal = args.side
                            local farp_name = args.farp_name
                            local name = args.name

                            local supplies_zone = utils.fetchSuppliesZoneFromUnit(unit)
                            if not supplies_zone then
                                trigger.action.outTextForGroup(gr_id,"CMD-HQ - Negative, action cannot be executed from your position.",8)
                                trigger.action.outSoundForGroup(gr_id, "radio_beep3.ogg")
                                return
                            end

                            local local_supplies = supplies_zone.local_supplies or 0
                            if local_supplies < Config.supplies.resupply_costs.FARP then
                                trigger.action.outTextForGroup(gr_id,"CMD-HQ - Negative resupply response for " .. name .. ", not enough supplies    (" .. local_supplies .. "/" .. Config.supplies.resupply_costs.FARP .. ")",8)
                                trigger.action.outSoundForGroup(gr_id, "radio_beep3.ogg")
                                return
                            else
                                supplies_zone.local_supplies = math.max(local_supplies - Config.supplies.resupply_costs.FARP,0)
                            end
                            WarehouseManager:attributeAirbaseStock(farp_name,coal, {StockTypes.FARP})
                            trigger.action.outTextForCoalition(coal,name .. " has been resupplied.", 10)
                            trigger.action.outSoundForCoalition(coal,"radio_txrx.ogg")
                        end,
                        arg = {side = side, farp_name = farp.farp_name,name = farp.display_name}})
                end
            end

            if #farps_resupply_list > 0 then
                local farp_resupply_menu = addLogisticsChild(missionCommands.addSubMenuForGroup(gr_id,"FARP Resupply", logistics_main_submenu))
                CommandHandler.buildPagedMenuForGroup(gr_id, farp_resupply_menu, farps_resupply_list, 1)
            else
                addLogisticsChild(missionCommands.addCommandForGroup(gr_id, "No FARPs Available", logistics_main_submenu, function() end, nil))
            end
        end
    end

    ---@param side coalition.side|nil
    function CommandHandler.requestMenuRefresh(side)
        -- Mark this side as needing a refresh
        if side then
            pending_refresh_sides[side] = true
        else
            -- If no side provided (e.g. global update), mark both
            pending_refresh_sides[coalition.side.RED] = true
            pending_refresh_sides[coalition.side.BLUE] = true
        end

        -- If a timer is already running, let it handle the pending flags when it fires
        if refresh_timer then return end

        local function refreshPlayerMenus(unit)
            if not (unit and unit:isExist()) then return end
            local gr = unit:getGroup()
            if not gr then return end
            local ok, err = pcall(function()
                CommandHandler.initTaskingRequests(gr)
                CommandHandler.resourcesRequests(gr)
            end)
            if not ok then
                MissionLogger:error("Menu refresh failed for " .. tostring(unit:getName()) .. ": " .. tostring(err))
            end
        end

        -- Schedule the refresh for 5 seconds in the future
        refresh_timer = timer.scheduleFunction(function()
            MissionLogger:info("Executing pending menu refreshes...")

            -- CHECK RED
            if pending_refresh_sides[coalition.side.RED] then
                MissionLogger:info("Refreshing RED menus")

                for _, unit in ipairs(coalition.getPlayers(coalition.side.RED)) do
                    refreshPlayerMenus(unit)
                end

                -- Reset flag
                pending_refresh_sides[coalition.side.RED] = false
            end

            -- CHECK BLUE
            if pending_refresh_sides[coalition.side.BLUE] then
                MissionLogger:info("Refreshing BLUE menus")

                for _, unit in ipairs(coalition.getPlayers(coalition.side.BLUE)) do
                    refreshPlayerMenus(unit)
                end

                -- Reset flag
                pending_refresh_sides[coalition.side.BLUE] = false
            end

            refresh_timer = nil -- Allow new timer to start
        end, nil, timer.getTime() + 5)
    end

    ---@param gr Group
    function CommandHandler.initTaskingRequests(gr)
        if not gr or not gr.isExist or not gr:isExist() then return end
        local gr_id = gr:getID()

        CommandHandler.destroySelectMenu(gr_id)

        local side = gr:getCoalition()
        local unit = gr:getUnit(1)

        if not unit or not unit:isExist() or not unit.getCoalition then
            CommandHandler.clearMenu(gr, "tasking_main")
            return
        end

        local tasking_main_submenu = CommandHandler.resetPersistentRoot(gr_id, "tasking_main", "Request Tasking")

        local function getSideCommsTowers()
            if side == coalition.side.BLUE then
                return stats.blue_comms_antennas
            elseif side == coalition.side.RED then
                return stats.red_comms_antennas
            end
            return 0
        end

        local function suppliesZoneHasAmmoDepot(supplies_zone)
            if not supplies_zone then return false end
            return supplies_zone.ammo_depot_intact == true
        end

        ---@param requesting_unit Unit
        ---@param required_supplies number
        ---@param supplies_zone ZoneHandler|nil
        ---@return boolean
        local function deductSupplies(requesting_unit, required_supplies, supplies_zone)
            supplies_zone = supplies_zone or utils.fetchSuppliesZoneFromUnit(requesting_unit)
            if not supplies_zone then return false end
            supplies_zone.local_supplies = math.max((supplies_zone.local_supplies or 0) - required_supplies,0)
            return true
        end

        ---@param requesting_unit Unit
        ---@param required_supplies number
        ---@param supplies_zone ZoneHandler|nil
        ---@return boolean
        local function checkSupplies(requesting_unit, required_supplies, supplies_zone)
            supplies_zone = supplies_zone or utils.fetchSuppliesZoneFromUnit(requesting_unit)
            if not supplies_zone then
                trigger.action.outTextForGroup(gr_id,"Request rejected, action cannot be executed from your position.",5)
                trigger.action.outSoundForGroup(gr_id, "Radio squelch.ogg")
                return false
            end

            if not suppliesZoneHasAmmoDepot(supplies_zone) then
                trigger.action.outTextForGroup(gr_id, "Request rejected, no operational Ammunition Depot in your current supply zone.", 8)
                trigger.action.outSoundForGroup(gr_id, "radio_beep3.ogg")
                return false
            end

            local local_supplies = supplies_zone.local_supplies or 0
            if local_supplies >= required_supplies then
                return true
            end

            trigger.action.outTextForGroup(gr_id,"Request rejected, not enough supplies  (" .. local_supplies .. "/" .. required_supplies .. ")",5)
            trigger.action.outSoundForGroup(gr_id, "Radio squelch.ogg")
            return false
        end

        ---@param to_zone ZoneHandler|nil
        ---@param ai_task_type AITaskTypes
        ---@return ZoneHandler|nil
        local function resolveAirbaseSupplyZone(to_zone, ai_task_type)
            if not to_zone then return nil end
            local source_airbase, _ = TaskManager:findClosestAirbaseWithAircraftInStock(to_zone, side, ai_task_type, 2, ai_task_type)
            return source_airbase
        end

        --- Finds the closest friendly airbase to the target with an intact ammo depot and enough supplies.
        ---@param to_zone ZoneHandler|nil
        ---@param required_supplies number
        ---@return ZoneHandler|nil
        local function closestSuppliedAirbase(to_zone, required_supplies)
            if not (to_zone and to_zone.zone) then return nil end
            local closest, closest_dist = nil, math.huge
            for _, zone in ipairs(zones) do
                if zone.zone_type == ZoneTypes.AIRBASE and zone.side == side
                and suppliesZoneHasAmmoDepot(zone)
                and (zone.local_supplies or 0) >= required_supplies then
                    local dist = mist.utils.get2DDist(to_zone.zone.point, zone.zone.point)
                    if dist < closest_dist then
                        closest, closest_dist = zone, dist
                    end
                end
            end
            return closest
        end

        ---@param unit Unit
        ---@param ai_task_type AITaskTypes
        ---@return boolean
        local function checkRankRequirement(unit, ai_task_type)
            if not Config.reward_system.enable then return true end
            if not unit or not unit.isExist or not unit:isExist() then return false end

            local user = ExperienceManager:fetchUser(unit)
            if not user then return false end
            local required_xp = Config.reward_system.xp_required[ai_task_type]
            if not required_xp then return true end -- No rank requirement

            if user.xp >= required_xp then
                return true
            else
                local rankreq = ExperienceManager:getRankfromXP(required_xp) or "Unknown"
                trigger.action.outTextForUnit(unit:getID(),"Request rejected, insufficient rank for this tasking request.\nRequired rank: "..rankreq..", ".. required_xp .." XP",5)
                trigger.action.outSoundForGroup(gr_id, "Radio squelch.ogg")
                return false
            end
        end

        local enemy_side = utils.getEnemyCoalition(side)

        local function getDiscoveredZones()
            if side == coalition.side.BLUE then
                return stats.blue_discovered_zones
            end
            return stats.red_discovered_zones
        end

        local function executeCASRequest(u, to_zone)
            local comms = getSideCommsTowers()
            if comms < Config.tasking_requirements.comms_zones_required_for_cas then
                trigger.action.outTextForGroup(gr_id, "CMD-HQ - Negative, CAS tasking requires " .. comms .. "/"..Config.tasking_requirements.comms_zones_required_for_cas.." active COMMS towers.", 10)
                trigger.action.outSoundForGroup(gr_id, "Radio squelch.ogg")
                return
            end
            local supply_zone = resolveAirbaseSupplyZone(to_zone, AITaskTypes.CAS)
            if not supply_zone then
                trigger.action.outTextForGroup(gr_id, "Request rejected, no coalition airbase has enough supplies to fulfill this request.", 10)
                trigger.action.outSoundForGroup(gr_id, "Radio squelch.ogg")
                return
            end
            if not checkRankRequirement(u, AITaskTypes.CAS) then return end
            if not checkSupplies(u, Config.supplies.tasking_costs.CAS, supply_zone) then return end
            if TaskManager:initiateAITask(AITaskTypes.CAS, side, false, to_zone, supply_zone, true) then
                deductSupplies(u, Config.supplies.tasking_costs.CAS, supply_zone)
                trigger.action.outTextForCoalition(side, "Request accepted, CAS dispatched to " .. to_zone.name .. ", "..Config.supplies.tasking_costs.CAS.." supplies used.", 10)
                trigger.action.outSoundForCoalition(side, "Radio squelch.ogg")
            else
                trigger.action.outTextForGroup(gr_id, "CAS request failed (No assets available).", 10)
                trigger.action.outSoundForGroup(gr_id, "Radio squelch.ogg")
            end
        end

        local function executeNavalStrikeRequest(u, to_zone)
            local attack_ship_name = Config.carrier_setup.tomahawk_launcher_unit_name
            if not (Config.carrier_setup.enabled and attack_ship_name) then
                trigger.action.outTextForGroup(gr_id, "Request rejected, Naval strike unavailable.", 10)
                trigger.action.outSoundForGroup(gr_id, "Radio squelch.ogg")
                return
            end

            local u_xp = ExperienceManager:fetchUser(u)
            if not u_xp then
                trigger.action.outTextForGroup(gr_id,"Could not fetch user data",10)
                return
            end

            if u_xp.xp < Config.reward_system.naval_stike_xp_required then
                trigger.action.outTextForGroup(gr_id,"Not authorized, required rank: "..ExperienceManager:getRankfromXP(Config.reward_system.naval_stike_xp_required),10)
                trigger.action.outSoundForGroup(gr_id, "Radio squelch.ogg")
                return
            end

            local cost = Config.supplies.tasking_costs.NAVAL_STRIKE
            local supply_zone = closestSuppliedAirbase(to_zone, cost)
            if not supply_zone then
                trigger.action.outTextForGroup(gr_id, "Request rejected, no coalition airbase has " .. cost .. " supplies.", 10)
                trigger.action.outSoundForGroup(gr_id, "Radio squelch.ogg")
                return
            end
            if not checkSupplies(u, cost, supply_zone) then return end

            local ship_unit = Unit.getByName(attack_ship_name)
            if not (ship_unit and ship_unit.isExist and ship_unit:isExist()) then
                trigger.action.outTextForGroup(gr_id, "Request rejected, Naval capable asset unavailable.", 10)
                trigger.action.outSoundForGroup(gr_id, "Radio squelch.ogg")
                return
            end

            if TaskManager:requestNavalStrike(to_zone, ship_unit) then
                deductSupplies(u, cost, supply_zone)
                trigger.action.outTextForGroup(gr_id, cost .. " supplies used from " .. supply_zone.name .. ".", 10)
            else
                trigger.action.outTextForGroup(gr_id, "Request rejected, naval strike could not be launched at " .. to_zone.name .. ", no supplies used.", 10)
                trigger.action.outSoundForGroup(gr_id, "Radio squelch.ogg")
            end
        end

        local function executeAWACSRequest(u)
            local comms = getSideCommsTowers()
            if comms < Config.tasking_requirements.comms_zones_required_for_awacs then
                trigger.action.outTextForGroup(gr_id, "Request rejected, AWACS tasking requires " .. comms .. "/"..Config.tasking_requirements.comms_zones_required_for_awacs.." active COMMS towers.", 10)
                trigger.action.outSoundForGroup(gr_id, "Radio squelch.ogg")
                return
            end
            local supply_zone = TaskManager:findClosestAirbaseWithAircraftInStock(nil, side, AITaskTypes.AWACS, 2, AITaskTypes.AWACS, u:getPoint())
            if not supply_zone then
                trigger.action.outTextForGroup(gr_id, "Request rejected, no coalition airbase has enough supplies to fulfill this request.", 10)
                trigger.action.outSoundForGroup(gr_id, "Radio squelch.ogg")
                return
            end
            if not checkRankRequirement(u, AITaskTypes.AWACS) then return end
            if not checkSupplies(u, Config.supplies.tasking_costs.AWACS, supply_zone) then return end
            if TaskManager:initiateAITask(AITaskTypes.AWACS, side, false, nil, supply_zone, true) then
                deductSupplies(u, Config.supplies.tasking_costs.AWACS, supply_zone)
                trigger.action.outTextForCoalition(side, "Request accepted, AWACS dispatched from " .. supply_zone.name .. ", "..Config.supplies.tasking_costs.AWACS.." supplies used.", 10)
                trigger.action.outSoundForCoalition(side, "Radio squelch.ogg")
            else
                trigger.action.outTextForGroup(gr_id, "Request rejected, AWACS request failed (No assets available).", 10)
                trigger.action.outSoundForGroup(gr_id, "Radio squelch.ogg")
            end
        end

        local function executeTankerRequest(u)
            local comms = getSideCommsTowers()
            if comms < Config.tasking_requirements.comms_zones_required_for_tanker then
                trigger.action.outTextForGroup(gr_id, "Request rejected, TANKER tasking requires " .. comms .. "/"..Config.tasking_requirements.comms_zones_required_for_tanker.." active COMMS towers.", 10)
                trigger.action.outSoundForGroup(gr_id, "Radio squelch.ogg")
                return
            end

            local supply_zone = TaskManager:findClosestAirbaseWithSupplies(nil, side, AITaskTypes.TANKER, Config.supplies.tasking_costs.TANKER, u:getPoint())
            if not supply_zone then
                trigger.action.outTextForGroup(gr_id, "Request rejected, no coalition airbase has enough supplies to fulfill this request.", 10)
                trigger.action.outSoundForGroup(gr_id, "Radio squelch.ogg")
                return
            end

            if not checkRankRequirement(u, AITaskTypes.TANKER) then return end
            if not checkSupplies(u, Config.supplies.tasking_costs.TANKER, supply_zone) then return end

            if TaskManager:initiateAITask(AITaskTypes.TANKER, side, false, nil, supply_zone, true) then
                deductSupplies(u, Config.supplies.tasking_costs.TANKER, supply_zone)
                trigger.action.outTextForCoalition(side, "Request accepted, TANKER package dispatched from " .. supply_zone.name .. ", "..Config.supplies.tasking_costs.TANKER.." supplies used.", 10)
                trigger.action.outSoundForCoalition(side, "Radio squelch.ogg")
            else
                trigger.action.outTextForGroup(gr_id, "Request rejected, TANKER request failed.", 10)
                trigger.action.outSoundForGroup(gr_id, "Radio squelch.ogg")
            end
        end

        local function executeSEADRequest(u, to_zone)
            local comms = getSideCommsTowers()
            if comms < Config.tasking_requirements.comms_zones_required_for_sead then
                trigger.action.outTextForGroup(gr_id, "Request rejected, SEAD tasking requires " .. comms .. "/"..Config.tasking_requirements.comms_zones_required_for_sead.." active COMMS towers.", 10)
                trigger.action.outSoundForGroup(gr_id, "Radio squelch.ogg")
                return
            end
            local supply_zone = resolveAirbaseSupplyZone(to_zone, AITaskTypes.SEAD)
            if not supply_zone then
                trigger.action.outTextForGroup(gr_id, "Request rejected, no coalition airbase has enough supplies to fulfill this request.", 10)
                trigger.action.outSoundForGroup(gr_id, "Radio squelch.ogg")
                return
            end
            if not checkRankRequirement(u, AITaskTypes.SEAD) then return end
            if not checkSupplies(u, Config.supplies.tasking_costs.SEAD, supply_zone) then return end
            if TaskManager:initiateAITask(AITaskTypes.SEAD, side, false, to_zone, supply_zone, true) then
                deductSupplies(u, Config.supplies.tasking_costs.SEAD, supply_zone)
                trigger.action.outTextForCoalition(side, "Request accepted, SEAD dispatched to " .. to_zone.name .. ", "..Config.supplies.tasking_costs.SEAD.." supplies used.", 10)
                trigger.action.outSoundForCoalition(side, "Radio squelch.ogg")
            else
                trigger.action.outTextForGroup(gr_id, "Request rejected, SEAD request failed (No assets available).", 10)
                trigger.action.outSoundForGroup(gr_id, "Radio squelch.ogg")
            end
        end

        local function executeCaptureHeloRequest(u, to_zone)
            if not checkRankRequirement(u, AITaskTypes.CAPTURE_HELO) then return end

            local from_zone = utils.findClosestCaptureHeloSource(to_zone, side, nil)

            if not from_zone then
                trigger.action.outTextForGroup(gr_id, "Request rejected, no coalition logistics zone or airbase with available helicopters to dispatch from.", 8)
                trigger.action.outSoundForGroup(gr_id, "Radio squelch.ogg")
                return
            end

            if not checkSupplies(u, Config.supplies.tasking_costs.CAPTURE_HELO, from_zone) then return end

            if from_zone and TaskManager:initiateAITask(AITaskTypes.CAPTURE_HELO, side, false, to_zone, from_zone, true) then
                deductSupplies(u, Config.supplies.tasking_costs.CAPTURE_HELO, from_zone)
                trigger.action.outTextForCoalition(side, "Request accepted, Helicopter capture dispatched to " .. to_zone.name .. ", " .. Config.supplies.tasking_costs.CAPTURE_HELO .. " supplies used.", 10)
                trigger.action.outSoundForCoalition(side, "Radio squelch.ogg")
            else
                trigger.action.outTextForGroup(gr_id, "Request rejected, Helicopter capture request failed (no assets available).", 10)
                trigger.action.outSoundForGroup(gr_id, "Radio squelch.ogg")
            end
        end

        local function executeReinforcementHeloRequest(u, to_zone)
            local required_supplies = Config.operations.upgrade_required_supplies

            local max_logistics_range_m = 150000
            local logistics_candidates = {}
            for _, log_zone in ipairs(zones) do
                if log_zone.side == side and log_zone.zone_type == ZoneTypes.LOGISTICS then
                    local dist = mist.utils.get2DDist(log_zone.zone.point, to_zone.zone.point)
                    if dist <= max_logistics_range_m then
                        table.insert(logistics_candidates, {zone = log_zone, dist = dist})
                    end
                end
            end

            table.sort(logistics_candidates, function(a, b)
                return a.dist < b.dist
            end)

            local from_zone = nil
            for _, candidate in ipairs(logistics_candidates) do
                local log_zone = candidate.zone
                if (log_zone.heli_avail or 0) > 0
                and suppliesZoneHasAmmoDepot(log_zone)
                and (log_zone.local_supplies or 0) >= required_supplies then
                    from_zone = log_zone
                    break
                end
            end

            if not from_zone then
                if #logistics_candidates == 0 then
                    trigger.action.outTextForGroup(gr_id, "Request rejected, no logistics zones within 150 km of " .. to_zone.name .. ".", 10)
                else
                    trigger.action.outTextForGroup(gr_id, "Request rejected, no logistics zones within 150 km have available helicopters and supplies.", 10)
                end
                trigger.action.outSoundForGroup(gr_id, "Radio squelch.ogg")
                return
            end

            if from_zone and TaskManager:initiateAITask(AITaskTypes.REINFORCEMENT_HELO, side, false, to_zone, from_zone, true) then
                deductSupplies(u, required_supplies, from_zone)
                trigger.action.outTextForCoalition(side, "Request accepted, Reinforcement helicopter dispatched to " .. to_zone.name .. ", " .. required_supplies .. " supplies used.", 10)
                trigger.action.outSoundForCoalition(side, "Radio squelch.ogg")
            else
                trigger.action.outTextForGroup(gr_id, "Request rejected, Reinforcement helicopter request failed (no assets available).", 10)
                trigger.action.outSoundForGroup(gr_id, "Radio squelch.ogg")
            end
        end

        local function executeJTACRequest(u, to_zone)
            local comms = getSideCommsTowers()
            if comms < Config.tasking_requirements.comms_zones_required_for_jtac then
                trigger.action.outTextForGroup(gr_id, "Request rejected, JTAC tasking requires " .. comms .. "/"..Config.tasking_requirements.comms_zones_required_for_jtac.." active COMMS towers.", 10)
                trigger.action.outSoundForGroup(gr_id, "Radio squelch.ogg")
                return
            end
            local supply_zone = TaskManager:findClosestAirbaseWithSupplies(to_zone, side, AITaskTypes.JTAC, Config.supplies.tasking_costs.JTAC)
            if not supply_zone then
                trigger.action.outTextForGroup(gr_id, "Request rejected, no coalition airbase has enough supplies to fulfill this request.", 10)
                trigger.action.outSoundForGroup(gr_id, "Radio squelch.ogg")
                return
            end
            if not checkRankRequirement(u, AITaskTypes.JTAC) then return end
            if not checkSupplies(u, Config.supplies.tasking_costs.JTAC, supply_zone) then return end
            if TaskManager:initiateAITask(AITaskTypes.JTAC, side, false, to_zone, nil, true) then
                deductSupplies(u, Config.supplies.tasking_costs.JTAC, supply_zone)
                trigger.action.outTextForCoalition(side, "Request accepted, JTAC dispatched to " .. to_zone.name .. ", "..Config.supplies.tasking_costs.JTAC.." supplies used.", 10)
                trigger.action.outSoundForCoalition(side, "Radio squelch.ogg")
            else
                trigger.action.outTextForGroup(gr_id, "Request rejected, JTAC request failed (No assets available).", 10)
                trigger.action.outSoundForGroup(gr_id, "Radio squelch.ogg")
            end
        end

        local function executeCAPRequest(u, to_zone)
            local comms = getSideCommsTowers()
            if comms < Config.tasking_requirements.comms_zones_required_for_cap then
                trigger.action.outTextForGroup(gr_id, "Request rejected, CAP tasking requires " .. comms .. "/"..Config.tasking_requirements.comms_zones_required_for_cap.." active COMMS towers.", 10)
                trigger.action.outSoundForGroup(gr_id, "Radio squelch.ogg")
                return
            end
            local supply_zone = resolveAirbaseSupplyZone(to_zone, AITaskTypes.CAP)
            if not supply_zone then
                trigger.action.outTextForGroup(gr_id, "Request rejected, no coalition airbase has enough supplies to fulfill this request.", 10)
                trigger.action.outSoundForGroup(gr_id, "Radio squelch.ogg")
                return
            end
            if not checkRankRequirement(u, AITaskTypes.CAP) then return end
            if not checkSupplies(u, Config.supplies.tasking_costs.CAP, supply_zone) then return end
            if TaskManager:initiateAITask(AITaskTypes.CAP, side, false, to_zone, supply_zone, true) then
                deductSupplies(u, Config.supplies.tasking_costs.CAP, supply_zone)
                trigger.action.outTextForCoalition(side, "Request accepted, CAP dispatched to " .. to_zone.name .. ", "..Config.supplies.tasking_costs.CAP.." supplies used.", 10)
                trigger.action.outSoundForCoalition(side, "Radio squelch.ogg")
            else
                trigger.action.outTextForGroup(gr_id, "Request rejected, CAP request failed (No assets available).", 10)
                trigger.action.outSoundForGroup(gr_id, "Radio squelch.ogg")
            end
        end

        local function executeStrikeRequest(u, to_zone)
            local comms = getSideCommsTowers()
            if comms < Config.tasking_requirements.comms_zones_required_for_strike then
                trigger.action.outTextForGroup(gr_id, "Request rejected, STRIKE tasking requires " .. comms .. "/"..Config.tasking_requirements.comms_zones_required_for_strike.." active COMMS towers.", 10)
                trigger.action.outSoundForGroup(gr_id, "Radio squelch.ogg")
                return
            end
            local supply_zone = resolveAirbaseSupplyZone(to_zone, AITaskTypes.STRIKE)
            if not supply_zone then
                trigger.action.outTextForGroup(gr_id, "Request rejected, no coalition airbase has enough supplies to fulfill this request.", 10)
                trigger.action.outSoundForGroup(gr_id, "Radio squelch.ogg")
                return
            end
            if not checkRankRequirement(u, AITaskTypes.STRIKE) then return end
            if not checkSupplies(u, Config.supplies.tasking_costs.STRIKE, supply_zone) then return end
            if TaskManager:initiateAITask(AITaskTypes.STRIKE, side, false, to_zone, supply_zone, true) then
                deductSupplies(u, Config.supplies.tasking_costs.STRIKE, supply_zone)
                trigger.action.outTextForCoalition(side, "Request accepted, STRIKE dispatched to " .. to_zone.name .. ", "..Config.supplies.tasking_costs.STRIKE.." supplies used.", 10)
                trigger.action.outSoundForCoalition(side, "Radio squelch.ogg")
            else
                trigger.action.outTextForGroup(gr_id, "Request rejected, STRIKE request failed (No assets available).", 10)
                trigger.action.outSoundForGroup(gr_id, "Radio squelch.ogg")
            end
        end

        local function executeDeployGCIRequest(u, to_zone, pkg_key, pkg)
            if not to_zone or to_zone.side ~= side then
                trigger.action.outTextForGroup(gr_id, "Request rejected, target area is no longer friendly.", 8)
                trigger.action.outSoundForGroup(gr_id, "Radio squelch.ogg")
                return
            end

            local cost = pkg.cost
            local supply_zone = closestSuppliedAirbase(to_zone, cost)
            if not supply_zone then
                trigger.action.outTextForGroup(gr_id, "Request rejected, no coalition airbase has " .. cost .. " supplies.", 10)
                trigger.action.outSoundForGroup(gr_id, "Radio squelch.ogg")
                return
            end

            if pkg.radar_only then
                if not checkSupplies(u, cost, supply_zone) then return end

                if UnitHandler.spawnDispersedPackageAtZone(to_zone, pkg.units, "RDR") ~= nil then
                    deductSupplies(u, cost, supply_zone)
                    trigger.action.outTextForCoalition(side, string.format("SITREP: %s deployed at %s (%d supplies used from %s).", pkg.name, to_zone.name, cost, supply_zone.name), 10)
                    trigger.action.outSoundForCoalition(side, "radio_txrx.ogg")
                else
                    trigger.action.outTextForGroup(gr_id, "Request rejected, radar deployment failed at " .. to_zone.name .. ".", 10)
                    trigger.action.outSoundForGroup(gr_id, "Radio squelch.ogg")
                end
                return
            end

            if UnitHandler.isZoneGCIAlive(to_zone) then
                trigger.action.outTextForGroup(gr_id, "Request rejected, " .. to_zone.name .. " already has an active Lazur GCI station (CH " .. tostring(to_zone.gci_channel) .. ").", 8)
                trigger.action.outSoundForGroup(gr_id, "Radio squelch.ogg")
                return
            end

            if not UnitHandler.allocateGCIChannel(to_zone) then
                trigger.action.outTextForGroup(gr_id, "Request rejected, no free KRU channels available for this sector.", 10)
                trigger.action.outSoundForGroup(gr_id, "Radio squelch.ogg")
                return
            end

            if not checkSupplies(u, cost, supply_zone) then return end

            if UnitHandler.spawnGCIAtZone(to_zone, pkg.units, nil, pkg_key) then
                deductSupplies(u, cost, supply_zone)
                trigger.action.outTextForCoalition(side, string.format("SITREP: %s deployed at %s on Channel %d (%d supplies used from %s).", pkg.name, to_zone.name, to_zone.gci_channel or 0, cost, supply_zone.name), 10)
                trigger.action.outSoundForCoalition(side, "radio_txrx.ogg")
                CommandHandler.requestMenuRefresh(side)
            else
                trigger.action.outTextForGroup(gr_id, "Request rejected, GCI deployment failed at " .. to_zone.name .. ".", 10)
                trigger.action.outSoundForGroup(gr_id, "Radio squelch.ogg")
            end
        end

        ---@param additional_check_function function
        ---@param execute_function function
        local function buildZoneCommandList(additional_check_function, execute_function)
            local discovered_zones = getDiscoveredZones()
            local command_list = {}

            for _, zone in ipairs(zones) do
                if additional_check_function(zone, discovered_zones) then
                    table.insert(command_list, {
                        name = zone.name,
                        func = function(args)
                            args.execute(args.u, args.z) -- this executes the function (ex executeCASRequest)
                            CommandHandler.destroySelectMenu(args.gr_id) -- destroy the submenu after use
                        end,
                        arg = {u = unit, z = zone, execute = execute_function, gr_id = gr_id}
                    })
                end
            end
            return command_list
        end

        ---@param commands any[]
        ---@param no_target_message string
        local function createSelectAreaMenu(commands, no_target_message)
            local previous_select_menu = CommandHandler.temp_select_menu[gr_id]
            CommandHandler.destroySelectMenu(gr_id)

            if #commands == 0 then
                trigger.action.outTextForGroup(gr_id, no_target_message, 8)
                trigger.action.outSoundForGroup(gr_id, "Radio squelch.ogg")
                return
            end

            trigger.action.outTextForGroup(gr_id, "Select target area with the F10 Radio Menu", 8)
            trigger.action.outSoundForGroup(gr_id, "Radio squelch.ogg")

            local temp_submenu = missionCommands.addSubMenuForGroup(gr_id, "(~) Select Area")
            CommandHandler.addToMenuTracking(gr_id, temp_submenu, "tasking_temp_zone")

            local token = 1 -- this prevents a new select menu from being removed by an old timer.
            if previous_select_menu and previous_select_menu.token then
                token = previous_select_menu.token + 1
            end
            CommandHandler.temp_select_menu[gr_id] = {
                path = temp_submenu,
                token = token,
            }

            CommandHandler.buildPagedMenuForGroup(gr_id, temp_submenu, commands, 1)
            CommandHandler.scheduleTempRequestSubmenuCleanup(gr_id, token, 120)
        end

        local main_tasking_list = {
            {
                name = "Request JTAC ("..Config.supplies.tasking_costs.JTAC..")",
                task_type = AITaskTypes.JTAC,
                func = function()
                    local commands = buildZoneCommandList(function(zone, discovered)
                        return zone.side == enemy_side and utils.tableContains(discovered, zone.name)
                    end, executeJTACRequest)
                    createSelectAreaMenu(commands, "No confirmed hostile sectors. Recon required.")
                end,
                arg = nil
            },
            {
                name = "Request Naval Strike ("..Config.supplies.tasking_costs.NAVAL_STRIKE..")",
                func = function()
                    local commands = buildZoneCommandList(function(zone, discovered)
                        if not (Config.carrier_setup.enabled and Config.carrier_setup.tomahawk_launcher_unit_name) then
                            return false
                        end
                        return zone.side == enemy_side and utils.tableContains(discovered, zone.name)
                    end, executeNavalStrikeRequest)
                    createSelectAreaMenu(commands, "No launch asset available.")
                end,
                arg = nil
            },
            {
                name = "Request Capture ("..Config.supplies.tasking_costs.CAPTURE_HELO..")",
                func = function()
                    local commands = buildZoneCommandList(function(zone, discovered)
                        return zone.side == coalition.side.NEUTRAL and utils.tableContains(discovered, zone.name)
                    end, executeCaptureHeloRequest)
                    createSelectAreaMenu(commands, "No neutral zones are currently identified.")
                end,
                arg = nil
            },
            {
                name = "Request Reinforcement ("..Config.operations.upgrade_required_supplies..")",
                func = function()
                    local commands = buildZoneCommandList(function(zone, discovered)
                        return zone.side == side
                            and zone.level and zone.level < 4
                            and utils.tableContains(discovered, zone.name)
                            and not EnrouteManager:findByToZone(zone, zone.side, {AITaskTypes.REINFORCEMENT_HELO})
                    end, executeReinforcementHeloRequest)
                    createSelectAreaMenu(commands, "No eligible sectors are currently identified.")
                end,
                arg = nil
            },
            {
                name = "Request CAP ("..Config.supplies.tasking_costs.CAP..")",
                task_type = AITaskTypes.CAP,
                func = function()
                    local commands = buildZoneCommandList(function(zone, discovered)
                        return utils.tableContains(discovered, zone.name)
                    end, executeCAPRequest)
                    createSelectAreaMenu(commands, "No sectors available for patrol at this time.")
                end,
                arg = nil
            },
            {
                name = "Request CAS ("..Config.supplies.tasking_costs.CAS..")",
                task_type = AITaskTypes.CAS,
                func = function()
                    local commands = buildZoneCommandList(function(zone, discovered)
                        return zone.side == enemy_side and utils.tableContains(discovered, zone.name)
                    end, executeCASRequest)
                    createSelectAreaMenu(commands, "No confirmed hostile zones available. Continue recon.")
                end,
                arg = nil
            },
            {
                name = "Request AWACS ("..Config.supplies.tasking_costs.AWACS..")",
                task_type = AITaskTypes.AWACS,
                func = function()
                    executeAWACSRequest(unit)
                end,
                arg = nil
            },
            {
                name = "Request Tanker ("..Config.supplies.tasking_costs.TANKER..")",
                task_type = AITaskTypes.TANKER,
                func = function()
                    executeTankerRequest(unit)
                end,
                arg = nil
            },
            {
                name = "Request Strike ("..Config.supplies.tasking_costs.STRIKE..")",
                task_type = AITaskTypes.STRIKE,
                func = function()
                    local commands = buildZoneCommandList(function(zone, discovered)
                        return zone.side == enemy_side and utils.tableContains(discovered, zone.name)
                            and (zone.zone_type == ZoneTypes.LOGISTICS or zone.zone_type == ZoneTypes.COMMS
                                or zone.zone_type == ZoneTypes.AIRBASE)
                            and #TaskManager.getStrikeTargets(zone, side, true) > 0
                    end, executeStrikeRequest)
                    createSelectAreaMenu(commands, "No validated enemy infrastructure targets are available.")
                end,
                arg = nil
            },
            {
                name = "Request SEAD ("..Config.supplies.tasking_costs.SEAD..")",
                task_type = AITaskTypes.SEAD,
                func = function()
                    local commands = buildZoneCommandList(function(zone, discovered)
                        return zone.side == enemy_side and utils.tableContains(discovered, zone.name)
                            and zone.zone_type == ZoneTypes.SAMSITE
                    end, executeSEADRequest)
                    createSelectAreaMenu(commands, "No active enemy SAM sectors are currently identified.")
                end,
                arg = nil
            },
            {
                name = "Request Lazur GCI",
                submenu = (function()
                    local pkg_keys = Config.gci.package_keys
                    local items = {}
                    for _, pkg_key in ipairs(pkg_keys) do
                        local pkg = Config.gci.packages[pkg_key]
                        if pkg then
                            table.insert(items, {
                                name = string.format("%s (%d)", pkg.name, pkg.cost),
                                func = function()
                                    local commands = buildZoneCommandList(function(zone)
                                        local is_valid_type = (zone.zone_type == ZoneTypes.AIRBASE
                                            or zone.zone_type == ZoneTypes.EWSITE
                                            or zone.zone_type == ZoneTypes.COMMS
                                            or zone.zone_type == ZoneTypes.FARP
                                            or zone.zone_type == ZoneTypes.ROADBASE)
                                        if zone.side ~= side or not is_valid_type then
                                            return false
                                        end
                                        if pkg.radar_only then
                                            return true
                                        end
                                        return not UnitHandler.isZoneGCIAlive(zone)
                                            and UnitHandler.allocateGCIChannel(zone) ~= nil
                                    end, function(u, z)
                                        executeDeployGCIRequest(u, z, pkg_key, pkg)
                                    end)
                                    createSelectAreaMenu(commands, "No eligible friendly sectors available for Lazur GCI deployment.")
                                end,
                                arg = nil,
                            })
                        end
                    end
                    return items
                end)(),
            },
        }

        local era_tasking_list = {}
        for _, item in ipairs(main_tasking_list) do
            if not item.task_type or EraSystem.isTaskTypeAllowed(item.task_type) then
                table.insert(era_tasking_list, item)
            end
        end

        for _, child_path in ipairs(CommandHandler.buildPagedMenuForGroup(gr_id, tasking_main_submenu, era_tasking_list, 1)) do
            CommandHandler.trackRootChild(gr_id, "tasking_main", child_path)
        end

    end

    ---@class CommandItemPagedMenu
    ---@field submenu any
    ---@field name string
    ---@field func function|nil
    ---@field arg any|nil

    -- Helper function for GROUP menus (Supports Nested Menus)
    ---@param group_id number
    ---@param parent_menu any
    ---@param command_list CommandItemPagedMenu[]
    ---@param start_index number
    ---@return table[] paths of the items created directly under parent_menu
    function CommandHandler.buildPagedMenuForGroup(group_id, parent_menu, command_list, start_index)
        start_index = start_index or 1
        local total_items = #command_list
        local remaining = total_items - start_index + 1
        local max_per_page = 9 -- Reserve 1 slot for "Next Page"
        local created = {}

        if remaining <= 10 then
            max_per_page = 10
        end

        local end_index = math.min(start_index + max_per_page - 1, total_items)

        for i = start_index, end_index do
            local item = command_list[i]
            if item.submenu then
                -- Item is a nested menu structure
                local sub_menu = missionCommands.addSubMenuForGroup(group_id, item.name, parent_menu)
                table.insert(created, sub_menu)
                -- Recursively build the submenu
                CommandHandler.buildPagedMenuForGroup(group_id, sub_menu, item.submenu, 1)
            else
                -- Item is a standard command
                table.insert(created, missionCommands.addCommandForGroup(group_id, item.name, parent_menu, item.func, item.arg))
            end
        end

        -- If there are items left, create a Next Page submenu and recurse
        if end_index < total_items then
            local next_menu = missionCommands.addSubMenuForGroup(group_id, "Next Page >>", parent_menu)
            table.insert(created, next_menu)
            CommandHandler.buildPagedMenuForGroup(group_id, next_menu, command_list, end_index + 1)
        end
        return created
    end



    ---@param u Unit
    function CommandHandler.tallyZone(u)
        if not u or not u.isExist or not u:isExist() then return end
        local function checkTallyZone()
            if not u or not u.isExist or not u:isExist() then return end
            local unit_id = u:getID()

            local gr = u:getGroup()
            if gr and gr.isExist and gr:isExist() and u.getCoalition then
                if not u:inAir() then
                    trigger.action.outSoundForUnit(unit_id, "radio click.ogg")
                    trigger.action.outTextForUnit(unit_id, "Recon report\n Can only perform recon while airborne.",10)
                    return
                end

                for i,p in ipairs(player_cooldowns) do
                    if p.id == unit_id and timer.getTime() < p.next_avail_report then
                        trigger.action.outSoundForUnit(unit_id, "radio click.ogg")
                        return trigger.action.outTextForUnit(unit_id, "Recon report\n Next report available shortly.",5)
                    else
                        table.remove(player_cooldowns,i)
                    end
                end

                local unit_coalition = u:getCoalition()
                local found_zone = false
                local altitude_m = u:getPoint().y
                local base_range = 8000
                local max_recon_range = 30000
                local dynamic_recon_range = math.min(base_range + altitude_m, max_recon_range)

                for _,zone in ipairs(zones) do
                    if mist.utils.get2DDist(zone.zone.point,u:getPoint()) < dynamic_recon_range
                    and zone.side ~= unit_coalition
                    then
                        local is_new = false
                        if unit_coalition == coalition.side.BLUE and not utils.tableContains(stats.blue_discovered_zones,zone.name) then
                            table.insert(stats.blue_discovered_zones,zone.name)
                            is_new = true
                        elseif unit_coalition == coalition.side.RED and not utils.tableContains(stats.red_discovered_zones,zone.name) then
                            table.insert(stats.red_discovered_zones,zone.name)
                            is_new = true
                        end

                        if is_new then
                            found_zone = true
                            zone:drawF10()
                            CommandHandler.requestMenuRefresh(unit_coalition)
                        end
                    end
                end

                if not found_zone then
                    trigger.action.outTextForUnit(unit_id, "Recon report\n Nothing in the vicinity. Next report available shortly.",10)
                    trigger.action.outSoundForUnit(unit_id, "radio click.ogg")
                    for _,p in ipairs(player_cooldowns) do
                        if p.id == unit_id then return end
                    end
                    table.insert(player_cooldowns, {id=unit_id, next_avail_report=timer.getTime()+120})
                else
                    -- Add XP for intel report
                    local user = ExperienceManager:fetchUser(u)
                    if user then
                        user.unclaimed_xp = user.unclaimed_xp + Config.reward_system.xp_per_intel_report

                        trigger.action.outTextForUnit(unit_id,"Intel report, +" .. Config.reward_system.xp_per_intel_report .. "XP",10)
                    end
                    trigger.action.outTextForCoalition(unit_coalition, "Recon report\n Newly detected ground targets displayed on your F10 map.",15)
                    trigger.action.outSoundForCoalition(unit_coalition, "radio click.ogg")
                end
            end
        end
        local gr = u:getGroup()
        if not gr then return end
        local intel_path = missionCommands.addCommandForGroup(gr:getID(),"Intel Report",nil,checkTallyZone,{})
        CommandHandler.addToMenuTracking(gr:getID(), intel_path, "intel_report")
    end
end
