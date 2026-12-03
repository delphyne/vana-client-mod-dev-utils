-- cutscenes.lua against a pretend client: lua tools/tests/cutscenes_test.lua (from the mod's folder; make check
-- runs it when lua is installed). The stubs below are the parts of vana-client's mod API the browser uses, with a
-- scheduler for sleep and wait_until, and a server that answers !zone and !cs.

local now, tasks, said, logged = 0, {}, {}, {}
local world = { zone = 245, event = nil, permit = true, cs_works = true, pos = { x = 0, y = 0, z = 0 } }
local handlers, windows, win_handler, cmds = {}, {}, nil, {}

local function spawn(f, ...)
  local co = coroutine.create(f)
  local t = { co = co }
  local function step(...)
    local ok, kind, a, b = coroutine.resume(co, ...)
    if not ok then error(debug.traceback(co, kind), 0) end
    if coroutine.status(co) == "dead" then t.done = true return end
    if kind == "sleep" then t.wake, t.test = now + a, nil else t.test, t.wake = a, b and now + b or nil end
  end
  t.step = step
  tasks[#tasks + 1] = t
  step(...)
  return t
end

local function fire(name, ...)
  for _, h in ipairs(handlers[name] or {}) do spawn(h, ...) end
end

-- Runs the world for some seconds in 0.1 s frames.
local function advance(seconds)
  for _ = 1, math.floor(seconds * 10 + 0.5) do
    now = now + 0.1
    if world.event then world.event.text.open = world.event.text.open + 0.1 end
    if world.pending and now >= world.pending.at then
      local p = world.pending
      world.pending = nil
      p.f()
    end
    for _, t in ipairs({ table.unpack(tasks) }) do
      if not t.done then
        if t.test then
          if t.test() or (t.wake and now >= t.wake) then t.step() end
        elseif t.wake and now >= t.wake then
          t.step()
        end
      end
    end
  end
end

function sleep(s) coroutine.yield("sleep", s or 0) end
function wait_until(test, timeout) if not test() then coroutine.yield("wait", test, timeout) end end
function clock() return now end
chat = { add = function(t) said[#said + 1] = t end, set_line = function(text) world.chat_line = text end }
log = { info = function(t) logged[#logged + 1] = t end }
res = { zone = function(id) return ({ [245] = "Lower Jeuno", [257] = "Eastern Adoulin", [261] = "Ceizak Battlegrounds" })[id] end }
storage = { account = {} }
events = { on = function(name, h) handlers[name] = handlers[name] or {} table.insert(handlers[name], h) end }
game = { zone = function() return world.zone end, event = function() return world.event end,
  entity = function(id) return id == 1 and { id = 1, index = 1024, me = true } or nil end,
  player = function() return { pos = { x = world.pos.x, y = world.pos.y, z = world.pos.z } } end }
client = { set_option = function(k, v) world[k] = v end }
actions = { advance = function() world.advanced = (world.advanced or 0) + 1 world.event.text.open = 0 end }
ui = {
  window = function(id, spec)
    windows[id] = { open = false, els = {} }
    for _, e in ipairs(spec.elements) do if e.id then windows[id].els[e.id] = e end end
  end,
  update = function(id, el, fields)
    local e = assert(windows[id], "no window").els[el]
    assert(e, "no element " .. el)
    for k, v in pairs(fields) do e[k] = v end
    if fields.rows then -- a row's cells as the client shows them without columns: together, two spaces apart
      e.rows = {}
      e.hovers = {}
      for i, r in ipairs(fields.rows) do
        e.rows[i] = type(r) == "table" and table.concat(r.cells or r, "  ") or r
        e.hovers[i] = type(r) == "table" and r.hover or nil
      end
    end
  end,
  get = function(id, el) return windows[id].els[el] end,
  open = function(id) local w = assert(windows[id], "no window") w.open, w.keys = true, true end,
  show = function(id) local w = assert(windows[id], "no window") w.open = true end,
  close = function(id) if windows[id] then windows[id].open, windows[id].keys = false, false end end,
  is_open = function(id) return windows[id] and windows[id].open or false end,
  on = function(_, h) win_handler = h end,
  prompt = function(text, buttons, handler) world.prompt = { text = text, buttons = buttons, answer = handler } end,
  menu = function(items, handler) world.prompt = { text = "", buttons = items, answer = handler, menu = true } end,
}
-- The server starts the event it kept behind its own, half a second after that one ends.
function world.start_kept()
  local asked = world.kept
  world.kept = nil
  world.pending = { at = now + 0.5, f = function()
    world.event = { text = { waiting = true, open = 0, lines = { "asked" } } }
    fire("event_start", asked, world.zone, 1)
    world.played = asked
    world.pending = { at = now + 5, f = function() world.event = nil fire("event_end", asked, world.zone, false) end }
  end }
end
-- Packets: the event-end the browser sends for the server's own event (the server runs its finish handler and
-- starts what it kept), and the cancel it hands the client (the scene ends on screen).
world.finished = {}
packets = {
  inject_out = function(id, body)
    if not world.packets_ok then error("packets.inject_out needs the packets.write permission") end
    local actor, option, index, mode, zone, ev = string.unpack("<I4I4I2I2I2I2", body)
    assert(id == 0x05B and #body == 16 and mode == 0 and option == 0 and zone == world.zone, "an event end as the client sends it")
    assert(actor == 1 and index == 1024, "for the entity the event is on, with its index")
    if world.own == ev then
      world.finished[#world.finished + 1] = ev
      world.server_ended = ev
    end
  end,
  inject_in = function(id, body)
    local word = string.unpack("<I4", body)
    assert(id == 0x052 and word & 0xff == 2, "the server's cancel")
    local ev = word >> 8
    if world.own == ev and world.server_ended == ev then
      world.event, world.own, world.server_ended, world.pending = nil, nil, nil, nil
      fire("event_end", ev, world.zone, true)
      if world.kept then world.start_kept() end
    end
  end,
}
local sent = {}
commands = {
  register = function(name, h) cmds[name] = h end,
  usage = function() return { "//cs" } end,
  run = function(line)
    if not world.permit then error("game actions need the actions or automation permission") end
    -- The client's chat gate: one line a second, a second one inside it is refused.
    if world.last_line and now - world.last_line < 1.0 - 1e-9 then error("FAILED: two chat lines within a second: " .. line, 0) end
    world.last_line = now
    sent[#sent + 1] = line
    local zone = line:match("^/say !zone (%d+)$")
    local cs = line:match("^/say !cs (%d+)")
    local px, py, pz, pzone = line:match("^/say !pos (%S+) (%S+) (%S+) ?(%d*)$")
    if px then
      local function land() world.pos = { x = tonumber(px), y = tonumber(py), z = tonumber(pz) } end
      if pzone ~= "" then
        world.event = nil
        world.pending = { at = now + 2, f = function() land() world.zone = tonumber(pzone) fire("zone_change", world.zone) end }
      else
        land()
      end
    elseif zone then
      world.pending = { at = now + 2, f = function() world.zone = tonumber(zone) fire("zone_change", world.zone) end }
    elseif cs and world.zone_in then -- the zone's own event is still loading: it plays first, then the one asked for
      local own = world.zone_in
      world.zone_in, world.kept = nil, tonumber(cs)
      world.pending = { at = now + 3, f = function()
        world.event = { text = { waiting = true, open = 0, lines = { "own" } } }
        world.own = own
        fire("event_start", own, world.zone, 1)
        world.pending = { at = now + 4, f = function()
          world.event, world.own = nil, nil
          fire("event_end", own, world.zone, false)
          world.start_kept()
        end }
      end }
    elseif cs and world.cs_works then
      world.pending = { at = now + 1, f = function()
        world.event = { text = { waiting = true, open = 0, lines = { "hi" } } }
        fire("event_start", tonumber(cs), world.zone, 1)
        world.pending = { at = now + 5, f = function() world.event = nil fire("event_end", tonumber(cs), world.zone, false) end }
      end }
    elseif line == "/say !release" then
      world.event, world.pending = nil, nil
    end
  end,
}

-- The catalogue: the real one when it has been made, else a small one of the same shape.
local real = loadfile("data/catalogue.lua")
local small = {
  lsb = "test",
  storylines = { { id = "soa", name = "Seekers of Adoulin", kind = "mission", entries = {
    { name = "1-3 Onward to Adoulin", file = "x", scenes = {
      { zone = 245, event = 10120, label = "Waypoint, onTrigger", variants = { { params = {} }, { params = { 1, 17299 }, label = "x" } } },
      { zone = 261, event = 3, label = "on zone-in", variants = { { params = {} } } } } },
    { name = "1-7 Meeting of the Minds", file = "y", scenes = {
      { zone = 257, event = 1500, label = "Ploh Trishbahk, onTrigger", pos = { 100.58, -40.15, -63.83, 128 }, variants = { { params = {}, text_table = 0, args = "a, b" } } } } },
  } }, { id = "lion", name = "Lion", kind = "mission", entries = {
    { name = "1-7", file = "a", scenes = {
      { zone = 261, event = 3, label = "telepoint", ask = true, base = { 0, 0, 0, 0, 0, 0, 0, 0 },
        asks = { { index = 7, name = "isLionGhost", values = { { value = 1, label = '1: "Our world."' }, { value = 0, label = '0: "Not everyone."' } } } },
        variants = { { params = { 0, 0, 0, 0, 0, 0, 0, 1 }, label = "isLionGhost = 1" }, { params = {}, label = "isLionGhost = 0" } } } } },
    { name = "1-8", file = "b", scenes = {
      { zone = 261, event = 63, label = "confluence", ask = true, base = { 5, 0, 0, 0, 0, 0, 0, 0 },
        asks = { { index = 7, name = "isLionGhost", values = { { value = 0, label = "0" }, { value = 1, label = "1" } } },
                 { index = 6, name = "rank6", values = { { value = 1, label = "1" }, { value = 0, label = "0" } } } },
        variants = { { params = { 5 }, label = "x" }, { params = { 5, 0, 0, 0, 0, 0, 0, 1 }, label = "y" } } } } },
    { name = "1-11", file = "c", scenes = {
      { zone = 261, event = 4, label = "again", ask = true, base = { 0, 0, 0, 0, 0, 0, 0, 0 },
        asks = { { index = 7, name = "isLionGhost", values = { { value = 63, label = "63" }, { value = 0, label = "0" } } } },
        variants = { { params = { 0, 0, 0, 0, 0, 0, 0, 63 }, label = "x" }, { params = {}, label = "y" } } } } },
  } }, { id = "rov", name = "Rhapsodies of Vana'diel", kind = "mission", entries = {
    { name = "1-4 Set Free", file = "z", scenes = {
      { zone = 245, event = 178, label = "The trade", choice = "town", variants = { { params = {} } }, either = {
        { label = "Selbina: Abelard", scenes = {
          { zone = 245, event = 178, label = "Abelard, onTrade", variants = { { params = {} } } },
          { zone = 245, event = 181, label = "Abelard, onTrigger", variants = { { params = {} } } } } },
        { label = "Mhaura: Ekokoko", scenes = {
          { zone = 257, event = 370, label = "Ekokoko, onTrade", variants = { { params = {} } } } } } } },
      { zone = 261, event = 5, label = "after", variants = { { params = {} } } },
      { zone = 245, event = 190, label = "The same town again", choice = "town", variants = { { params = {} } }, either = {
        { label = "Selbina", scenes = { { zone = 245, event = 190, label = "s", variants = { { params = {} } } } } },
        { label = "Mhaura", scenes = { { zone = 257, event = 390, label = "m", variants = { { params = {} } } } } } } } } },
    { name = "3-4 The Crucible", file = "scene-overrides.json", scenes = {
      { zone = 245, zones = { 245, 257 }, event = 30044, label = "Iroha (optional)", ask = true,
        variants = { { params = { 0 }, label = "answer 0" }, { params = { 1 }, label = "answer 1" } } },
      { zone = 261, event = 34, label = "Iroha and Balamor", variants = { { params = {} } } } } },
  } } },
  zones = { [245] = "Lower Jeuno", [257] = "Eastern Adoulin", [261] = "Ceizak Battlegrounds" },
  by_zone = {
    [245] = { { zone = 245, event = 10120, label = "Waypoint, onTrigger", source = "Seekers of Adoulin: 1-3", variants = { { params = {} } } } },
    [257] = { { zone = 257, event = 1500, label = "Ploh Trishbahk, onTrigger", source = "Seekers of Adoulin: 1-7",
        pos = { 100.58, -40.15, -63.83, 128 }, variants = { { params = {}, text_table = 0 } } },
      { zone = 257, event = 4, label = "Inthius, onTrigger", source = "", variants = { { params = { 0, 0, 7 } } } } },
    [261] = { { zone = 261, event = 3, label = "", source = "", variants = { { params = {} } } } },
  },
}
local which = arg[1] == "real" and real and "real" or "small"
function require(name)
  assert(name == "data.catalogue")
  if which == "none" then error("module not found") end
  return which == "real" and real() or small
end

local function check(cond, what)
  if not cond then error("FAILED: " .. what, 2) end
end
local function cs(...) spawn(cmds.cs, ...) end
local function el(id) return windows.cs.els[id] end
local function event(e) spawn(win_handler, "cs", e) end
local function row(list, pattern)
  for i, text in ipairs(el(list).rows) do if text:find(pattern, 1, true) then return i end end
  error("no row with " .. pattern .. " in " .. list, 2)
end

dofile("cutscenes.lua")

-- The window: storylines, then a line, then a mission, and back.
cs()
check(windows.cs.open, "//cs opens the window")
check(#el("l1").rows >= 1 and el("l1").rows[row("l1", "Seekers of Adoulin")], "the lines are listed")
event({ kind = "select", id = "l1", index = row("l1", "Seekers of Adoulin") })
check(el("crumb").text == "Seekers of Adoulin", "the crumb names the line")
check(el("l1").columns[1].title == "Mission or quest" and el("l1").columns[2].align == "right", "a line's page: missions and their scene counts")
check(el("l1").rows[1] == "< Back" and el("l1").rows[2]:find("Play the whole line", 1, true), "back and play all")
event({ kind = "edit", id = "find", text = "me" })
event({ kind = "edit", id = "find", text = "me/" })
check(world.chat_line == "/" and el("find").text == "me" and windows.cs.open and not windows.cs.keys,
  "a slash goes to the game's chat line, not the search; the window stays up without the keys")
check(which ~= "small" or #el("l1").rows == 3, "and the list is still narrowed by what was typed before it: " .. #el("l1").rows)
ui.open("cs")
event({ kind = "edit", id = "find", text = "meeting of" })
check(#el("l1").rows == 3 and el("l1").rows[3]:find("1-7 Meeting of the Minds", 1, true), "typing narrows the list")
event({ kind = "select", id = "l1", index = 3 })
check(el("find").text == "", "opening a row clears the typed text")
check(el("crumb").text == "Seekers of Adoulin > 1-7 Meeting of the Minds", "the crumb names the mission")
local at = row("l1", "1500  Ploh Trishbahk, onTrigger")
check(el("l1").rows[at]:find("Eastern Adoulin", 1, true), "a mission's scene names its zone")
local titles = {}
for i, c in ipairs(el("l1").columns) do titles[i] = c.title end
check(which ~= "small" or el("l1").hovers[at].title == "Eastern Adoulin 1500: Ploh Trishbahk, onTrigger" and el("l1").hovers[at].text == "Starts with: (a, b)" and el("l1").hovers[at][1] == nil,
  "a scene's tip is the whole of it, in the fields the client reads (title, text): " .. tostring(el("l1").hovers[at].text))
check(table.concat(titles, ", ") == "Zone, Event, Scene, Starts with", "a mission's page is a table of scenes: " .. table.concat(titles, ", "))

-- Play it: !zone, the wait, !cs, the window back with the row kept.
event({ kind = "select", id = "l1", index = at })
check(sent[1] == "/say !pos 99.080 -40.150 -63.830 257" and not windows.cs.open,
  "another zone: !pos to a step in front of the NPC there, the window closed: " .. tostring(sent[1]))
advance(3)
check(#sent == 1, "no !cs until the zone has settled")
advance(4)
check(sent[2] and sent[2]:find("^/say !cs 1500"), "then !cs: " .. tostring(sent[2]))
advance(3)
check(world.event and not windows.cs.open, "the event runs, the window stays away")
advance(8)
check(windows.cs.open and el("l1").rows[at]:find("1500", 1, true), "the window is back with its rows as they were")
check(el("status").text:find("Played", 1, true), "the status says so: " .. el("status").text)
check(storage.account.cs_last.event == 1500, "the last scene is kept")

-- Again, from storage as JSON gives it back (floats), in the zone already.
storage.account.cs_last = { zone = 257.0, event = 1500.0, params = { 1.0, 2.0 }, text_table = 0.0, name = "x" }
sent = {}
cs("again")
check(sent[1] == "/say !cs 1500 1 2 0 0 0 0 0 0 0", "again: " .. tostring(sent[1]))
advance(3)
check(world.event, "the scene runs")

-- Stop in the middle: the event is released and the zone loaded again where we stand.
cs("stop")
check(sent[2] == "/say !release", "stop releases the running event: " .. tostring(sent[2]))
advance(2)
check(sent[3] == "/say !zone 245", "then out of the zone: " .. tostring(sent[3]))
advance(6)
check(sent[4] == "/say !pos 99.080 -40.150 -63.830 257", "and back to where we stood: " .. tostring(sent[4]))
advance(8)
check(not world.event and world.zone == 257 and windows.cs.open, "and the window is back")

-- In the zone but away from the NPC: !pos alone, then the scene.
world.pos = { x = 0, y = 0, z = 0 }
sent = {}
storage.account.cs_last = { zone = 257, event = 1500, params = {}, pos = { 100.58, -40.15, -63.83, 128 }, name = "x" }
cs("again")
check(sent[1] == "/say !pos 99.080 -40.150 -63.830", "in the zone: !pos alone: " .. tostring(sent[1]))
advance(2)
check(sent[2] == "/say !cs 1500", "then the scene: " .. tostring(sent[2]))
advance(10)

-- Back twice, the zones page, a zone's rows.
event({ kind = "select", id = "l1", index = 1 })
event({ kind = "select", id = "l1", index = 1 })
check(el("crumb").text == "Storylines", "back to the lines")
event({ kind = "set", id = "tabs", index = 2 })
event({ kind = "select", id = "l2", index = row("l2", "Eastern Adoulin") })
check(el("crumb").text == "Eastern Adoulin (zone 257)" and #el("l2").rows > 1, "a zone's scenes")
check(el("l2").columns[4].title == "From" and el("l2").rows[row("l2", "1500  Ploh Trishbahk")]:find("Seekers of Adoulin: 1-7", 1, true),
  "a zone's page says where each scene is from")

-- Search, and a result that is a mission opens on the Storylines page.
event({ kind = "set", id = "tabs", index = 3 })
check(el("crumb").text:find("two letters", 1, true), "search asks for text")
event({ kind = "edit", id = "find", text = "onward to adoulin" })
local hit = row("l3", "Seekers of Adoulin    1-3 Onward to Adoulin") -- where, no event, what
check(el("l3").columns[1].title == "Where" and #el("l3").columns == 3, "the search page has its own columns")
event({ kind = "select", id = "l3", index = hit })
check(el("tabs").at == 1 and el("crumb").text == "Seekers of Adoulin > 1-3 Onward to Adoulin", "a found mission opens")

-- A queue: the mission's scenes in order, across a zone change.
sent = {}
world.zone = 245
event({ kind = "select", id = "l1", index = row("l1", "Play all") })
advance(40)
local order = {}
for _, line in ipairs(sent) do order[#order + 1] = line:match("!(%a+ %d+)") end
check(table.concat(order, ", "):find("cs 10120, zone 261, cs 3", 1, true), "the queue's order: " .. table.concat(order, ", "))
check(windows.cs.open, "the window is back after the queue")

-- Typed forms.
sent = {}
world.zone = 261
cs("play", "261", "34", "1", "2")
check(sent[1] == "/say !cs 34 1 2 0 0 0 0 0 0", "play with parameters: " .. tostring(sent[1]))
advance(10)
sent = {}
cs("play", "261", "x")
check(#sent == 0 and said[#said]:find("//cs play", 1, true), "a bad number is refused")
cs("play", "261", "34")
check(sent[1] == "/say !cs 34", "play without parameters")
advance(2)
cs("skip")
check(sent[2] == "/say !release", "skip releases")
advance(20)
check(sent[3] == "/say !zone 245" and sent[4] and sent[4]:find("^/say !pos .* 261$") and world.zone == 261,
  "and goes out of the zone and back: " .. tostring(sent[4]))
sent = {}
cs("skip")
check(#sent == 0 and said[#said]:find("no event", 1, true), "skip without an event does nothing")

-- A typed play of an event the catalogue has an NPC for stands there too.
sent, world.zone, world.pos = {}, 257, { x = 0, y = 0, z = 0 }
cs("play", "257", "1500")
check(sent[1] == "/say !pos 99.080 -40.150 -63.830", "a typed play stands by the NPC: " .. tostring(sent[1]))
advance(12)
local typed_cs
for _, line in ipairs(sent) do typed_cs = line:find("^/say !cs ") and line or typed_cs end
check(which ~= "small" or typed_cs == "/say !cs 1500 0 0 0 0 0 0 0 0 0",
  "and with no table typed is started with the catalogue's: " .. tostring(typed_cs))
world.zone = 261

-- An event that never begins.
world.cs_works = false
cs("play", "261", "99")
advance(25)
check(said[#said]:find("did not begin", 1, true), "a scene that does not start is reported: " .. said[#said])
world.cs_works = true

-- The server's zone-in event begins after our !cs: ours is waited for behind it, and asked for once only.
sent, world.zone_in = {}, 878
cs("play", "261", "7")
advance(5)
check(said[#said]:find("own event 878 plays first", 1, true), "the server's own event is noticed: " .. said[#said])
advance(6)
check(world.played == 7 and world.event, "then the one asked for runs")
advance(8)
check(#sent == 1 and not world.event, "asked for once: " .. #sent)

-- With the packets.write permission the server's own event is ended at once and marked as seen; ours, which the
-- server then starts on what that one left, is stopped, the zone loaded again, and ours asked for afresh.
sent, said, world.zone_in, world.packets_ok, world.played = {}, {}, 879, true, nil
cs("play", "261", "7")
advance(4.5)
check(world.finished[1] == 879 and #world.finished == 1, "the server is sent the event's end, so its script marks it seen")
check(table.concat(said, " | "):find("own event 879: ended, and marked as seen", 1, true), "and says so: " .. table.concat(said, " | "))
advance(40)
local lines = {}
for i, line in ipairs(sent) do lines[i] = line:match("^/say (!%a+)") end
check(table.concat(lines, " ") == "!cs !release !zone !pos !cs", "ours is stopped, the zone loaded again, ours asked for again: " .. table.concat(lines, " "))
check(sent[5] == "/say !cs 7" and world.played == 7 and not world.event, "and it plays alone: " .. tostring(sent[5]))
world.packets_ok = false

-- Manual page.
sent = {}
el("mzone").text, el("mevent").text, el("mparams").text = "261", "7", "5"
event({ kind = "press", id = "mplay", index = 1 })
check(sent[1] == "/say !cs 7 5 0 0 0 0 0 0 0", "the manual page plays: " .. tostring(sent[1]))
advance(10)

-- Speed and auto-advance.
cs("speed", "3")
check(world.cutscene_speed == 3, "speed")
cs("auto", "1")
cs("play", "261", "34")
advance(4)
check((world.advanced or 0) >= 1, "auto-advance moved a waiting line on")
cs("auto")
local n = world.advanced
advance(6)
check(world.advanced == n, "auto-advance off")

-- Without the permission.
world.permit = false
cs("play", "261", "34")
check(said[#said]:find("/lua grant mod-dev-utils actions", 1, true), "the missing permission is named")
advance(3)

-- A scene that plays in several zones: a row for each zone, and "play all" takes the zone we are in.
if which == "small" then
  world.permit, world.zone, world.event, world.pending = true, 257, nil, nil
  world.cs_works, world.zone_in = true, nil
  advance(3)
  if not windows.cs.open then cs() end
  event({ kind = "set", id = "tabs", index = 1 })
  local function open_row(pattern)
    event({ kind = "select", id = "l1", index = row("l1", pattern) })
  end
  for _ = 1, 3 do
    if el("l1").rows[1] == "< Back" then event({ kind = "select", id = "l1", index = 1 }) end
  end
  open_row("Rhapsodies of Vana'diel")
  open_row("3-4 The Crucible")
  local a, c = row("l1", "2 zones  30044  Iroha (optional)  choose >"), row("l1", "Ceizak Battlegrounds  34")
  check(a < c and #el("l1").rows == 4 and #el("l1").rows[a] < 60, "one short row for it, before the scene that follows: " .. table.concat(el("l1").rows, " | "))
  sent = {}
  event({ kind = "select", id = "l1", index = a })
  check(#sent == 0 and el("crumb").text == "30044 Iroha (optional): play it in which zone?", "it asks the zone: " .. el("crumb").text)
  check(table.concat(el("l1").rows, " | ") == "< Back | Lower Jeuno  245 | Eastern Adoulin  257", "the zones it plays in")
  check(el("l1").columns[1].title == "Zone" and #el("l1").columns == 2, "the zone question has its own columns")
  open_row("Lower Jeuno")
  check(#sent == 0 and el("crumb").text == "30044 Iroha (optional) in Lower Jeuno: which option?", "then the option: " .. el("crumb").text)
  check(table.concat(el("l1").rows, " | ") == "< Back | answer 0  [0] | answer 1  [1]", "the options: " .. table.concat(el("l1").rows, " | "))
  check(el("l1").columns[1].title == "Option" and el("l1").columns[2].title == "Parameters", "and so has the option question")
  event({ kind = "select", id = "l1", index = 1 })
  check(el("crumb").text:find("which zone", 1, true), "back from the options is the zones again")
  open_row("Lower Jeuno")
  open_row("answer 1")
  advance(4)
  check(sent[1] == "/say !zone 245", "it goes to the zone chosen: " .. tostring(sent[1]))
  advance(6)
  check(sent[2] == "/say !cs 30044 1 0 0 0 0 0 0 0", "and starts it with the option chosen: " .. tostring(sent[2]))
  advance(20)
  check(windows.cs.open and el("crumb").text:find("which option", 1, true), "the window comes back where it was")
  event({ kind = "select", id = "l1", index = 1 })
  event({ kind = "select", id = "l1", index = 1 })
  check(el("crumb").text == "Rhapsodies of Vana'diel > 3-4 The Crucible", "two backs return to the mission: " .. el("crumb").text)
  world.zone, world.event, world.pending = 257, nil, nil
  advance(3)
  -- Play all asks the scene's zone and its option too, each as its own question.
  sent, world.prompt = {}, nil
  event({ kind = "select", id = "l1", index = row("l1", "Play all") })
  advance(5)
  check(world.prompt and #sent == 0 and table.concat(world.prompt.buttons, " | ") == "Lower Jeuno | Eastern Adoulin",
    "the queue asks which zone before it plays")
  check(said[#said]:find("30044 Iroha (optional): play it in which zone?", 1, true), "and says what it asks: " .. said[#said])
  local q = world.prompt
  world.prompt = nil
  spawn(q.answer, 2)
  advance(2)
  check(world.prompt and #sent == 0 and table.concat(world.prompt.buttons, " | ") == "answer 0 | answer 1", "then which option")
  q, world.prompt = world.prompt, nil
  spawn(q.answer, 2)
  advance(8)
  check(sent[1] == "/say !cs 30044 1 0 0 0 0 0 0 0", "and plays it there with that option (we are in that zone): " .. tostring(sent[1]))
  advance(40)
end

-- An `either`: ways of which a player sees one. One row; it asks which way; play-all takes one way only.
if which == "small" then
  world.zone, world.event, world.pending, world.cs_works, world.zone_in = 261, nil, nil, true, nil
  advance(3)
  if not windows.cs.open then cs() end
  event({ kind = "set", id = "tabs", index = 1 })
  local function open_row(pattern)
    event({ kind = "select", id = "l1", index = row("l1", pattern) })
  end
  for _ = 1, 4 do
    if el("l1").rows[1] == "< Back" then event({ kind = "select", id = "l1", index = 1 }) end
  end
  open_row("Rhapsodies of Vana'diel")
  open_row("1-4 Set Free")
  check(table.concat(el("l1").rows, " | ") == "< Back | > Play all 4 in order | 2 ways    The trade  choose > | Ceizak Battlegrounds  5  after   | 2 ways    The same town again  choose >",
    "the ways are one row, and play-all counts one way's scenes: " .. table.concat(el("l1").rows, " | "))
  open_row("2 ways")
  check(el("crumb").text == "The trade: which way?" and table.concat(el("l1").rows, " | ") == "< Back | Selbina: Abelard  2 | Mhaura: Ekokoko  1",
    "it asks which way: " .. table.concat(el("l1").rows, " | "))
  open_row("Selbina: Abelard")
  check(el("crumb").text == "Selbina: Abelard" and #el("l1").rows == 4 and el("l1").rows[3]:find("178  Abelard, onTrade", 1, true),
    "a way of several scenes lists them: " .. table.concat(el("l1").rows, " | "))
  event({ kind = "select", id = "l1", index = 1 })
  check(el("crumb").text == "The trade: which way?", "back is the ways again")
  sent = {}
  open_row("Mhaura: Ekokoko")
  advance(8)
  check(sent[1] == "/say !zone 257" and sent[2] == "/say !cs 370", "a way of one scene plays it: " .. table.concat(sent, "; "))
  advance(12)
  event({ kind = "select", id = "l1", index = 1 })
  -- Play all: at the either the queue stops and asks; the answer holds for the next either of the same choice.
  sent, world.prompt = {}, nil
  event({ kind = "select", id = "l1", index = row("l1", "Play all") })
  advance(10)
  check(world.prompt and #sent == 0, "the queue asks before it plays anything of the either")
  check(world.prompt.text:find("The trade", 1, true) and table.concat(world.prompt.buttons, " | ") == "Selbina: Abelard | Mhaura: Ekokoko",
    "with a button for each way: " .. table.concat(world.prompt.buttons, " | "))
  local ask = world.prompt
  world.prompt = nil
  spawn(ask.answer, 2)
  advance(60)
  local order = {}
  for _, line in ipairs(sent) do order[#order + 1] = line:match("!(%a+ %d+)") end
  check(table.concat(order, ", ") == "cs 370, zone 261, cs 5, zone 257, cs 390",
    "the way answered, then the rest, the next either of the same choice on the same way: " .. table.concat(order, ", "))
  check(world.prompt == nil, "and it is not asked twice")
  -- Escape at the question stops the queue.
  sent = {}
  event({ kind = "select", id = "l1", index = row("l1", "Play all") })
  advance(5)
  spawn(world.prompt.answer, nil)
  advance(20)
  check(#sent == 0 and el("status").text:find("Stopped at the question", 1, true), "Escape stops the queue: " .. el("status").text)
end
-- More than three choices come as a pop-up list: the real catalogue's ten city zones.
if which == "real" then
  world.zone, world.event, world.pending, world.cs_works, world.zone_in, world.prompt = 261, nil, nil, true, nil, nil
  advance(3)
  if not windows.cs.open then cs() end
  event({ kind = "set", id = "tabs", index = 1 })
  for _ = 1, 4 do
    if el("l1").rows[1] == "< Back" then event({ kind = "select", id = "l1", index = 1 }) end
  end
  event({ kind = "select", id = "l1", index = row("l1", "Rhapsodies of Vana'diel") })
  event({ kind = "select", id = "l1", index = row("l1", "1-12 Fate's Call") })
  sent = {}
  event({ kind = "select", id = "l1", index = row("l1", "choose >") })
  check(el("crumb").text:find("which zone", 1, true), "the real catalogue's 1-12 asks its zone")
  event({ kind = "select", id = "l1", index = 1 })
  event({ kind = "select", id = "l1", index = 1 })
  event({ kind = "select", id = "l1", index = row("l1", "Play the whole line") })
  advance(5)
  check(world.prompt and world.prompt.menu and #world.prompt.buttons == 10 and #sent == 0,
    "a queue's first question, ten zones, is a pop-up list")
  spawn(world.prompt.answer, nil)
  advance(3)
end

-- Values the script works out: a queue asks about each by its name, once, and later scenes take the answer.
if which == "small" then
  world.zone, world.event, world.pending, world.cs_works, world.zone_in, world.prompt = 261, nil, nil, true, nil, nil
  advance(3)
  if not windows.cs.open then cs() end
  event({ kind = "set", id = "tabs", index = 1 })
  for _ = 1, 4 do
    if el("l1").rows[1] == "< Back" then event({ kind = "select", id = "l1", index = 1 }) end
  end
  event({ kind = "select", id = "l1", index = row("l1", "Lion") })
  sent = {}
  event({ kind = "select", id = "l1", index = row("l1", "Play the whole line") })
  advance(5)
  check(world.prompt and #sent == 0 and said[#said]:find("3 telepoint: isLionGhost?", 1, true),
    "the queue asks about the value by the script's name for it: " .. said[#said])
  check(table.concat(world.prompt.buttons, " | ") == '1: "Our world." | 0: "Not everyone."', "with what each value leads to")
  local q = world.prompt
  world.prompt = nil
  spawn(q.answer, 1)
  advance(12)
  check(sent[1] == "/say !cs 3 0 0 0 0 0 0 0 1 0" or sent[1] == "/say !cs 3 0 0 0 0 0 0 0 1", "the first scene plays with it: " .. tostring(sent[1]))
  check(world.prompt and said[#said]:find("63 confluence: rank6?", 1, true), "the next scene asks only what is new: " .. said[#said])
  q, world.prompt = world.prompt, nil
  spawn(q.answer, 2)
  advance(12)
  check(sent[2] and sent[2]:find("^/say !cs 63 5 0 0 0 0 0 0 1"), "and takes the first answer with the number the script fixes: " .. tostring(sent[2]))
  -- The same name with other numbers is another question: this event tests the value for 63, so the 1 answered
  -- above says nothing of it, and its own answer is not carried on either.
  check(world.prompt and said[#said]:find("4 again: isLionGhost?", 1, true) and table.concat(world.prompt.buttons, " | ") == "63 | 0",
    "isLionGhost with the same numbers was asked once; with other numbers it is asked again: " .. said[#said])
  q, world.prompt = world.prompt, nil
  spawn(q.answer, 1)
  advance(12)
  check(sent[3] and sent[3]:find("^/say !cs 4 0 0 0 0 0 0 0 63"), "and plays with its own answer: " .. tostring(sent[3]))
  advance(20)
end

print(("cutscenes.lua: %s catalogue, ok"):format(which))
