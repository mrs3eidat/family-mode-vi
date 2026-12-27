-- Family Mode: a calmer free roam for when kids or family are around.
-- SPDX-License-Identifier: MIT
--
-- A VISE script. It holds no game files and changes none: everything is done
-- by calling the game's own functions while it runs, and undone when it is
-- switched off.
--
-- F8  opens the settings (asks for the PIN if one is set)
-- F7  covers the whole screen at once, and uncovers it again
--     On a pad: hold both sticks in for half a second.

local MENU_KEY = "F8"
local COVER_KEY = "F7"
local PAD_HOLD_S = 0.5

local SCAN_EVERY_S = 0.5 -- how often people nearby are looked at
local MAX_PEOPLE = 48 -- at most this many per look
local PLACE_RADIUS = 35.0 -- metres around a blocked place
local PLACE_HEIGHT = 15.0
local MAX_PLACES = 64
local MAX_HIDDEN = 64
local UNARMED = 0x5595784F
local DEFAULT_MAX_WANTED = 6

if not vise.native.available() then
    vise.log("family_mode: game functions are not available here; idle")
    return
end

type Place = { x: number, y: number, z: number }
type Pos = { x: number, y: number, z: number }

-- ---------------------------------------------------------------------------
-- Saved settings
-- ---------------------------------------------------------------------------

local FEATURES = { "no_weapons", "no_police", "no_harm", "no_blood", "no_talking", "no_radio", "cover_story" }

local on = true
local want: { [string]: boolean } = {}
for _, name in ipairs(FEATURES) do
    want[name] = true
end
local places: { Place } = {}
local hidden: { string } = {}
local pin_mark: string? = nil

local function finite(v: any): boolean
    return type(v) == "number" and v == v and math.abs(v) < 1e7
end

local function load_settings()
    local ok, saved = pcall(vise.storage.get, "settings")
    if not ok or type(saved) ~= "table" then
        return
    end
    if type(saved.on) == "boolean" then
        on = saved.on
    end
    if type(saved.want) == "table" then
        for _, name in ipairs(FEATURES) do
            if type(saved.want[name]) == "boolean" then
                want[name] = saved.want[name]
            end
        end
    end
    if type(saved.places) == "table" then
        for _, p in ipairs(saved.places) do
            if type(p) == "table" and finite(p.x) and finite(p.y) and finite(p.z) and #places < MAX_PLACES then
                table.insert(places, { x = p.x, y = p.y, z = p.z })
            end
        end
    end
    if type(saved.hidden) == "table" then
        for _, m in ipairs(saved.hidden) do
            if type(m) == "string" and string.match(m, "^0x%x+$") and #hidden < MAX_HIDDEN then
                table.insert(hidden, m)
            end
        end
    end
    if type(saved.pin) == "string" then
        pin_mark = saved.pin
    end
end

local function save_settings(): boolean
    local ok, done = pcall(vise.storage.set, "settings", {
        on = on,
        want = want,
        places = places,
        hidden = hidden,
        pin = pin_mark,
    })
    if not ok or done == false then
        vise.log("family_mode: the settings could not be saved")
        return false
    end
    return true
end

-- Keeps the PIN out of plain sight in the settings file. It is a child lock,
-- not real security: anyone who can edit the files can remove it.
local function mark_of(pin: string): string
    return string.format("%08X", vise.joaat("family-mode:" .. pin))
end

-- ---------------------------------------------------------------------------
-- Calling the game
-- ---------------------------------------------------------------------------

local broken: { [string]: boolean } = {} -- features whose game call failed
local reported: { [string]: boolean } = {}

local function call(feature: string?, name: string, signature: string, ...): (boolean, any)
    local ok, result = pcall(vise.native.call, name, signature, ...)
    if not ok then
        if feature then
            broken[feature] = true
        end
        if not reported[name] then
            reported[name] = true
            vise.log("family_mode: " .. name .. " failed: " .. string.sub(tostring(result), 1, 120))
        end
    end
    return ok, result
end

local function yes(feature: string?, name: string, signature: string, ...): boolean
    local ok, result = call(feature, name, signature, ...)
    return ok and result == true
