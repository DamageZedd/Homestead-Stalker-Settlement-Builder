-- Standalone tests for guard patrols (stalker_camp_builder_patrol.script): the pure rules (loop
-- points, route filtering, mode and step switching) and the runtime tick against mocked engine calls.
-- Run: lua tools/tests/test_guard_patrol.lua   (Lua 5.1, from the repo root)
stalker_camp_builder = { cfg = {} }
dofile("00_Core/gamedata/scripts/stalker_camp_builder_patrol.script")
local sb = stalker_camp_builder
local P = sb.guard_patrol_params
local fails = 0
local function eq(a, b, msg)
    if a ~= b then fails = fails + 1; print("FAIL " .. msg .. ": got " .. tostring(a) .. ", want " .. tostring(b)) end
end
local function ok(c, msg) eq(not not c, true, msg) end

-- radius: inside the boundary for every MCM value (20-100)
for b = 20, 100, 5 do
    local r = sb.patrol_radius(b)
    ok(r >= 6 and r <= b - 5, "radius inside boundary " .. b)
end
eq(sb.patrol_radius(50), 30, "radius at the default boundary")
eq(sb.patrol_radius(nil), 30, "radius with no boundary uses 50")

-- ring offsets: n points, all within the radius, the loop closes around the flag
do
    for _, b in ipairs({ 20, 50, 100 }) do
        local offs = sb.patrol_ring_offsets(1234, b)
        eq(#offs, P.points, "point count " .. b)
        local r = sb.patrol_radius(b)
        local sx, sz = 0, 0
        for i, o in ipairs(offs) do
            local d = math.sqrt(o.dx * o.dx + o.dz * o.dz)
            ok(d <= r + 1e-6 and d >= r * P.inner_scale - 1e-6, "offset " .. i .. " on the ring " .. b)
            ok(d <= b - P.edge_margin, "offset " .. i .. " inside the boundary " .. b)
            sx, sz = sx + o.dx, sz + o.dz
        end
        ok(math.abs(sx) < r and math.abs(sz) < r, "loop surrounds the flag " .. b)
    end
    -- guards start apart and odd/even walk opposite ways
    local a, c = sb.patrol_ring_offsets(10, 50), sb.patrol_ring_offsets(11, 50)
    ok(math.abs(a[1].dx - c[1].dx) > 1 or math.abs(a[1].dz - c[1].dz) > 1, "two guards start at different points")
    local function turn(o) return o[1].dx * o[2].dz - o[1].dz * o[2].dx end
    ok(turn(a) * turn(c) < 0, "odd and even ids walk opposite ways")
    -- same id, same loop (a route rebuilt after a load is the same)
    local a2 = sb.patrol_ring_offsets(10, 50)
    eq(a2[3].dx, a[3].dx, "deterministic offsets")
end

-- point acceptance and route building
local hub = { x = 100, y = 5, z = -40 }
ok(sb.patrol_accept_point(hub, { x = 130, y = 6, z = -40 }, 50), "point 30 m out accepted")
ok(not sb.patrol_accept_point(hub, { x = 149, y = 5, z = -40 }, 50), "point past boundary - margin refused")
ok(not sb.patrol_accept_point(hub, { x = 110, y = 25, z = -40 }, 50), "point on another floor refused")
ok(not sb.patrol_accept_point(hub, nil, 50), "nil point refused")
do
    local cands = {
        { x = 120, y = 5, z = -40, lvid = 1 },
        { x = 120, y = 5, z = -40, lvid = 1 },   -- same vertex twice (both offsets snapped to it)
        { x = 200, y = 5, z = -40, lvid = 2 },   -- outside
        { x = 100, y = 5, z = -20, lvid = 3 },
        { x = 90, y = 5, z = -50, lvid = 4 },
    }
    local route = sb.patrol_build_route(cands, hub, 50)
    eq(route and #route, 3, "duplicates and outside points dropped")
    eq(route[1].lvid, 1, "loop order kept 1"); eq(route[2].lvid, 3, "loop order kept 2"); eq(route[3].lvid, 4, "loop order kept 3")
    eq(sb.patrol_build_route({ cands[1], cands[3] }, hub, 50), nil, "one point is not a route")
    eq(sb.patrol_build_route({}, hub, 50), nil, "empty route")
    eq(sb.patrol_nearest_index(route, 91, -49), 3, "nearest point")
end

-- the hand-off to the post code happens well inside the 6 m at which it snaps a settler to the stand spot
ok(P.return_dist + 2 < 6, "return distance leaves room for the stand-spot offset")

-- mode switching
eq(sb.patrol_mode(false, "guard", false, false, false), "none", "off: post as before")
eq(sb.patrol_mode(true, "guard", false, false, false), "patrol", "on: patrol")
eq(sb.patrol_mode(true, "cook", false, false, true), "none", "not a guard")
eq(sb.patrol_mode(true, "guard", true, false, false), "none", "hand-set post holds")
eq(sb.patrol_mode(true, "guard", true, false, true), "return", "post set while patrolling: walk back")
eq(sb.patrol_mode(true, "guard", false, true, true), "return", "raid: walk back to the post")
eq(sb.patrol_mode(true, "guard", false, true, false), "none", "raid, not patrolling: post as before")
eq(sb.patrol_mode(false, "guard", false, false, true), "return", "switched off while patrolling: walk back")

-- step switching
do
    local function rand(a, b) return a end
    local s = { idx = 1, len = 3, leg_tg = 0 }
    eq(sb.patrol_step(s, { now = 1000, dist = 20, rand = rand }), "walk", "far: walk")
    eq(sb.patrol_step(s, { now = 2000, dist = 1, rand = rand }), "arrive", "close: arrive")
    eq(s.pause_until, 2000 + P.pause_min_ms, "pause set")
    eq(sb.patrol_step(s, { now = 3000, dist = 1, rand = rand }), "pause", "pausing")
    eq(s.idx, 1, "still on point 1 while pausing")
    eq(sb.patrol_step(s, { now = 2000 + P.pause_min_ms, dist = 1, rand = rand }), "walk", "pause over: walk")
    eq(s.idx, 2, "next point")
    s.idx = 3; s.pause_until = 0
    sb.patrol_step(s, { now = 50000, dist = 1, rand = rand })
    eq(s.idx, 1, "loop wraps to the first point")
    -- a stuck leg is given up
    local t = { idx = 2, len = 3, leg_tg = 0 }
    eq(sb.patrol_step(t, { now = P.leg_timeout_ms + 1, dist = 30 }), "walk", "stuck leg still walks")
    eq(t.idx, 3, "stuck leg skips to the next point")
    -- resync after a fight
    local r = { idx = 1, last_tg = 1000, pause_until = 99999 }
    sb.patrol_resync(r, 2000, 3)
    eq(r.idx, 1, "short gap: no resync")
    sb.patrol_resync(r, 2000 + P.resync_gap_ms + 1, 3)
    eq(r.idx, 3, "gap: nearest point"); eq(r.pause_until, nil, "gap clears the pause")
end

-- runtime tick against mocked engine calls --------------------------------------------------------
local function vec(x, y, z)
    local v = { x = x or 0, y = y or 0, z = z or 0 }
    function v:set(a, b, c)
        if type(a) == "table" then self.x, self.y, self.z = a.x, a.y, a.z else self.x, self.y, self.z = a, b, c end
        return self
    end
    function v:distance_to(o)
        local dx, dy, dz = self.x - o.x, self.y - o.y, self.z - o.z
        return math.sqrt(dx * dx + dy * dy + dz * dz)
    end
    return v
end
vector = function() return vec() end
-- level graph: vertex id from the rounded x/z; anything past 60 m from the origin is off the mesh
local verts = {}
level = {
    vertex_id = function(p)
        if math.sqrt(p.x * p.x + p.z * p.z) > 60 then return 4294967295 end
        local rx, rz = math.floor(p.x + 0.5), math.floor(p.z + 0.5)
        local id = 1000000 + (rx + 500) * 1000 + (rz + 500)
        verts[id] = vec(rx, p.y, rz)
        return id
    end,
    vertex_position = function(id) return verts[id] or vec(0, 0, 0) end,
}
db = { storage = {} }

local moves, beh_calls = {}, {}
sb.camp_npc_move_to = function(npc, lvid) moves[#moves + 1] = lvid end
sb.camp_npc_arrive = function() end
sb.setup_settler_beh_logic = function(npc, lvid, look, anim) beh_calls[#beh_calls + 1] = { lvid = lvid, anim = anim } end

local function make_npc(id, x, z)
    local n = { _id = id, pos = vec(x, 0, z), infos = {} }
    function n:id() return self._id end
    function n:position() return vec(self.pos.x, self.pos.y, self.pos.z) end
    function n:accessible() return true end
    function n:disable_info_portion(i) self.infos[i] = false end
    return n
end
local hub_obj = { id = 77, position = vec(0, 0, 0) }
local camp = {}
local post_lvid = level.vertex_id(vec(8, 0, 0))
local function post_fn() return post_lvid end

do
    sb.cfg = { guard_patrols = false, boundary_dist = 50 }
    local npc = make_npc(500, 8, 0)
    local guard = { job = "guard" }
    -- off: nothing touched
    eq(sb.guard_patrol_tick(npc, 500, camp, guard, hub_obj, 1000, post_fn), false, "off: post code runs")
    eq(#moves, 0, "off: no move"); eq(#beh_calls, 0, "off: no beh call")
    eq(sb.guard_patrol_state[500], nil, "off: no state kept")
    -- non-guard: nothing touched even when on
    sb.cfg.guard_patrols = true
    eq(sb.guard_patrol_tick(npc, 500, camp, { job = "cook" }, hub_obj, 1000, post_fn), false, "cook: job code runs")
    eq(#moves, 0, "cook: no move")
    -- hand-set post: nothing touched
    eq(sb.guard_patrol_tick(npc, 500, camp, { job = "guard", assigned_pos = { lvid = 1 } }, hub_obj, 1000, post_fn), false, "hand-set post holds")
    eq(#moves, 0, "hand-set post: no move")

    -- on: walks to a loop point inside the boundary
    eq(sb.guard_patrol_tick(npc, 500, camp, guard, hub_obj, 2000, post_fn), true, "on: patrol handles the guard")
    local st = sb.guard_patrol_state[500]
    ok(st and st.route and #st.route >= 2, "route built from the level graph")
    for i, p in ipairs(st.route) do
        ok(math.sqrt(p.x * p.x + p.z * p.z) <= 50 - P.edge_margin, "route point " .. i .. " inside the boundary")
    end
    eq(#moves, 1, "on: one move"); eq(moves[1], st.route[st.idx].lvid, "move goes to the current point")
    eq(npc.infos.npcx_beh_wait, false, "beh wait lifted for the walk")

    -- reach the point: pause with a watch animation, then walk on to the next one
    local p1 = st.route[st.idx]
    npc.pos = vec(p1.x, 0, p1.z)
    eq(sb.guard_patrol_tick(npc, 500, camp, guard, hub_obj, 3000, post_fn), true, "arrive handled")
    eq(#beh_calls, 1, "pause holds at the point"); eq(beh_calls[1].lvid, p1.lvid, "pause at the point")
    local first_idx = st.idx
    local t = 3000
    t = t + 1000
    sb.guard_patrol_tick(npc, 500, camp, guard, hub_obj, t, post_fn)
    eq(st.idx, first_idx, "still pausing")
    -- keep the tick gap under the resync gap while waiting out the pause
    while st.pause_until do
        t = t + 1000
        sb.guard_patrol_tick(npc, 500, camp, guard, hub_obj, t, post_fn)
    end
    eq(st.idx, (first_idx % st.len) + 1, "next point after the pause")
    eq(moves[#moves], st.route[st.idx].lvid, "walks to the next point")

    -- a fight: no ticks reach the module; afterwards the loop resumes from the nearest point
    local far = st.route[((st.idx + 1) % st.len) + 1]
    npc.pos = vec(far.x, 0, far.z)
    t = t + P.resync_gap_ms + 1000
    sb.guard_patrol_tick(npc, 500, camp, guard, hub_obj, t, post_fn)
    eq(st.route[st.idx].lvid, far.lvid, "after a fight: nearest point")

    -- a raid: walk back to the post, then hand over to the post code; resume after the raid
    camp.active_raid = { squad_id = 1 }
    local n_moves = #moves
    eq(sb.guard_patrol_tick(npc, 500, camp, guard, hub_obj, t + 1000, post_fn), true, "raid: walking back")
    eq(moves[#moves], post_lvid, "raid: walks to the post"); eq(#moves, n_moves + 1, "raid: one move")
    npc.pos = vec(8, 0, 1)
    eq(sb.guard_patrol_tick(npc, 500, camp, guard, hub_obj, t + 2000, post_fn), false, "raid: at the post, post code defends")
    eq(sb.guard_patrol_tick(npc, 500, camp, guard, hub_obj, t + 3000, post_fn), false, "raid: stays with the post code")
    eq(sb.guard_patrol_state[500], nil, "raid: patrol state dropped at the post")
    camp.active_raid = nil
    eq(sb.guard_patrol_tick(npc, 500, camp, guard, hub_obj, t + 4000, post_fn), true, "raid over: patrol resumes")

    -- switched off mid-patrol: walk back first (no snap to the post), then the old code
    npc.pos = vec(-25, 0, 10)
    sb.cfg.guard_patrols = false
    eq(sb.guard_patrol_tick(npc, 500, camp, guard, hub_obj, t + 5000, post_fn), true, "off mid-patrol: walking back")
    eq(moves[#moves], post_lvid, "off mid-patrol: walks to the post")
    npc.pos = vec(8, 0, 0)
    eq(sb.guard_patrol_tick(npc, 500, camp, guard, hub_obj, t + 6000, post_fn), false, "off: back at the post")
    eq(sb.guard_patrol_state[500], nil, "off: state cleared")
    eq(sb.guard_patrol_tick(npc, 500, camp, guard, hub_obj, t + 7000, post_fn), false, "off: stays off")

    -- job changed while patrolling: state dropped, the new job's code runs
    sb.cfg.guard_patrols = true
    sb.guard_patrol_tick(npc, 500, camp, guard, hub_obj, t + 8000, post_fn)
    ok(sb.guard_patrol_state[500], "patrolling again")
    eq(sb.guard_patrol_tick(npc, 500, camp, { job = "cook" }, hub_obj, t + 9000, post_fn), false, "job change: job code")
    eq(sb.guard_patrol_state[500], nil, "job change: state dropped")

    -- a flag with no room for a loop (no level graph around it): the guard holds the post
    local old_vid = level.vertex_id
    level.vertex_id = function() return 4294967295 end
    local npc2 = make_npc(600, 8, 0)
    eq(sb.guard_patrol_tick(npc2, 600, camp, guard, hub_obj, 1000, post_fn), false, "no loop: post code")
    eq(sb.guard_patrol_tick(npc2, 600, camp, guard, hub_obj, 2000, post_fn), false, "no loop: still post code")
    level.vertex_id = old_vid
end

-- the real camp_npc_move_to: a fight or a danger reaction stops the walk, a danger the engine only
-- remembers does not (loaded last: it replaces the mock above)
do
    game_object = { level_path = 1 }
    move = { walk = 0, standing = 1 }
    anim = { free = 1 }
    xr_danger = { has_danger = function(npc) return db.storage[npc:id()].danger_flag == true end }
    sb.camp_npc_released = {}
    dofile("00_Core/gamedata/scripts/stalker_camp_builder_npc.script")
    local function walks(enemy, remembered, reacting)
        local npc = make_npc(800, 8, 0)
        db.storage[800] = { danger_flag = reacting }
        function npc:best_enemy() return enemy end
        function npc:best_danger() return remembered end
        function npc:level_vertex_id() return level.vertex_id(self.pos) end
        function npc:set_dest_level_vertex_id(id) self.dest = id end
        function npc:set_movement_type(m) self.movement = m end
        function npc:set_path_type() end
        function npc:set_body_state() end
        function npc:set_mental_state() end
        local to = level.vertex_id(vec(20, 0, 0))
        sb.camp_npc_move_to(npc, to)
        return npc.dest == to and npc.movement == move.walk
    end
    local shot, enemy = {}, {}
    eq(walks(nil, nil, false), true, "move_to: walks")
    eq(walks(nil, shot, false), true, "move_to: walks with an old shot in memory")
    eq(walks(nil, shot, true), false, "move_to: a danger reaction stops it")
    eq(walks(enemy, nil, false), false, "move_to: an enemy stops it")
end

-- wiring: defaults, MCM, strings, the hook in npc_on_update, the module load ---------------------
local function read(p) local f = assert(io.open(p, "rb")); local s = f:read("*a"); f:close(); return s end
do
    local main = read("00_Core/gamedata/scripts/stalker_camp_builder.script")
    ok(main:find("guard_patrols = true,", 1, true), "default is on")
    ok(main:find('guard_patrols = "stalker_camp_builder/jobs/guard_patrols"', 1, true), "MCM path")
    ok(main:find("local _ = stalker_camp_builder_patrol", 1, true), "module loaded in on_game_start")
    local fn_start = main:find("function npc_on_update(npc)", 1, true)
    local enemy = main:find("if npc:best_enemy() ~= nil then return end", fn_start, true)
    local hook = main:find("sb.guard_patrol_tick(npc, npc_id, my_camp, my_survivor, hub_obj, now_tg, guard_post_lvid)", fn_start, true)
    local temp = main:find("if my_survivor.temp_target_lvid", fn_start, true)
    local dispatch = main:find("local job_cfg = JOB_DISPATCH[my_survivor.job]", fn_start, true)
    ok(enemy and hook and temp and dispatch, "hook pieces found")
    ok(enemy and hook and temp and dispatch and enemy < hook and temp < hook and hook < dispatch,
        "hook after the combat return and temp target, before the job dispatch")
    local mcm = read("00_Core/gamedata/scripts/stalker_camp_builder_mcm.script")
    ok(mcm:find('{ id = "guard_patrols", type = "check", val = 1, def = true }', 1, true), "MCM check, default on")
    for _, lang in ipairs({ "eng", "rus" }) do
        local x = read("00_Core/gamedata/configs/text/" .. lang .. "/ui_st_stalker_camp_builder.xml")
        ok(x:find('id="ui_mcm_stalker_camp_builder_guard_patrols"', 1, true), lang .. " label")
        ok(x:find('id="ui_mcm_stalker_camp_builder_guard_patrols_desc"', 1, true), lang .. " description")
    end
    -- rus stays cp1251: no UTF-8 Cyrillic (0xD0/0xD1 then 0x80-0xBF) in the new strings
    local rus = read("00_Core/gamedata/configs/text/rus/ui_st_stalker_camp_builder.xml")
    local s = rus:find('id="ui_mcm_stalker_camp_builder_guard_patrols"', 1, true)
    local chunk = rus:sub(s, s + 1200)
    ok(not chunk:find("[\208\209][\128-\191]"), "rus strings are cp1251, not UTF-8")
end

if fails == 0 then print("test_guard_patrol: all passed") else print("test_guard_patrol: " .. fails .. " failed"); os.exit(1) end
