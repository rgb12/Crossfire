--[[
    Profiler: how the server and the scripts are doing, written to dcs.log.

    * Every Config.profiler.interval seconds a status report: ground units and groups per side,
      aircraft (and how many are flying), players, statics, script memory, weapons in the air and
      shots fired since the previous line, and the timers and event handlers that took the most time.
    * Every Config.profiler.census_interval seconds (off by default) a census of the biggest tables
      the scripts hold and how much each grew since the previous census, to put a name on a slow
      memory leak.
    * Jupiter mark commands: "-profiler" prints the timing report (calls, total, average and longest
      time per timer and event handler since the last reset) on screen and to dcs.log, and
      "-profiler reset" zeroes it.

    Timing works by wrapping timer.scheduleFunction and world.addEventHandler, so this file is loaded
    right after config.lua: every module loaded after it has its timers and handlers measured.
    mist.main is let through untouched: it re-schedules itself every 0.01 s and would bury everything
    else, so functions run by mist.scheduleFunction (which mist.main dispatches) are not measured.
    A handler or timer that runs inside another one (S_EVENT_BIRTH fired by coalition.addGroup in a
    timer, say) is measured on its own and is also part of the outer one's time; the "Lua ... ms"
    total of the status line only adds up the outermost calls, so nothing is counted twice there. The
    wrappers are transparent: same return values (timer ids, re-schedule times), errors propagate to
    DCS exactly as before, and handler fields stay readable through the proxy (mist.removeEventHandler
    looks for handler.id). With Config.profiler.enable or .timing off nothing is patched.

    Config.json is applied by TheatreCommander.startMission, after this file has loaded. One second into
    the mission the settings are read again: if they turn timing off the engine functions are put back
    (callbacks already wrapped then simply call through), and if they turn it on the wrappers go in
    from that point.

    Times come from os.clock, which only exists when the server has de-sanitized "os" in
    MissionScripting.lua. Without it everything is counted but nothing is timed, and the reports sort
    by number of calls instead. Entries are named by where the function is defined: a module function
    by its global name (TheatreCommander.tick), anything else by file and line when loaded through the
    debug loader, or by line of tools/crossfire_script.lua when running the compiled script.
]]

---@class ProfilerEntry
---@field ms number total milliseconds
---@field n integer calls
---@field max number longest call in milliseconds

