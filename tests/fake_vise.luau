-- A small stand-in for VISE and the game, so the script can be tested without either.
local G = {
    natives = true, calls = {}, keys = {}, pad = {}, saved = {}, logs = {}, drawn = {},
    fail = {}, tick = nil, hud = nil, unload = nil, mission = false, cutscene = false,
    pos = {}, near = {}, bloody = {}, fighting = {}, story_people = {}, gone = {}, weapon = 0x5595784F,
    vehicle = nil, radio = false, rules = {}, next_rule = 1, spawn_ok = true,
}
local function handle(n: number): string
    return string.char(n) .. string.rep("\0", 15)
end
local ME, NONE = handle(1), string.rep("\0", 16)

local answers = {
    ["PLAYER::PLAYER_PED_ID"] = function() return ME end,
    ["PLAYER::GET_MAX_WANTED_LEVEL"] = function() return 5 end,
    ["ENTITY::GET_ENTITY_COORDS"] = function(h) return G.pos[h] or { x = 0, y = 0, z = 0 } end,
    ["ENTITY::DOES_ENTITY_EXIST"] = function(h) return not G.gone[h] end,
    ["ENTITY::IS_ENTITY_A_MISSION_ENTITY"] = function(h) return G.story_people[h] == true end,
    ["ENTITY::GET_ENTITY_MODEL"] = function(h) return string.format("0x%016X", string.byte(h)) end,
    ["ENTITY::SET_ENTITY_COORDS_NO_OFFSET"] = function(h, x, y, z) G.pos[h] = { x = x, y = y, z = z } end,
    ["PED::GET_VEHICLE_PED_IS_USING"] = function() return G.vehicle or NONE end,
    ["PED::GET_PED_NEARBY_PEDS"] = function(_, cell) buffer.writeu32(cell, 0, 0x20000) end,
    ["PED::_IS_BLOODY"] = function(h) return G.bloody[h] == true end,
    ["PED::CLEAR_PED_BLOOD_DAMAGE"] = function(h) G.bloody[h] = nil end,
    ["PED::IS_PED_IN_COMBAT"] = function(h) return G.fighting[h] == true end,
    ["WEAPON::GET_CURRENT_PED_WEAPON"] = function(_, cell) buffer.writeu32(cell, 0, G.weapon) return true end,
    ["WEAPON::SET_CURRENT_PED_WEAPON"] = function(_, w) G.weapon = w end,
    ["AUDIO::_GET_ENTITY_RADIO_IS_ON"] = function() return G.radio end,
    ["AUDIO::_TURN_ENTITY_RADIO_OFF"] = function() G.radio = false return true end,
    ["ANIMSCENE::_IS_CUTSCENE_PLAYING"] = function() return G.cutscene end,
}
-- How many Luau arguments each part of a signature takes.
local WIDTH = { v3 = 3 }

local vise: any = {
    log = function(t) assert(#t <= 256, "log line too long") table.insert(G.logs, t) end,
    on_tick = function(f) G.tick = f end,
    on_unload = function(f) G.unload = f end,
    joaat = function(text: string): number
        local h = 0
        for i = 1, #text do
            h = bit32.band(h + string.byte(string.lower(text), i), 0xFFFFFFFF)
            h = bit32.band(h + bit32.lshift(h, 10), 0xFFFFFFFF)
            h = bit32.bxor(h, bit32.rshift(h, 6))
        end
        h = bit32.band(h + bit32.lshift(h, 3), 0xFFFFFFFF)
        h = bit32.bxor(h, bit32.rshift(h, 11))
        return bit32.band(h + bit32.lshift(h, 15), 0xFFFFFFFF)
    end,
    native = {
        available = function() return G.natives end,
        handle_valid = function(h) return type(h) == "string" and #h == 16 and h ~= NONE end,
        call = function(name, sig, ...)
            assert(G.tick_running, name .. " called outside a tick")
            if G.fail[name] then error("no such function") end
            local need = 0
            for part in string.gmatch(string.match(sig, "^(.-)%->") or "", "[^,]+") do
                need += WIDTH[part] or 1
            end
            assert(select("#", ...) == need, name .. " got the wrong number of values for " .. sig)
            table.insert(G.calls, { name = name, sig = sig, args = { ... } })
            local f = answers[name]
            return if f then f(...) else nil
        end,
    },
    memory = {
        read = function(at, size)
            local whole = buffer.create(0x28 + #G.near * 16)
            buffer.writeu32(whole, 0x10, #G.near)
            for i, h in ipairs(G.near) do buffer.writestring(whole, 0x28 + (i - 1) * 16, h) end
            local out = buffer.create(size)
            buffer.copy(out, 0, whole, at - 0x20000, size)
            return out
        end,
    },
    input = {
        just_pressed = function(k) return G.keys[k] == true end,
        pad_is_down = function(b) return G.pad[b] == true end,
    },
    storage = {
        get = function(k) return G.saved[k] end,
        set = function(k, v) G.saved[k] = v return true end,
    },
    spawn = {
        available = function() return G.spawn_ok end,
        add_rule = function(r) local t = G.next_rule G.next_rule += 1 G.rules[t] = r return t end,
        remove = function(t) G.rules[t] = nil return true end,
    },
    story = { is_mission_active = function() return G.mission end },
    ui = {
        on_hud = function(f) G.hud = f end,
        viewport_size = function() return 1920, 1080 end,
        measure_text = function(t) return #t * 8, 16 end,
        draw_rect = function(...) table.insert(G.drawn, { ... }) end,
        draw_text = function(_, _, t) table.insert(G.drawn, t) end,
    },
}
