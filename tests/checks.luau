local fresh = table.clone(G)
local function start(saved: any?)
    for k, v in pairs(fresh) do
        G[k] = if type(v) == "table" then {} else v
    end
    G.vehicle, G.tick, G.hud, G.unload = nil, nil, nil, nil
    G.saved = saved or {}
    load_mod()
end
local function run(dt: number?)
    G.tick_running = true
    G.tick(dt or 1)
    G.tick_running = false
    G.keys = {}
end
local function press(k: string) G.keys[k] = true run(0.01) end
local function calls(name: string, value: any?, at: number?): number
    local n = 0
    for _, c in ipairs(G.calls) do
        if c.name == name and (at == nil or c.args[at] == value) then n += 1 end
    end
    return n
end
local function hud(): string
    G.drawn = {}
    G.hud()
    local out = {}
    for _, d in ipairs(G.drawn) do if type(d) == "string" then table.insert(out, d) end end
    return table.concat(out, "\n")
end
local function covered(): boolean
    hud()
    local first = G.drawn[1]
    return type(first) == "table" and first[3] == 1920 and first[4] == 1080 and first[8] == 1
end
local function choose(text: string)
    for _ = 1, 40 do
        hud()
        for i, d in ipairs(G.drawn) do
            if type(d) == "table" and d[5] == 0.2 and string.find(G.drawn[i + 1], text, 1, true) then
                press("ENTER")
                return
            end
        end
        press("DOWN")
    end
    error("no such row: " .. text)
end
local function code(digits: string) for d in string.gmatch(digits, "%d") do press(d) end end
local A, B = handle(2), handle(3)

local passed = 0
local function test(name: string, f: () -> ())
    local ok, err = xpcall(f, debug.traceback)
    if not ok then error("FAILED: " .. name .. "\n" .. tostring(err), 0) end
    passed += 1
    print("ok  " .. name)
end