Profiler = Profiler or {}
do
    local P = Profiler

    -- A second load of this file (debug loader re-run) must not wrap its own wrappers.
    if P.uninstall then pcall(P.uninstall) end

    local DEFAULTS = {
        enable = true,
        interval = 60,
        timing = true,
        top_n = 20,
        census = false,
        census_interval = 15 * 60,
    }
    local CENSUS_SLICE = 20000        -- entries looked at per slice, one slice every 0.2 s
    local CENSUS_BUDGET = 5000000     -- entries per census at most
    local CENSUS_MIN_ENTRIES = 2000   -- tables smaller than this are not listed
    local ON_SCREEN_SECS = 30         -- how long the -profiler report stays on screen

    --- Read a Config.profiler setting. A config.json written before this block existed lacks it.
    ---@param key string
    ---@return any
    local function setting(key)
        local c = type(Config) == "table" and type(Config.profiler) == "table" and Config.profiler or nil
        local v = c and c[key]
        if v == nil then return DEFAULTS[key] end
        if type(DEFAULTS[key]) == "number" then return tonumber(v) or DEFAULTS[key] end
        return v
    end
    P.setting = setting

    local function log(text)
        if MissionLogger then MissionLogger:info("[Profiler] " .. text)
        elseif env and env.info then env.info("[Profiler] " .. text) end
    end

    local clock = (type(os) == "table" and type(os.clock) == "function") and os.clock or nil
    local now_clock = clock or function() return 0 end
    P.has_clock = clock ~= nil

    local BLUE, RED = coalition.side.BLUE, coalition.side.RED

    -- ============================================================================= measuring
    ---@type table<string, ProfilerEntry> since the previous status line
    local interval_acc = {}
    ---@type table<string, ProfilerEntry> since the last "-profiler reset"
    local profile_acc = {}
    local profile_since = timer.getTime()
    local longest = { ms = 0, key = "" }
    local calls_scheduled = 0
    local interval_top_ms = 0         -- time of the outermost calls only, for the status line total
    local shots, bursts = 0, 0

    -- The function behind each key, to name it in reports. Weak, so nothing is kept alive by it.
    local key_fn = setmetatable({}, { __mode = "v" })
    local key_cache = setmetatable({}, { __mode = "k" })

    --- Stable name for a function: where it is defined.
    ---@param fn function
    ---@param kind string "timer" or "event"
    local function keyOf(fn, kind)
        local cached = key_cache[fn]
        if cached then return cached end
        local key = kind .. " ?"
        if type(debug) == "table" and debug.getinfo then
            local ok, info = pcall(debug.getinfo, fn, "S")
            if ok and info then
                local src = info.source or ""
                -- A file has its path as source, which DCS gives without the usual "@" in front. A script
                -- run from a string has the script itself as source, so only the line is kept.
                local file = not src:find("\n") and src:match("([^/\\@]+%.lua)$") or nil
                key = kind .. " " .. (file and (file .. ":") or "line ") .. tostring(info.linedefined)
            end
        end
        key_cache[fn] = key
        key_fn[key] = fn
        return key
    end

    -- Nesting of measured calls. DCS calls timers and handlers one at a time, so a measured call that
    -- starts while another is running was started by it. The depth is tied to the mission time, so a
    -- callback that raised an error (and so never stepped back out) cannot skew a later frame.
    local depth, depth_at = 0, -1

    ---@return boolean outermost
    local function enter()
        local t = timer.getTime()
        if depth_at ~= t then depth, depth_at = 0, t end
        depth = depth + 1
        return depth == 1
    end

    local function leave()
        if depth > 0 then depth = depth - 1 end
    end

    local function record(key, ms, outermost)
        if outermost then interval_top_ms = interval_top_ms + ms end
        local a = interval_acc[key]
        if not a then a = { ms = 0, n = 0, max = 0 } interval_acc[key] = a end
        a.ms, a.n = a.ms + ms, a.n + 1
        if ms > longest.ms then longest.ms, longest.key = ms, key end
        local p = profile_acc[key]
        if not p then p = { ms = 0, n = 0, max = 0 } profile_acc[key] = p end
        p.ms, p.n = p.ms + ms, p.n + 1
        if ms > p.max then p.max = ms end
    end

    -- ============================================================================= wrappers
    -- The engine functions as they were before this file patched them.
    local orig = {
        schedule = timer.scheduleFunction,
        add = world.addEventHandler,
        remove = world.removeEventHandler,
    }
    P.timing_active = false
    local installed = false
    local proxies = {}

    local function wrappedSchedule(fn, arg, when)
        if not P.timing_active or type(fn) ~= "function" or (type(mist) == "table" and fn == mist.main) then
            return orig.schedule(fn, arg, when)
        end
        calls_scheduled = calls_scheduled + 1
        local key = keyOf(fn, "timer")
        return orig.schedule(function(a, t)
            if not P.timing_active then return fn(a, t) end
            local outermost = enter()
            local c0 = now_clock()
            local r = fn(a, t)
            record(key, (now_clock() - c0) * 1000, outermost)
            leave()
            return r
        end, arg, when)
    end

    local function wrappedAdd(handler)
        if not P.timing_active or type(handler) ~= "table" then
            return orig.add(handler)
        end
        local proxy = proxies[handler]
        if not proxy then
            proxy = setmetatable({
                onEvent = function(_, event)
                    local f = handler.onEvent
                    if not P.timing_active then return f(handler, event) end
                    local outermost = enter()
                    local c0 = now_clock()
                    local r = f(handler, event)
                    record(keyOf(f, "event"), (now_clock() - c0) * 1000, outermost)
                    leave()
                    return r
                end,
            }, { __index = handler })
            proxies[handler] = proxy
        end
        return orig.add(proxy)
    end

    local function wrappedRemove(handler)
        local proxy = handler ~= nil and proxies[handler] or nil
        if proxy then
            proxies[handler] = nil
            return orig.remove(proxy)
        end
        return orig.remove(handler)
    end

    local function install()
        if installed or type(orig.schedule) ~= "function" or type(orig.add) ~= "function" then return end
        timer.scheduleFunction = wrappedSchedule
        world.addEventHandler = wrappedAdd
        if type(orig.remove) == "function" then world.removeEventHandler = wrappedRemove end
        installed = true
        P.timing_active = true
    end

    --- Put the engine functions back. Callbacks wrapped before keep calling straight through.
    --- The remove wrapper stays while handlers registered through a proxy are still in DCS.
    function P.uninstall()
        P.timing_active = false
        if not installed then return end
        -- Only undo what is still ours: a script that wrapped on top of us keeps its wrapper.
        if timer.scheduleFunction == wrappedSchedule then timer.scheduleFunction = orig.schedule end
        if world.addEventHandler == wrappedAdd then world.addEventHandler = orig.add end
        if next(proxies) == nil and world.removeEventHandler == wrappedRemove then
            world.removeEventHandler = orig.remove
        end
        installed = false
    end

    -- ============================================================================= naming
    local STDLIB = { _G = true, package = true, string = true, table = true, math = true, coroutine = true,
        debug = true, io = true, os = true, lfs = true }
    local name_index, name_index_at = nil, -math.huge

    --- function -> "Module.name" for the functions held by global tables (one level deep).
    --- Rebuilt at most every ten minutes and only when a report needs a name.
    local function nameOf(key)
        local fn = key_fn[key]
        if not fn then return nil end
        local now = timer.getTime()
        if not name_index or now - name_index_at > 600 then
            name_index, name_index_at = {}, now
            for gk, gv in pairs(_G) do
                if type(gk) == "string" and not STDLIB[gk] then
                    if type(gv) == "function" then
                        name_index[gv] = name_index[gv] or gk
                    elseif type(gv) == "table" and gv ~= P then
                        for k, v in pairs(gv) do
                            if type(v) == "function" and type(k) == "string" and not name_index[v] then
                                name_index[v] = gk .. "." .. k
                            end
                        end
                    end
                end
            end
        end
        return name_index[fn]
    end

    local function label(key)
        local name = nameOf(key)
        if name then return name .. " (" .. key .. ")" end
        return key
    end

    local function sortedRows(acc)
        local rows = {}
        for key, a in pairs(acc) do rows[#rows + 1] = { key = key, ms = a.ms, n = a.n, max = a.max } end
        if clock then
            table.sort(rows, function(x, y) return x.ms > y.ms end)
        else
            table.sort(rows, function(x, y) return x.n > y.n end)
        end
        return rows
    end

    -- ============================================================================= counting
    local function groupActive(g)
        local ok, u = pcall(g.getUnit, g, 1)
        if not ok or not u then return false end
        local oka, active = pcall(u.isActive, u)
        -- late-activated templates exist in the mission but are not in the game
        return not (oka and active == false)
    end

    local function countUnits()
        local c = { ground = { [BLUE] = 0, [RED] = 0 }, groups = { [BLUE] = 0, [RED] = 0 },
            air = { [BLUE] = 0, [RED] = 0 }, players = { [BLUE] = 0, [RED] = 0 }, statics = 0, flying = 0 }
        for _, side in ipairs({ BLUE, RED }) do
            for _, g in ipairs(coalition.getGroups(side, Group.Category.GROUND) or {}) do
                if groupActive(g) then
                    c.groups[side] = c.groups[side] + 1
                    c.ground[side] = c.ground[side] + (g:getSize() or 0)
                end
            end
            for _, cat in ipairs({ Group.Category.AIRPLANE, Group.Category.HELICOPTER }) do
                for _, g in ipairs(coalition.getGroups(side, cat) or {}) do
                    if groupActive(g) then
                        for _, u in ipairs(g:getUnits() or {}) do
                            if u:isExist() then
                                c.air[side] = c.air[side] + 1
                                if u:inAir() then c.flying = c.flying + 1 end
                            end
                        end
                    end
                end
            end
            c.players[side] = #(coalition.getPlayers(side) or {})
            c.statics = c.statics + #(coalition.getStaticObjects(side) or {})
        end
        return c
    end
    P.countUnits = countUnits

    local function weaponsInAir()
        local n = 0
        local ok = pcall(function()
            world.searchObjects(Object.Category.WEAPON,
                { id = world.VolumeType.SPHERE, params = { point = { x = 0, y = 0, z = 0 }, radius = 3000000 } },
                function() n = n + 1 return true end)
        end)
        return ok and n or nil
    end

    -- Shots and gun bursts since the previous line. Registered on the engine directly: not timed.
    local shot_counter = {
        onEvent = function(_, event)
            if not event then return end
            if event.id == world.event.S_EVENT_SHOT then shots = shots + 1
            elseif event.id == world.event.S_EVENT_SHOOTING_START then bursts = bursts + 1 end
        end,
    }

    -- ============================================================================= status line
    local last_sim, last_wall = nil, nil

    --- The status line of one interval, and a fresh start for the next.
    ---@return string
    function P.statusLine()
        local rows = sortedRows(interval_acc)
        local total_ms, calls = interval_top_ms, 0
        for _, r in ipairs(rows) do calls = calls + r.n end
        local top = {}
        for i = 1, math.min(5, setting("top_n"), #rows) do
            local r = rows[i]
            if clock and r.ms < 1 then break end
            top[#top + 1] = "        " .. (clock and string.format("%5.0f ms  ", r.ms) or "")
                .. string.format("%6d %s  %s", r.n, r.n == 1 and "call " or "calls", label(r.key))
        end

        local now_sim, now_wall = timer.getTime(), clock and clock() or nil
        local wall = (now_wall and last_wall) and (now_wall - last_wall) or nil
        local sim = last_sim and (now_sim - last_sim) or nil
        last_sim, last_wall = now_sim, now_wall

        local lua
        if not P.timing_active then
            lua = "timing off"
        elseif clock then
            lua = string.format("%.0f ms", total_ms)
            if wall and wall > 0 then
                lua = lua .. string.format(" (%.1f%% of %.0f s real time, %.0f s of mission)", total_ms / wall / 10, wall, sim or 0)
            end
        else
            lua = "not timed (no os.clock)"
        end

        local ok, c = pcall(countUnits)
        local units = ok and string.format(
            "    Ground units:  red %d in %d groups, blue %d in %d groups\n    Aircraft:      red %d, blue %d (%d flying)\n    Players:       red %d, blue %d\n    Statics:       %d",
            c.ground[RED], c.groups[RED], c.ground[BLUE], c.groups[BLUE], c.air[RED], c.air[BLUE], c.flying,
            c.players[RED], c.players[BLUE], c.statics) or ("    Units:         not counted, " .. tostring(c))
        local w = weaponsInAir()
        local okm, kb = pcall(collectgarbage, "count")

        local lines = {
            string.format("Status at %d s of mission", math.floor(now_sim)),
            "    Script time:   " .. lua,
            string.format("    Script calls:  %d, %d timers set", calls, calls_scheduled),
            string.format("    Memory:        %.0f MB", okm and kb / 1024 or 0),
            units,
            string.format("    Weapons:       %s in the air, %d shots, %d gun bursts", w and tostring(w) or "not counted", shots, bursts),
        }
        if clock and longest.ms > 0 then
            lines[#lines + 1] = string.format("    Longest call:  %.0f ms, %s", longest.ms, label(longest.key))
        end
        if #top > 0 then
            lines[#lines + 1] = clock and "    Slowest:" or "    Most called:"
            lines[#lines + 1] = table.concat(top, "\n")
        end

        interval_acc, longest, calls_scheduled, shots, bursts = {}, { ms = 0, key = "" }, 0, 0, 0
        interval_top_ms = 0
        return table.concat(lines, "\n")
    end

    -- ============================================================================= profile report
    --- Report since the last reset: top entries by total time (by calls without a clock).
    --- Columns for the log; one sentence per row on screen, where the font would not line them up.
    ---@param on_screen boolean|nil
    ---@return string
    function P.report(on_screen)
        local rows = sortedRows(profile_acc)
        local window = timer.getTime() - profile_since
        local lines = {}
        if not P.timing_active then
            lines[#lines + 1] = "Timing is off (Config.profiler.enable / timing)"
        end
        lines[#lines + 1] = string.format("%s in the last %.0f s of mission",
            clock and "Slowest functions" or "Most called functions (no os.clock, nothing timed)", window)
        if on_screen then
            lines[#lines + 1] = ""
        else
            lines[#lines + 1] = clock and "       Total     Average     Longest    Calls   Function" or "       Calls   Function"
        end
        local shown = 0
        for i = 1, math.min(setting("top_n"), #rows) do
            local r = rows[i]
            if clock and r.ms < 1 then break end
            shown = i
            local times = ""
            if on_screen then
                if clock then times = string.format("%.0f ms total, %.0f ms longest, ", r.ms, r.max) end
                lines[#lines + 1] = string.format("%s:  %s%d %s", label(r.key), times, r.n, r.n == 1 and "call" or "calls")
            else
                if clock then times = string.format("%9.0f ms %8.2f ms %8.0f ms", r.ms, r.ms / r.n, r.max) end
                lines[#lines + 1] = string.format(clock and "%s %8d   %s" or "%s%12d   %s", times, r.n, label(r.key))
            end
        end
        if shown < #rows then
            lines[#lines + 1] = string.format("%s%d more not listed", on_screen and "\n" or "    ", #rows - shown)
        end
        return table.concat(lines, "\n")
    end

    --- Zero the profile counters.
    function P.reset()
        profile_acc = {}
        profile_since = timer.getTime()
    end

    --- Jupiter "-profiler [reset]".
    ---@param arg string|nil
    function P.markCommand(arg)
        if arg and tostring(arg):lower() == "reset" then
            P.reset()
            trigger.action.outText("Profiler: profile counters reset.", 10)
            return
        end
        log(P.report())
        trigger.action.outText(P.report(true), ON_SCREEN_SECS)
    end

    -- ============================================================================= memory census
    -- Walks what the scripts can reach from the globals (tables, and the tables that functions keep
    -- in their upvalues), counts entries and string bytes per table, and lists the biggest and the
    -- fastest growing. It works in small slices spread over many frames, so it cannot stall the server.
    local CENSUS_SKIP_PATH = { ["env.mission"] = true, ["env.warehouses"] = true }  -- the mission file itself
    local census_last = {}
    local run = nil

    function P.censusBegin()
        run = { seen = {}, queue = {}, head = 1, sizes = {}, visited = 0 }
        local function push(value, path, level)
            if run.seen[value] or CENSUS_SKIP_PATH[path] then return end
            run.seen[value] = true
            run.queue[#run.queue + 1] = { v = value, p = path, d = level }
        end
        run.push = push
        run.seen[P], run.seen[run], run.seen[run.seen], run.seen[run.queue], run.seen[run.sizes] = true, true, true, true, true
        for k, v in pairs(_G) do
            local tv = type(v)
            if (tv == "table" or tv == "function") and type(k) == "string" and not STDLIB[k] then push(v, k, 1) end
        end
    end

    --- Looks at about `slice` more entries; returns the finished line, or nil while there is more to do.
    ---@param slice integer|nil
    ---@return string|nil
    function P.censusStep(slice)
        if not run then return nil end
        local has_upvalues = type(debug) == "table" and type(debug.getupvalue) == "function"
        local stop_at = run.visited + (slice or CENSUS_SLICE)
        local queue, push = run.queue, run.push
        while run.head <= #queue and run.visited < stop_at and run.visited < CENSUS_BUDGET do
            local item = queue[run.head]
            queue[run.head] = false
            run.head = run.head + 1
            local v, path, level = item.v, item.p, item.d
            if type(v) == "function" then
                if has_upvalues then
                    for i = 1, 60 do
                        local name, up = debug.getupvalue(v, i)
                        if not name then break end
                        run.visited = run.visited + 1
                        if type(up) == "table" and level < 7 then push(up, path .. "^" .. name, level + 1) end
                    end
                end
            else
                local n, bytes = 0, 0
                for k, child in pairs(v) do
                    n = n + 1
                    local tc = type(child)
                    if tc == "string" then bytes = bytes + #child
                    elseif (tc == "table" or tc == "function") and level < 7 then
                        push(child, path .. "." .. tostring(k):sub(1, 40), level + 1)
                    end
                    if type(k) == "string" then bytes = bytes + #k end
                end
                run.visited = run.visited + n
                run.sizes[#run.sizes + 1] = { path = path, n = n, bytes = bytes }
            end
        end
        local complete = run.head > #queue
        if not complete and run.visited < CENSUS_BUDGET then return nil end
        local now_sizes, out = {}, {}
        for _, e in ipairs(run.sizes) do
            now_sizes[e.path] = e.n
            if e.n >= CENSUS_MIN_ENTRIES or e.bytes >= 1024 * 1024 then
                e.grow = census_last[e.path] and (e.n - census_last[e.path]) or nil
                out[#out + 1] = e
            end
        end
        census_last = now_sizes
        table.sort(out, function(a, b)
            local ga, gb = a.grow or 0, b.grow or 0
            if ga ~= gb then return ga > gb end
            return a.n > b.n
        end)
        local parts = {}
        for i = 1, math.min(10, #out) do
            local e = out[i]
            parts[#parts + 1] = string.format("%s %d%s%s", e.path, e.n, e.grow and string.format(" (%+d)", e.grow) or "",
                e.bytes >= 1024 * 1024 and string.format(" %.0f MB of text", e.bytes / 1048576) or "")
        end
        local line = string.format("census of %d tables, %d entries%s | biggest growth first: %s", #run.sizes, run.visited,
            complete and "" or " (budget reached, partial)", #parts > 0 and table.concat(parts, "; ") or "nothing above the listing size")
        run = nil
        return line
    end

    --- The whole census in one go (by hand from a console).
    function P.census()
        P.censusBegin()
        local line
        repeat line = P.censusStep(1000000) until line
        return line
    end

    -- ============================================================================= timers
    -- The profiler's own timers go to the engine directly so they do not measure themselves.
    local function statusTick(_, t)
        if setting("enable") ~= true then return nil end
        local ok, line = pcall(P.statusLine)
        log(ok and line or ("status line failed: " .. tostring(line)))
        return t + math.max(10, setting("interval"))
    end

    local census_running = false
    local function censusTick(_, t)
        if setting("enable") ~= true or setting("census") ~= true then return nil end
        if not census_running then
            census_running = true
            local ok, err = pcall(P.censusBegin)
            if not ok then
                census_running, run = false, nil
                log("census failed: " .. tostring(err))
                return t + math.max(60, setting("census_interval"))
            end
        end
        local ok, line = pcall(P.censusStep, CENSUS_SLICE)
        if ok and not line then return t + 0.2 end          -- more to look at: a little every fifth of a second
        census_running, run = false, nil
        log(ok and line or ("census failed: " .. tostring(line)))
        return t + math.max(60, setting("census_interval"))
    end

    --- Second look at the settings, once config.json has been applied by startMission.
    local function settle()
        local enabled = setting("enable") == true
        local timing = enabled and setting("timing") == true
        if timing and not installed then
            install()
            log("timing turned on by the loaded config: timers started before now are not timed")
        elseif not timing and installed then
            P.uninstall()
            log("timing turned off by the loaded config")
        end
        if not enabled then return nil end
        pcall(orig.add, shot_counter)
        orig.schedule(statusTick, nil, timer.getTime() + math.max(10, setting("interval")))
        if setting("census") == true then
            orig.schedule(censusTick, nil, timer.getTime() + 5 * 60)
        end
        log("running: status line every " .. tostring(math.max(10, setting("interval"))) .. " s, timing "
            .. (P.timing_active and (clock and "on" or "on (counts only, no os.clock)") or "off")
            .. ", census " .. (setting("census") == true and ("every " .. tostring(math.max(60, setting("census_interval"))) .. " s") or "off"))
        return nil
    end

    if setting("enable") == true and setting("timing") == true then install() end
    orig.schedule(settle, nil, timer.getTime() + 1)
end
