--[[
    Rescue beacons for downed pilots.

    Every downed pilot that OperationManager tracks for a CSAR operation
    (OperationManager.instances[*].downed_pilots) transmits a beacon: one ADF
    frequency (AM, kHz) and one FM frequency (MHz), taken in turn from the lists
    in Config.rescue_beacons. The CSAR operation briefing gives them when the
    operation is accepted.

    To keep the radios quiet on a busy server:
      - no beacon on the guard frequency unless `guard_mhz` is set,
      - a beacon goes off after `ttl` seconds, rescued or not, and is not lit again,
      - no more than `max` beacons at once, the oldest goes off first.
    A beacon also goes off when its pilot is rescued (removed from downed_pilots).
]]

---@class RescueBeacon
---@field n number beacon number, also its place in the frequency lists
---@field p vec3 downed pilot position
---@field adf number (kHz)
---@field fm number (MHz)
---@field guard number|nil (MHz)
---@field names string[] radio transmission names
---@field t number time the beacon went on

RescueBeacons = {
    ---@type RescueBeacon[]
    active = {},
    -- positions whose beacon went off for age or for the limit: not lit again
    ---@type vec3[]
    retired = {},
    count = 0,
}
do
    -- Fallbacks for a config.json written before these options existed.
    local DEFAULTS = {
        enabled = true,
        sound = "l10n/DEFAULT/radio_beep.ogg",
        power = 1000,
        guard_mhz = 0,
        ttl = 30*60,
        max = 4,
        adf_khz = { 430, 460, 490, 520, 550, 580, 610, 640, 670, 700 },
        fm_mhz = { 30.5, 31.5, 32.5, 33.5, 34.5, 35.5, 36.5, 37.5, 38.5, 39.5 },
        tick = 30,
    }

    local function cfg(key)
        local c = Config.rescue_beacons
        local v
        if type(c) == "table" then v = c[key] end
        if v == nil then v = DEFAULTS[key] end
        return v
    end

    local function list(key)
        local v = cfg(key)
        if type(v) ~= "table" or #v == 0 then v = DEFAULTS[key] end
        return v
    end

    local function sameSpot(a, b) return mist.utils.get2DDist(a, b) < 5 end

    local function isRetired(p)
        for _, r in ipairs(RescueBeacons.retired) do
            if sameSpot(r, p) then return true end
        end
        return false
    end

    ---@param b RescueBeacon
    local function stop(b)
        for _, name in ipairs(b.names) do trigger.action.stopRadioTransmission(name) end
        MissionLogger:info("RescueBeacons: beacon " .. b.n .. " off")
    end

    ---@param p vec3
    ---@return RescueBeacon
    local function start(p)
        RescueBeacons.count = RescueBeacons.count + 1
        local n = RescueBeacons.count
        local adf_list, fm_list = list("adf_khz"), list("fm_mhz")
        local adf = tonumber(adf_list[(n - 1) % #adf_list + 1])
        local fm = tonumber(fm_list[(n - 1) % #fm_list + 1])
        local guard = tonumber(cfg("guard_mhz")) or 0
        local b = { n = n, p = { x = p.x, y = p.y or 0, z = p.z }, adf = adf, fm = fm, guard = guard > 0 and guard or nil, names = {}, t = timer.getTime() }

        local at = { x = p.x, y = land.getHeight({ x = p.x, y = p.z }) + 2, z = p.z }
        local freqs = { { adf * 1000, radio.modulation.AM, "ADF" }, { fm * 1000000, radio.modulation.FM, "FM" } }
        if b.guard then freqs[#freqs + 1] = { b.guard * 1000000, radio.modulation.AM, "GUARD" } end
        local power = tonumber(cfg("power")) or DEFAULTS.power
        for _, f in ipairs(freqs) do
            local name = "Rescue beacon " .. n .. " " .. f[3]
            trigger.action.radioTransmission(cfg("sound"), at, f[2], true, f[1], power, name)
            b.names[#b.names + 1] = name
        end
        MissionLogger:info(string.format("RescueBeacons: beacon %d on, %d kHz, %.1f MHz FM", n, adf, fm))
        return b
    end

    --- Lights and puts out beacons to match the downed pilots.
    function RescueBeacons.update()
        local wanted = {}
        local pilots = {}
        if cfg("enabled") and OperationManager and type(OperationManager.instances) == "table" then
            for _, manager in ipairs(OperationManager.instances) do
                for _, p in ipairs(manager.downed_pilots or {}) do pilots[#pilots + 1] = p end
            end
        end

        local ttl = tonumber(cfg("ttl")) or DEFAULTS.ttl
        local now = timer.getTime()
        for _, p in ipairs(pilots) do
            local found
            for _, b in ipairs(RescueBeacons.active) do
                if sameSpot(b.p, p) then found = b break end
            end
            if found and ttl > 0 and now - found.t >= ttl then
                table.insert(RescueBeacons.retired, found.p)
            elseif not found and not isRetired(p) then
                found = start(p)
                table.insert(RescueBeacons.active, found)
                wanted[found] = true
            elseif found then
                wanted[found] = true
            end
        end

        -- no more than `max` at once: the oldest go off for good
        local max = tonumber(cfg("max")) or DEFAULTS.max
        if max > 0 then
            local on = {}
            for _, b in ipairs(RescueBeacons.active) do
                if wanted[b] then on[#on + 1] = b end
            end
            table.sort(on, function(a, b) return a.n < b.n end)
            for i = 1, #on - max do
                wanted[on[i]] = nil
                table.insert(RescueBeacons.retired, on[i].p)
            end
        end

        for i = #RescueBeacons.active, 1, -1 do
            local b = RescueBeacons.active[i]
            if not wanted[b] then
                stop(b)
                table.remove(RescueBeacons.active, i)
            end
        end

        -- forget retired positions once their pilot is no longer tracked
        for i = #RescueBeacons.retired, 1, -1 do
            local still_down = false
            for _, p in ipairs(pilots) do
                if sameSpot(p, RescueBeacons.retired[i]) then still_down = true break end
            end
            if not still_down then table.remove(RescueBeacons.retired, i) end
        end
    end

    --- The beacon of the downed pilot at this position, as a line for the CSAR briefing.
    ---@param p vec3|nil
    ---@return string|nil
    function RescueBeacons.beaconText(p)
        if not p or not cfg("enabled") then return nil end
        local function find()
            for _, b in ipairs(RescueBeacons.active) do
                if sameSpot(b.p, p) then return b end
            end
            return nil
        end
        local b = find()
        if not b then
            -- the pilot may have come down since the last update
            RescueBeacons.update()
            b = find()
        end
        if not b then return nil end
        local text = string.format("Rescue beacon: %d kHz AM (ADF), %.1f MHz FM", b.adf, b.fm)
        if b.guard then text = text .. string.format(", %.1f MHz AM", b.guard) end
        return text .. "."
    end

    timer.scheduleFunction(function(_, t)
        local ok, err = pcall(RescueBeacons.update)
        if not ok then MissionLogger:error("RescueBeacons update: " .. tostring(err)) end
        return t + math.max(5, tonumber(cfg("tick")) or DEFAULTS.tick)
    end, nil, timer.getTime() + 30)
end