test("does nothing when the game can't be reached", function()
    for k, v in pairs(fresh) do G[k] = if type(v) == "table" then {} else v end
    G.tick, G.natives = nil, false
    load_mod()
    assert(G.tick == nil)
    G.natives = true
end)
test("weapons are put away and attack buttons blocked", function()
    start() G.weapon = 1234 run()
    assert(G.weapon == 0x5595784F)
    assert(calls("PAD::DISABLE_CONTROL_ACTION", 0x07CE1E61, 2) == 1, "attack")
    assert(calls("PAD::DISABLE_CONTROL_ACTION", 0xF84FA74F, 2) == 1, "aim")
end)
test("police go away and come back at the old level", function()
    start() run()
    assert(calls("PLAYER::SET_MAX_WANTED_LEVEL", 0, 1) == 1)
    press("F8") choose("Family mode:")
    assert(calls("PLAYER::SET_MAX_WANTED_LEVEL", 5, 1) == 1)
    assert(calls("PLAYER::SET_POLICE_IGNORE_PLAYER", false, 2) == 1)
    G.calls = {} run() run()
    assert(#G.calls == 0, "still touching the game while off")
end)
test("people are kept safe, clean and quiet, then restored", function()
    start() G.near = { A, B } G.bloody[A] = true G.fighting[B] = true run()
    assert(calls("ENTITY::SET_ENTITY_INVINCIBLE", true, 2) == 3)
    assert(calls("AUDIO::_SET_SPEECH_DISABLED_FOR_PED", true, 2) == 3)
    assert(not G.bloody[A] and calls("GRAPHICS::REMOVE_DECALS_IN_RANGE") == 1)
    assert(calls("TASK::CLEAR_PED_TASKS", B, 1) == 1 and calls("TASK::CLEAR_PED_TASKS") == 1)
    run()
    assert(calls("ENTITY::SET_ENTITY_INVINCIBLE", true, 2) == 3, "set again for nothing")
    G.gone[A] = true G.unload_ok = true
    G.tick_running = true G.unload("reload") G.tick_running = false
    assert(calls("ENTITY::SET_ENTITY_INVINCIBLE", false, 2) == 2, "only people still there")
    assert(calls("AUDIO::DISABLE_PED_PAIN_AUDIO", false, 2) == 2)
end)
test("people from the story can still be hurt", function()
    start() G.near = { A } G.story_people[A] = true run()
    assert(calls("ENTITY::SET_ENTITY_INVINCIBLE", A, 1) == 0)
end)
test("nothing is called at shutdown", function()
    start() run() G.calls = {} G.unload("shutdown")
    assert(#G.calls == 0)
end)
test("the car radio is turned off", function()
    start() G.vehicle, G.radio = handle(9), true run()
    assert(G.radio == false)
end)
test("missions and cutscenes cover the screen", function()
    start() run() assert(not covered())
    G.mission = true run(0.01) assert(covered())
    G.mission = false G.cutscene = true run(0.01) assert(covered())
    G.cutscene = false run(0.01) assert(not covered())
    press("F8") choose("Hide story scenes") press("F8")
    G.mission = true run(0.01) assert(not covered())
end)
test("the cover key and both sticks work, even when family mode is off", function()
    start({ settings = { on = false } }) run() assert(not covered())
    press("F7") assert(covered()) press("F7") assert(not covered())
    G.pad = { L3 = true, R3 = true } run(0.3) assert(not covered())
    run(0.3) assert(covered()) run(1) assert(covered(), "one hold is one press")
end)
test("a blocked place moves you back outside", function()
    start() G.pos[ME] = { x = 100, y = 0, z = 0 } run()
    G.pos[ME] = { x = 0, y = 0, z = 0 } run()
    press("F8") choose("Block this place") press("F8") run()
    assert(G.pos[ME].x == 100, "not moved back")
    run() assert(not covered())
    assert(#G.saved.settings.places == 1)
end)
test("in a car, the car is moved", function()
    start({ settings = { places = { { x = 0, y = 0, z = 0 } } } })
    G.pos[ME] = { x = 90, y = 0, z = 0 } run()
    G.vehicle = handle(9) G.pos[ME] = { x = 0, y = 0, z = 0 } run()
    assert(G.pos[G.vehicle] and G.pos[G.vehicle].x == 90)
end)
test("with nowhere to go back to, a blocked place is covered", function()
    start({ settings = { places = { { x = 0, y = 0, z = 0 } } } }) run()
    assert(covered())
end)
test("a look can be hidden and shown again", function()
    start() G.near = { A } G.pos[A] = { x = 2, y = 0, z = 0 } run()
    press("F8") choose("Hide people like")
    local n, rule = 0, nil
    for _, r in pairs(G.rules) do n += 1 rule = r end
    assert(n == 1 and rule.match == "0x0000000000000002" and rule.action == "block")
    choose("Hide people like") assert(#G.saved.settings.hidden == 1, "added twice")
    choose("Show all people") assert(next(G.rules) == nil)
end)
test("the PIN keeps the settings shut", function()
    start() run() press("F8") choose("Set a PIN") code("4821") press("F8")
    assert(not string.find(tostring(G.saved.settings.pin), "4821"), "PIN saved in plain sight")
    start({ settings = G.saved.settings })
    press("F8") assert(not string.find(hud(), "FAMILY MODE", 1, true))
    code("1111") assert(string.find(hud(), "Wrong PIN", 1, true))
    code("4821") assert(string.find(hud(), "FAMILY MODE", 1, true))
end)
test("five wrong PINs mean a wait", function()
    start({ settings = { pin = "00000000" } }) press("F8")
    for _ = 1, 5 do code("1234") end
    assert(string.find(hud(), "Wait 30 seconds", 1, true))
    run(31) assert(string.find(hud(), "Type the PIN", 1, true))
end)
test("a damaged settings file is survived", function()
    start({ settings = { on = "x", want = 3, places = { 1, { x = "a" }, { x = 0 / 0, y = 0, z = 0 } }, hidden = { 5, "zz" }, pin = 7 } })
    run() assert(calls("PLAYER::SET_MAX_WANTED_LEVEL", 0, 1) == 1 and not covered())
end)
test("a missing game function is reported once and shown", function()
    start() G.fail["PAD::DISABLE_CONTROL_ACTION"] = true run() run()
    local n = 0
    for _, l in ipairs(G.logs) do if string.find(l, "DISABLE_CONTROL_ACTION", 1, true) then n += 1 end end
    assert(n == 1)
    press("F8") assert(string.find(hud(), "No weapons or fighting: ON (not working here)", 1, true))
end)
test("works without the story and spawn parts of VISE", function()
    local story, spawn = vise.story, vise.spawn
    vise.story, vise.spawn = nil, nil
    start() G.near = { A } run() press("F8") choose("Hide people like") choose("Show all people")
    G.tick_running = true G.unload("removed") G.tick_running = false
    vise.story, vise.spawn = story, spawn
end)
print(passed .. " tests passed")