end

local function player(): string?
    local ok, ped = call(nil, "PLAYER::PLAYER_PED_ID", "->h")
    if ok and vise.native.handle_valid(ped) then
        return ped
    end
    return nil
end

local function position(entity: string): Pos?
    local ok, p = call(nil, "ENTITY::GET_ENTITY_COORDS", "h,b->v3", entity, false)
    if ok and type(p) == "table" and finite(p.x) and finite(p.y) and finite(p.z) then
        return { x = p.x, y = p.y, z = p.z }
    end
    return nil
end

local function vehicle_of(ped: string): string?
    local ok, veh = call(nil, "PED::GET_VEHICLE_PED_IS_USING", "h,b->h", ped, false)
    if ok and vise.native.handle_valid(veh) then
        return veh
    end
    return nil
end

-- GET_PED_NEARBY_PEDS writes the address of a list: the count is at +0x10 and
-- the 16-byte handles start at +0x28. Anything that looks wrong is ignored.
local function people_near(ped: string): { string }
    local found: { string } = {}
    local cell = buffer.create(64)
    if not call(nil, "PED::GET_PED_NEARBY_PEDS", "h,buf,i32->", ped, cell, -1) then
        return found
    end
    local address = buffer.readu32(cell, 0) + buffer.readu32(cell, 4) * 4294967296
    if address < 0x10000 then
        return found
    end
    local okh, header = pcall(vise.memory.read, address, 0x18)
    if not okh or not header then
        return found
    end
    local count = buffer.readu32(header, 0x10)
    if count == 0 or count > 512 or buffer.readu32(header, 0x14) ~= 0 then
        return found
    end
    count = math.min(count, MAX_PEOPLE)
    local okl, list = pcall(vise.memory.read, address + 0x28, count * 16)
    if not okl or not list then
        return found
    end
    for i = 0, count - 1 do
        local handle = buffer.readstring(list, i * 16, 16)
        if handle ~= ped and vise.native.handle_valid(handle) then
            table.insert(found, handle)
        end
    end
    return found
end

-- ---------------------------------------------------------------------------
-- Small message at the side of the screen
-- ---------------------------------------------------------------------------

local note, note_left = "", 0.0

local function say(text: string)
    note, note_left = text, 5.0
    vise.log("family_mode: " .. text)
end

-- ---------------------------------------------------------------------------
-- No weapons
-- ---------------------------------------------------------------------------

local WEAPON_INPUTS = {
    "INPUT_ATTACK", "INPUT_AIM", "INPUT_COVER_AIM", "INPUT_ACCURATE_AIM", "INPUT_AIM_IN_AIR",
    "INPUT_DRAW_WEAPON", "INPUT_TOGGLE_HOLSTER", "INPUT_VEH_TOGGLE_HOLSTER",
    "INPUT_SELECT_NEXT_WEAPON", "INPUT_SELECT_PREV_WEAPON", "INPUT_PREV_WEAPON", "INPUT_NEXT_WEAPON",
    "INPUT_WEAPON_SPECIAL", "INPUT_WEAPON_SPECIAL_TWO",
    "INPUT_VEH_AIM", "INPUT_VEH_ATTACK", "INPUT_VEH_PASSENGER_AIM", "INPUT_VEH_PASSENGER_ATTACK",
    "INPUT_VEHICLE_MELEE", "INPUT_VEH_FLY_ATTACK", "INPUT_VEH_FLY_ATTACK_CAMERA",
    "INPUT_VEH_PLANE_AIM", "INPUT_VEH_PLANE_ATTACK", "INPUT_VEH_HELI_AIM",
    "INPUT_VEH_DRAFT_AIM", "INPUT_VEH_DRAFT_ATTACK", "INPUT_VEH_BOAT_AIM", "INPUT_VEH_BOAT_ATTACK",
    "INPUT_VEH_CAR_AIM", "INPUT_VEH_CAR_ATTACK", "INPUT_PARACHUTE_ATTACK",
    "INPUT_MELEE_ATTACK", "INPUT_MELEE_ATTACK_LIGHT", "INPUT_MELEE_ATTACK_HEAVY",
    "INPUT_MELEE_ATTACK_COMBO", "INPUT_MELEE_GRAPPLE", "INPUT_MELEE_GRAPPLE_ATTACK",
    "INPUT_MELEE_GRAPPLE_ATTACK_LIGHT", "INPUT_HOGTIE", "INPUT_INTERACT_LOCKON_ROB",
}
local RADIO_INPUTS = {
    "INPUT_VEH_NEXT_RADIO", "INPUT_VEH_PREV_RADIO", "INPUT_VEH_NEXT_RADIO_TRACK", "INPUT_VEH_PREV_RADIO_TRACK",
}

