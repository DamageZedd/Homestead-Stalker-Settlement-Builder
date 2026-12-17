-- test_hologram_ghost.lua
-- The placement hologram is a level script attachment. Newer modded exes give such an attachment a
-- live physics body and make it collidable; make_ghost must freeze it, drop its contacts and keep it
-- out of ray picks, and must leave an engine without those methods alone.
-- Run: lua tools/tests/test_hologram_ghost.lua

local script_dir = (arg and arg[0] or ""):match("^(.*)[/\\]") or "."
local path = script_dir .. "/../../HomesteadHF/gamedata/scripts/homestead_hologram.script"

local failures = 0
local function ok(cond, msg)
    if cond then
        print("ok   " .. msg)
    else
        failures = failures + 1
        print("FAIL " .. msg)
    end
end

printf = function() end
dofile(path)

-- 1. a new engine: every call is made with the right value, the contact callback refuses contacts
do
    local calls = {}
    local att = {}
    for _, name in ipairs({ "ph_freeze", "set_collidable", "set_obstacle", "set_cam_collide" }) do
        att[name] = function(self, v) calls[name] = { self = self, v = v } end
    end
    att.set_ph_contact_callback = function(self, f) calls.cb = f end

    make_ghost(att)
    ok(calls.ph_freeze and calls.ph_freeze.v == true and calls.ph_freeze.self == att, "physics body frozen")
    ok(calls.set_collidable and calls.set_collidable.v == false, "not collidable (no ray picks)")
    ok(calls.set_obstacle and calls.set_obstacle.v == false, "not an obstacle")
    ok(calls.set_cam_collide and calls.set_cam_collide.v == false, "no camera collision")
    ok(type(calls.cb) == "function" and calls.cb() == false, "contact callback drops every contact")
end

-- 2. an older engine: no such methods, nothing errors
do
    local att = {}
    local good = pcall(make_ghost, att)
    ok(good, "no methods: nothing errors")
end

-- 3. a userdata-like object whose index raises for unknown names, and a method that errors
do
    local att = setmetatable({}, { __index = function(_, k)
        if k == "ph_freeze" then return function() error("engine error") end end
        error("no member " .. tostring(k))
    end })
    local good = pcall(make_ghost, att)
    ok(good, "erroring lookups and calls are contained")
end

if failures > 0 then
    print(failures .. " failure(s)")
    os.exit(1)
end
print("all hologram ghost tests passed")
