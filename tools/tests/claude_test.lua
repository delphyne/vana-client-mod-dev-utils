-- claude.lua against a pretend client: lua tools/tests/claude_test.lua (from the mod's folder; make check runs it
-- when lua is installed). The stubs are the parts of vana-client's mod API /claude uses: timers on a clock that
-- the test moves, files in a table, screenshots that record their names.

local now, timers, said, shots, files, handlers, cmds = 0, {}, {}, {}, {}, {}, {}

local function timer_add(at, every, f) timers[#timers + 1] = { at = at, every = every, f = f } end
timer = {
  after = function(s, f) timer_add(now + s, nil, f) end,
  every = function(s, f) timer_add(now + s, s, f) end,
}
local function advance(seconds)
  for _ = 1, math.floor(seconds * 10 + 0.5) do
    now = now + 0.1 + 1e-9
    for _, t in ipairs({ table.unpack(timers) }) do
      if not t.done and now >= t.at then
        t.f()
        if t.every then t.at = t.at + t.every else t.done = true end
      end
    end
  end
end

chat = { add = function(t, how) said[#said + 1] = { text = t, how = how } end }
-- The tick each shot was asked in: the client keeps one request per frame, so two in a tick would lose one.
local shot_ticks = {}
client = {
  screenshot = function(name)
    shots[#shots + 1] = name
    shot_ticks[#shot_ticks + 1] = now
    return name .. ".png"
  end,
}
clock = function() return now end
res = { zone = function(id) return id == 263 and "Yorcia Weald" or nil end }
events = { on = function(name, h) handlers[name] = h end }
-- Lines run for the player; a line starting "/refuse" fails the way a missing permission does.
local ran = {}
commands = {
  register = function(name, h) cmds[name] = h end,
  run = function(line)
    if line:sub(1, 7) == "/refuse" then error("a game action outside the player's input needs the automation permission") end
    ran[#ran + 1] = line
  end,
}
game = {
  player = function() return { zone = 263, name = "Ann" } end,
  target = function() return nil end,
  info = function() return {} end,
  time = function() return {} end,
  weather = function() return 0 end,
  event = function() return { text = { lines = { "Iroha : ..." }, actor = 7 } } end,
  entities = function(f) assert(f.distance == 50) return { { id = 7, name = "Iroha", hidden = false, look = {} } } end,
}
fs = {
  write = function(p, d) files[p] = d end,
  read = function(p) return files[p] end,
  remove = function(p) files[p] = nil end,
  rename = function(a, b) files[b], files[a] = assert(files[a]), nil end,
  list = function(dir)
    local out = {}
    for p in pairs(files) do
      local rest = p:sub(1, #dir + 1) == dir .. "/" and p:sub(#dir + 2)
      if rest and not rest:find("/") then out[#out + 1] = rest end
    end
    table.sort(out)
    return out
  end,
}
-- The report as a table: the test reads the fields back instead of parsing JSON.
local encoded = {}
-- Asks are written by the test as names of tables in `asks`; anything else does not decode.
local asks = {}
json = {
  encode = function(v) encoded[#encoded + 1] = v return "#" .. #encoded end,
  decode = function(t) return asks[t] or error("not JSON: " .. t) end,
}

package.path = "./?.lua;" .. package.path
require("claude")

local function check(cond, what) if not cond then error("FAIL: " .. what, 2) end end
local function last() return said[#said] and said[#said].text end

-- Usage with no text.
cmds.claude()
check(last():find("/claude <what is wrong>", 1, true), "usage line")

-- Without `shot`: the report at once, no screenshots.
cmds.claude("no", "pictures", "shot")
advance(1)
check(#shots == 0, "no shots without shot first, got " .. #shots)
check(encoded[#encoded].text == "no pictures shot" and encoded[#encoded].screenshots == nil
  and encoded[#encoded].shot_times == nil, "a report without screenshots")
check(last():find("^Claude: sent %("), "sent line: " .. tostring(last()))
files = {}

-- With it, a report and its shots: the event's id comes from event_start; three shots; the file is renamed from .part once they are taken.
handlers.event_start(42, 263, 7)
cmds.claude("Shot", "iroha's", "hair", "is", "messed", "up")
advance(0.5)
check(#shots == 2, "two shots by 0.5 s, got " .. #shots)
check(next(files) == nil, "no file before the last shot")
advance(0.6)
check(#shots == 3, "three shots")
local id = shots[1]:match("^claude/(.+)%-1$")
check(id, "shot name claude/<id>-1: " .. tostring(shots[1]))
local path = "claude/inbox/" .. id .. ".json"
check(files[path] and not files[path .. ".part"], "report at " .. path)
local r = encoded[tonumber(files[path]:sub(2))]
check(r.text == "iroha's hair is messed up", "text")
check(r.zone_name == "Yorcia Weald", "zone name")
check(r.event_running.id == 42 and r.event_running.actor == 7, "event under way from event_start")
check(r.event_lines[1].what == "event_start", "event lines")
check(r.entities[1].name == "Iroha", "entities")
check(#r.screenshots == 3 and r.screenshots[3] == "claude/" .. id .. "-3.png", "screenshots named in the report")
check(last() == "Claude: sent with 3 screenshots (" .. id .. ")", "sent line: " .. tostring(last()))

-- event_end clears the event under way.
handlers.event_end(42, 263, false)
cmds.claude("again")
advance(1)
check(encoded[#encoded].event_running == nil, "no event after event_end")

-- Replies: each line of each .txt in name order, in the tell colour; the file is removed; a .part is left alone.
files["claude/outbox/2.txt"] = "second\n"
files["claude/outbox/1.txt"] = "first line\nsecond line\n"
files["claude/outbox/3.part"] = "half written"
local before = #said
advance(1.1)
check(#said == before + 3, "three reply lines, got " .. (#said - before))
check(said[before + 1].text == "Claude: first line" and said[before + 3].text == "Claude: second", "reply order")
check(said[before + 1].how.colour == 12, "tell colour")
check(files["claude/outbox/1.txt"] == nil and files["claude/outbox/3.part"], "read files removed, .part kept")
check(encoded[#encoded].dev == nil and encoded[#encoded].dev_actors == nil, "no dev fields without the dev API")
files["claude/outbox/3.part"] = nil

-- A snapshot the session asks for: five shots 0.2 s apart, the session's text, asked = true; the .ask is removed.
asks.five = { text = "the scene now", shots = 5, every = 0.2 }
files["claude/outbox/9.ask"] = "five"
shots = {}
advance(1.0)
check(files["claude/outbox/9.ask"] == nil, "ask removed")
advance(1.2)
check(#shots == 5, "five shots, got " .. #shots)
r = encoded[#encoded]
check(r.asked == true and r.text == "the scene now" and #r.screenshots == 5, "asked report")
check(last():find("snapshot taken for the session", 1, true), "snapshot line: " .. tostring(last()))
check(r.shot_times[1] < r.shot_times[5], "shot times kept: " .. table.concat(r.shot_times, ","))
-- An ask that is not JSON, or asks too much, still gets a report, within the limits (10 shots, 0.1 s at least).
asks.many = { shots = 500, every = 0 }
files["claude/outbox/a.ask"] = "many"
files["claude/outbox/b.ask"] = "garbage"
shots, shot_ticks = {}, {}
advance(5)
check(#shots == 10 + 3, "10 shots for the large ask and 3 for the broken one, got " .. #shots)
for i = 2, #shot_ticks do
  -- The two bursts run side by side; each burst's own shots never share a tick.
  for j = 1, i - 1 do
    local same = shots[i]:match("^(.*)%-") == shots[j]:match("^(.*)%-")
    check(not (same and shot_ticks[i] == shot_ticks[j]), "two shots of one burst in a tick: " .. shots[i])
  end
end
check(encoded[#encoded].text == "" and encoded[#encoded].asked, "broken ask: empty text")
check(r.dev == nil, "no dev fields")

-- Lines to run: each non-blank line, trimmed, in order, each shown in the chat log first; the answer lists them with
-- any error; the .run is removed.
files["claude/outbox/5.run"] = "  /target <bt>\n\n//evlog\n/refuse this\n"
before = #said
advance(1.1)
check(files["claude/outbox/5.run"] == nil, ".run removed")
check(#ran == 2 and ran[1] == "/target <bt>" and ran[2] == "//evlog", "lines run in order: " .. table.concat(ran, " | "))
check(said[before + 1].text == "Claude: ran for you: /target <bt>", "ran line shown: " .. said[before + 1].text)
check(last():find("refused: ", 1, true), "refusal shown: " .. tostring(last()))
local ran_file = files["claude/inbox/5.ran"]
check(ran_file and not files["claude/inbox/5.ran.part"], "answer at claude/inbox/5.ran")
local answer = encoded[tonumber(ran_file:sub(2))]
check(#answer.lines == 3 and answer.lines[1].error == nil and answer.lines[3].error:find("automation", 1, true),
  "answer lines with the refusal")

-- With the fork's dev API: the event's bound actors, the target and the near ones get dev.actor; motions are kept.
dev = {
  actor = function(id) return ({ [7] = { id = 7, motion = "idl" }, [9] = { id = 9, motion = "kut4" } })[id] end,
  event = function() return { id = 42, actor = 7, bound = { 9 }, threads = {} } end,
}
timers = {}
package.loaded.claude = nil
require("claude")
handlers.dev_motion(9, "idl", "kut4")
cmds.claude("with", "dev")
advance(1)
r = encoded[#encoded]
check(r.dev == true and r.dev_event.id == 42, "dev.event in the report")
check(#r.dev_actors == 2 and r.dev_actors[1].id == 7 and r.dev_actors[2].id == 9, "dev.actor for the entity and the bound actor")
check(#r.dev_motions == 1 and r.dev_motions[1].to == "kut4", "dev_motion kept")

print("claude.lua: ok")