local function hashes(names: { string }): { number }
    local out = {}
    for _, name in ipairs(names) do
        table.insert(out, vise.joaat(name))
    end
    return out
end

local WEAPON_HASHES = hashes(WEAPON_INPUTS)
local RADIO_HASHES = hashes(RADIO_INPUTS)

local function block_inputs(feature: string, list: { number })
    for _, hash in ipairs(list) do
        call(feature, "PAD::DISABLE_CONTROL_ACTION", "i32,u32,b->", 0, hash, false)
    end
end

local function put_weapon_away(ped: string)
    local cell = buffer.create(16)
    local held = yes("no_weapons", "WEAPON::GET_CURRENT_PED_WEAPON", "h,buf,i32,b->b", ped, cell, 0, false)
    local weapon = buffer.readu32(cell, 0)
    if held and weapon ~= 0 and weapon ~= UNARMED then
        call("no_weapons", "WEAPON::SET_CURRENT_PED_WEAPON", "h,u32,b,i32,b,b,i32->", ped, UNARMED, true, 0, false, false, 0)
    end
end

-- ---------------------------------------------------------------------------
-- No police
-- ---------------------------------------------------------------------------

local police_off = false
local max_wanted_before = DEFAULT_MAX_WANTED

local function hold_police_off(ped: string)
    if not police_off then
        local ok, level = call(nil, "PLAYER::GET_MAX_WANTED_LEVEL", "->i32")
        max_wanted_before = if ok and type(level) == "number" and level >= 1 and level <= 10
            then level
            else DEFAULT_MAX_WANTED
        police_off = true
    end
    call("no_police", "PLAYER::SET_MAX_WANTED_LEVEL", "i32->", 0)
    call("no_police", "PLAYER::SET_PLAYER_WANTED_LEVEL", "h,i32->", ped, 0)
    call("no_police", "PLAYER::SET_POLICE_IGNORE_PLAYER", "h,b->", ped, true)
    call("no_police", "PLAYER::SET_EVERYONE_IGNORE_PLAYER", "h,b->", ped, true)
end

local function give_police_back(ped: string?)
    if not police_off then
        return
    end
    police_off = false
    call(nil, "PLAYER::SET_MAX_WANTED_LEVEL", "i32->", max_wanted_before)
    if ped then
        call(nil, "PLAYER::SET_POLICE_IGNORE_PLAYER", "h,b->", ped, false)
        call(nil, "PLAYER::SET_EVERYONE_IGNORE_PLAYER", "h,b->", ped, false)
    end
end

-- ---------------------------------------------------------------------------
-- People: not hurt, not bloody, not talking
-- ---------------------------------------------------------------------------

type Touched = { safe: boolean?, clean: boolean?, quiet: boolean? }
local touched: { [string]: Touched } = {}

local function set_safe(who: string, t: Touched, value: boolean)
    if (t.safe == true) ~= value then
        call("no_harm", "ENTITY::SET_ENTITY_INVINCIBLE", "h,b->", who, value)
        t.safe = value
    end
end

local function set_clean(who: string, t: Touched, value: boolean)
    if (t.clean == true) ~= value then
        call("no_blood", "PED::_SET_BLOOD_POOLS_ENABLED_FOR_PED", "h,b->", who, not value)
        t.clean = value
    end
end

local function set_quiet(who: string, t: Touched, value: boolean)
    if (t.quiet == true) ~= value then
        call("no_talking", "AUDIO::_SET_SPEECH_DISABLED_FOR_PED", "h,b->", who, value)
        call("no_talking", "AUDIO::SET_IS_SCRIPTED_SPEECH_DISABLED", "h,b->", who, value)
        call("no_talking", "AUDIO::DISABLE_PED_PAIN_AUDIO", "h,b->", who, value)
        t.quiet = value
    end
end

local function look_after(who: string, me: string)
    local t = touched[who]
    if not t then
        t = {}
        touched[who] = t
    end
    -- People the story placed are left able to be hurt, or a mission could
    -- never end if it is played with the cover off.
    local story_person = who ~= me and yes(nil, "ENTITY::IS_ENTITY_A_MISSION_ENTITY", "h->b", who)
    set_safe(who, t, want.no_harm and not story_person)
    set_clean(who, t, want.no_blood)
    set_quiet(who, t, want.no_talking)
    if want.no_blood and yes("no_blood", "PED::_IS_BLOODY", "h->b", who) then
        call("no_blood", "PED::CLEAR_PED_BLOOD_DAMAGE", "h->", who)
        local p = position(who)
        if p then
            call("no_blood", "GRAPHICS::REMOVE_DECALS_IN_RANGE", "v3,f32->", p.x, p.y, p.z, 6.0)
        end
    end
    if who ~= me and want.no_harm and not story_person then
        if yes("no_harm", "PED::IS_PED_IN_COMBAT", "h,h->b", who, me) then
            call("no_harm", "TASK::CLEAR_PED_TASKS", "h,b,b->", who, true, true)
        end
    end
end

local function forget_people(all: boolean)
    for who, t in pairs(touched) do
        local there = yes(nil, "ENTITY::DOES_ENTITY_EXIST", "h->b", who)
        if there and all then
            set_safe(who, t, false)
            set_clean(who, t, false)
            set_quiet(who, t, false)
        end
        if all or not there then
            touched[who] = nil
        end
    end
end

-- ---------------------------------------------------------------------------
-- No radio
-- ---------------------------------------------------------------------------

local function radio_off(ped: string)
    local veh = vehicle_of(ped)
    if veh and yes("no_radio", "AUDIO::_GET_ENTITY_RADIO_IS_ON", "h,b->b", veh, false) then
        call("no_radio", "AUDIO::_TURN_ENTITY_RADIO_OFF", "h,b->b", veh, true)
    end
end

-- ---------------------------------------------------------------------------
-- Blocked places
-- ---------------------------------------------------------------------------

local trail: { Pos } = {} -- where the player has been, newest last

local function flat_distance(a: Pos, b: Pos): number
    return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2)
end

local function in_place(p: Pos, extra: number): boolean
    for _, place in ipairs(places) do
        if flat_distance(p, place) <= PLACE_RADIUS + extra and math.abs(p.z - place.z) <= PLACE_HEIGHT + extra then
            return true
        end
    end
    return false
end

local place_cover = false

local function watch_places(ped: string)
    local here = position(ped)
    if not here then
        return
    end
    if not in_place(here, 0) then
        place_cover = false
        local last = trail[#trail]
        if not last or flat_distance(last, here) > 3 then
            table.insert(trail, here)
            if #trail > 60 then
                table.remove(trail, 1)
            end
        end
        return
    end
    place_cover = true
    for i = #trail, 1, -1 do
        local back = trail[i]
        if not in_place(back, 5) then
            local what = vehicle_of(ped) or ped
            call(nil, "ENTITY::SET_ENTITY_COORDS_NO_OFFSET", "h,v3,b,b,b,f32->", what, back.x, back.y, back.z + 0.3, false, false, false, 0.0)
            say("That place is blocked, so you were moved back")
            return
        end
    end
end

-- ---------------------------------------------------------------------------
-- Hidden people: a look (character model) that should not appear
-- ---------------------------------------------------------------------------

local rules: { number } = {}

local function clear_rules()
    for _, token in ipairs(rules) do
        pcall(vise.spawn.remove, token)
    end
    rules = {}
end

local function spawn_ready(): boolean
    if type(vise.spawn) ~= "table" then
        return false
    end
    local ok, ready = pcall(vise.spawn.available)
    return ok and ready == true
end

local function apply_rules()
    if not spawn_ready() then
        return
    end
    clear_rules()
    if not on then
        return
    end
    for _, model in ipairs(hidden) do
        local ok, token = pcall(vise.spawn.add_rule, { kind = "ped", action = "block", match = model })
        if ok and type(token) == "number" then
            table.insert(rules, token)
        else
            vise.log("family_mode: could not hide " .. model)
        end
    end
end

local function nearest_person(ped: string): string?
    local here = position(ped)
    local best, best_d = nil, 12.0
    if here then
        for _, who in ipairs(people_near(ped)) do
            local p = position(who)
            local d = if p then flat_distance(here, p) else math.huge
            if d < best_d then
                best, best_d = who, d
            end
        end
    end
    return best
end

local function hide_nearest()
    local ped = player()
    local who = if ped then nearest_person(ped) else nil
    if not who then
        say("Stand close to a person first")
        return
    end
    local ok, model = call(nil, "ENTITY::GET_ENTITY_MODEL", "h->u64", who)
    if not ok or type(model) ~= "string" or not string.match(model, "^0x%x+$") then
        say("Couldn't tell who that is")
        return
    end
    if not spawn_ready() then
        say("Hiding people doesn't work in this version of VISE")
        return
    end
    if table.find(hidden, model) then
        say("Already on the hidden list")
        return
    end
    if #hidden >= MAX_HIDDEN then
        say("The hidden list is full")
        return
    end
    table.insert(hidden, model)
    save_settings()
    apply_rules()
    say("New people who look like that won't appear")
end

-- ---------------------------------------------------------------------------
-- Covering the screen
-- ---------------------------------------------------------------------------

local hand_cover = false
local story_cover = false

local function story_running(): boolean
    if yes("cover_story", "ANIMSCENE::_IS_CUTSCENE_PLAYING", "->b") then
        return true
    end
    if type(vise.story) == "table" then
        local ok, active = pcall(vise.story.is_mission_active)
        return ok and active == true
    end
    return false
end

local function cover_text(): (string?, string?)
    if hand_cover then
        return "Paused view", COVER_KEY .. " shows the game again"
    end
    if on and want.cover_story and story_cover then
        return "Story scene hidden", "The sound can't be hidden. " .. MENU_KEY .. " opens the settings"
    end
    if on and place_cover then
        return "This place is blocked", MENU_KEY .. " opens the settings"
    end
    return nil, nil
end

-- ---------------------------------------------------------------------------
-- Everything on and off
-- ---------------------------------------------------------------------------

local function undo_all()
    local ped = player()
    give_police_back(ped)
    forget_people(true)
    place_cover, story_cover = false, false
end

local function set_on(value: boolean)
    on = value
    if not on then
        undo_all()
    end
    apply_rules()
    save_settings()
    say("Family mode is " .. (if on then "ON" else "OFF"))
end

-- ---------------------------------------------------------------------------
-- Settings window and PIN
-- ---------------------------------------------------------------------------

local screen = "closed" -- closed, pin, menu, newpin
local typed = ""
local tries = 0
local locked_left = 0.0
local selected = 1

local LABELS: { [string]: string } = {
    no_weapons = "No weapons or fighting",
    no_police = "No police",
    no_harm = "Nobody gets hurt",
    no_blood = "No blood",
    no_talking = "No talking",
    no_radio = "No car radio",
    cover_story = "Hide story scenes",
}

local function state_text(name: string): string
    if not want[name] then
        return "OFF"
    end
    return if broken[name] then "ON (not working here)" else "ON"
end

type Row = { text: () -> string, run: () -> () }
local rows: { Row } = {
    { text = function() return "Family mode: " .. (if on then "ON" else "OFF") end, run = function() set_on(not on) end },
}
for _, name in ipairs(FEATURES) do
    table.insert(rows, {
        text = function() return LABELS[name] .. ": " .. state_text(name) end,
        run = function()
            want[name] = not want[name]
            broken[name] = nil
            if name == "no_police" and not want[name] then
                give_police_back(player())
            end
            save_settings()
        end,
    })
end
table.insert(rows, {
    text = function() return string.format("Block this place (%d blocked)", #places) end,
    run = function()
        local ped = player()
        local here = if ped then position(ped) else nil
        if not here then
            say("Load into the world first")
        elseif in_place(here, 0) then
            say("This place is already blocked")
        elseif #places >= MAX_PLACES then
            say("The list of places is full")
        else
            table.insert(places, { x = here.x, y = here.y, z = here.z })
            save_settings()
            vise.log(string.format("family_mode: blocked place { x = %.1f, y = %.1f, z = %.1f }", here.x, here.y, here.z))
            say("Blocked. You'll be moved out of it")
        end
    end,
})
table.insert(rows, {
    text = function() return "Unblock the last place" end,
    run = function()
        if #places == 0 then
            say("No places are blocked")
        else
            table.remove(places)
            place_cover = false
            save_settings()
            say(string.format("Unblocked. %d left", #places))
        end
    end,
})
table.insert(rows, {
    text = function() return string.format("Hide people like the nearest one (%d hidden)", #hidden) end,
    run = hide_nearest,
})
table.insert(rows, {
    text = function() return "Show all people again" end,
    run = function()
        hidden = {}
        save_settings()
        apply_rules()
        say("Nobody is hidden now")
    end,
})
table.insert(rows, {
    text = function() return if pin_mark then "Change the PIN" else "Set a PIN" end,
    run = function()
        screen, typed = "newpin", ""
    end,
})
table.insert(rows, {
    text = function() return "Remove the PIN" end,
    run = function()
        pin_mark = nil
        save_settings()
        say("No PIN now. Anyone can open the settings")
    end,
})

local function pressed(key: string): boolean
    local ok, down = pcall(vise.input.just_pressed, key)
    return ok and down == true
end

local function read_digit(): string?
    for d = 0, 9 do
        if pressed(tostring(d)) or pressed("NUMPAD" .. d) then
            return tostring(d)
        end
    end
    return nil
end

local function run_window(dt: number)
    locked_left = math.max(0, locked_left - dt)
    if pressed(MENU_KEY) then
        if screen == "closed" then
            screen = if pin_mark then "pin" else "menu"
        else
            screen = "closed"
        end
        typed, selected = "", 1
        return
    end
    if screen == "pin" or screen == "newpin" then
        if screen == "pin" and locked_left > 0 then
            return
        end
        local digit = read_digit()
        if not digit then
            return
        end
        typed ..= digit
        if #typed < 4 then
            return
        end
        local entered = typed
        typed = ""
        if screen == "newpin" then
            pin_mark = mark_of(entered)
            save_settings()
            screen = "menu"
            say("PIN saved. Don't forget it")
        elseif mark_of(entered) == pin_mark then
            tries = 0
            screen = "menu"
        else
            tries += 1
            if tries >= 5 then
                tries, locked_left = 0, 30.0
                say("Too many tries. Wait 30 seconds")
            else
                say("Wrong PIN")
            end
        end
    elseif screen == "menu" then
        if pressed("UP") then
            selected = if selected <= 1 then #rows else selected - 1
        elseif pressed("DOWN") then
            selected = if selected >= #rows then 1 else selected + 1
        elseif pressed("ENTER") then
            rows[selected].run()
        end
    end
end

local sticks_held = 0.0
local sticks_used = false

local function run_cover(dt: number)
    if pressed(COVER_KEY) then
        hand_cover = not hand_cover
    end
    local okl, left = pcall(vise.input.pad_is_down, "L3")
    local okr, right = pcall(vise.input.pad_is_down, "R3")
    if okl and okr and left == true and right == true then
        sticks_held += dt
        if sticks_held >= PAD_HOLD_S and not sticks_used then
            sticks_used = true
            hand_cover = not hand_cover
        end
    else
        sticks_held, sticks_used = 0.0, false
    end
end

-- ---------------------------------------------------------------------------
-- Every frame
-- ---------------------------------------------------------------------------

load_settings()
local rules_waiting = true
local scan_wait = 0.0

vise.on_tick(function(dt: number)
    note_left = math.max(0, note_left - dt)
    run_window(dt)
    run_cover(dt)
    if rules_waiting then
        rules_waiting = false
        apply_rules()
    end
    if not on then
        return
    end
    if want.no_weapons then
        block_inputs("no_weapons", WEAPON_HASHES)
    end
    if want.no_radio then
        block_inputs("no_radio", RADIO_HASHES)
    end
    -- Checked every frame, so as little of a scene as possible is seen.
    story_cover = want.cover_story and story_running()
    scan_wait -= dt
    if scan_wait > 0 then
        return
    end
    scan_wait = SCAN_EVERY_S
    local ped = player()
    if not ped then
        return
    end
    if want.no_weapons then
        put_weapon_away(ped)
    end
    if want.no_police then
        hold_police_off(ped)
    end
    if want.no_radio then
        radio_off(ped)
    end
    look_after(ped, ped)
    for _, who in ipairs(people_near(ped)) do
        look_after(who, ped)
    end
    forget_people(false)
    watch_places(ped)
end)

vise.ui.on_hud(function()
    local ok, vw, vh = pcall(vise.ui.viewport_size)
    if not ok or type(vw) ~= "number" or type(vh) ~= "number" or vw <= 0 or vh <= 0 then
        return
    end
    local title, hint = cover_text()
    if title and hint then
        vise.ui.draw_rect(0, 0, vw, vh, 0.07, 0.1, 0.16, 1, 0)
        local tw = vise.ui.measure_text(title)
        local hw, line = vise.ui.measure_text(hint)
        vise.ui.draw_text((vw - tw) / 2, vh / 2 - line * 1.2, title, 1, 1, 1, 1)
        vise.ui.draw_text((vw - hw) / 2, vh / 2 + line * 0.4, hint, 0.7, 0.78, 0.9, 1)
    end
    local _, line = vise.ui.measure_text("A")
    local step = line * 1.6
    local x, y, w = vh * 0.04, vh * 0.12, vh * 0.66
    if screen == "menu" then
        vise.ui.draw_rect(x, y, w, step * (#rows + 2.8), 0.05, 0.08, 0.12, 0.92, 10)
        vise.ui.draw_text(x + step * 0.6, y + step * 0.5, "FAMILY MODE", 0.55, 0.85, 1, 1)
        for i, row in ipairs(rows) do
            if i == selected then
                vise.ui.draw_rect(x + step * 0.3, y + step * (i + 0.45), w - step * 0.6, step, 0.2, 0.5, 0.75, 0.6, 6)
            end
            vise.ui.draw_text(x + step * 0.6, y + step * (i + 0.6), row.text(), 1, 1, 1, 1)
        end
        vise.ui.draw_text(x + step * 0.6, y + step * (#rows + 1.7), "Up and Down choose, Enter changes, " .. MENU_KEY .. " closes", 0.7, 0.78, 0.9, 1)
        y += step * (#rows + 3.2)
    elseif screen == "pin" or screen == "newpin" then
        local ask = if screen == "newpin" then "Type a new 4-digit PIN" else "Type the PIN"
        if screen == "pin" and locked_left > 0 then
            ask = string.format("Wait %d seconds", math.ceil(locked_left))
        end
        vise.ui.draw_rect(x, y, w, step * 3, 0.05, 0.08, 0.12, 0.92, 10)
        vise.ui.draw_text(x + step * 0.6, y + step * 0.5, ask, 1, 1, 1, 1)
        vise.ui.draw_text(x + step * 0.6, y + step * 1.7, string.rep("* ", #typed) .. string.rep("_ ", 4 - #typed), 0.55, 0.85, 1, 1)
        y += step * 3.4
    end
    if note_left > 0 then
        vise.ui.draw_rect(x, y, w, step * 1.6, 0.05, 0.08, 0.12, 0.92, 10)
        vise.ui.draw_text(x + step * 0.6, y + step * 0.4, note, 0.6, 1, 0.7, 1)
    end
end)

if type(vise.on_unload) == "function" then
    vise.on_unload(function(reason: string)
        clear_rules()
        if reason ~= "shutdown" then
            undo_all()
        end
    end)
end

vise.log("family_mode: ready, " .. MENU_KEY .. " opens the settings, " .. COVER_KEY .. " covers the screen")
