-- /claude: a line to the Claude session that launched the game, with what the game shows at that moment, and the
-- session's answers in the chat log.
--
--   /claude <text>   writes a report, claude/inbox/<id>.json in this mod's data folder: the text, the time, the
--                    zone, you, your target, the event under way (game.event() and the last event_start / end /
--                    zone lines, kept from the moment the mod loads), and every entity within REACH yalms, hidden
--                    ones included. On the fork's client (the dev API) also dev.event(), dev.actor() for us, the
--                    target, the event's actors and everyone within DEV_REACH yalms, and the last MOTIONS
--                    dev_motion changes. The session's watcher (the workspace's tools/claude_inbox.py) sees the
--                    report.
--   /claude shot <text>
--                    the same with a burst of screenshots (claude/<id>-1.png .. -3.png under the game's screenshots
--                    folder). Only when asked for: each one can stall the game's frame for about a second.
--   /claude          says how to use it and where reports go.
--
-- Replies: the session writes one file per message into claude/outbox/ (<name>.txt, written under another name and
-- renamed, so a file is never read half written). Once a second the mod shows each new file in the chat log, in the
-- tell colour, and removes it.
--
-- Snapshots: a <name>.ask file there (JSON: text, shots, every) is a report the session asks for, taken the moment
-- the mod reads it: the same report as /claude shot's, with asked = true and the session's text, and a burst of `shots`
-- screenshots (1 to MAX_SHOTS, default 3) `every` seconds apart (0.1 to 5, default 0.4). This is how the session
-- gets more pictures of a scene that is still playing, without the player typing anything.
--
-- Lines to run: a <name>.run file there is lines the session runs for the player, who asked for them in the
-- session's terminal (for when they cannot type in game). Each line (a game command, a //mod command, plain text) goes
-- to commands.run in order and is shown in the chat log first, so the player sees everything run for them. A timer is
-- not the player's input, so a game command needs the automation permission. The mod answers with claude/inbox/
-- <name>.ran (JSON: lines, each { line, error }), which the session's script reads and removes; refusals the game
-- itself prints (no target, not enough MP) are in the chat log, not there.
--
-- The client keeps one screenshot request at a time (a newer one replaces it) and writes the PNG in the frame, which
-- at a large window takes long enough (about a second at 6144x3456, seen 2026-12-18) for the next two timers to come
-- due in one tick. So each shot is asked for from the one before, never two in a tick; the gaps are then at least
-- the planned ones, and the report's shot_times says when each was really asked (seconds after the report).
--
-- The folder claude/ is skipped by the workspace's settings sync (sync.json's mod_data_skip), so reports and
-- screenshots names stay on this machine.

local DIR = "claude"
local INBOX = DIR .. "/inbox"
local OUTBOX = DIR .. "/outbox"
local REACH = 50          -- yalms: entities further away are left out of a report
local SHOTS = { 0, 0.4, 0.8 } -- /claude shot, seconds after the command: a glitch in an animation is often in some frames only
local TELL = 12           -- the chat mode whose colour the session's lines take (incoming tells)
local KEEP = 30           -- event lines kept for the report
local MAX_SHOTS = 10      -- the longest burst a session's snapshot can ask for (each shot can stall a frame)

local function say(line) chat.add("Claude: " .. line, { colour = TELL }) end

-- The event lines, newest last, kept whatever /evlog says. game.event() has no event id, so this is where the report
-- gets the id, zone and actor of the event under way.
local recent = {}
local current = nil
local function note(t)
  t.at = os.date("%H:%M:%S")
  recent[#recent + 1] = t
  if #recent > KEEP then table.remove(recent, 1) end
end

events.on("event_start", function(id, zone, actor)
  current = { id = id, zone = zone, actor = actor, since = os.date("%H:%M:%S") }
  note({ what = "event_start", id = id, zone = zone, actor = actor })
end)
events.on("event_end", function(id, zone, cancelled)
  current = nil
  note({ what = "event_end", id = id, zone = zone, cancelled = cancelled })
end)
events.on("zone_text", function(id, actor, plain, packet)
  note({ what = "zone_text", id = id, actor = actor, plain = plain, packet = packet })
end)
events.on("zone_change", function(zone, previous)
  current = nil
  note({ what = "zone_change", zone = zone, previous = previous })
end)

-- Each part of the report on its own, so one that raises (a call the client lacks) leaves the rest.
local function try(f, ...)
  local ok, v = pcall(f, ...)
  if ok then return v end
  return { error = tostring(v) }
end

local function zone_name(id)
  local ok, name = pcall(res.zone, id)
  return ok and name or nil
end

-- The date and time to the second; a second report in the same second gets -2, -3, ...
local last_stamp, seq = nil, 0
local function new_id()
  local stamp = os.date("%Y%m%d-%H%M%S")
  seq = stamp == last_stamp and seq + 1 or 1
  last_stamp = stamp
  return stamp .. (seq > 1 and ("-" .. seq) or "")
end

-- The fork's dev API (delphyne/vana-client's integration; nil on an upstream client): each actor's motion changes,
-- newest last, for the report.
local DEV = type(dev) == "table"
local MOTIONS = 80
local motions = {}
if DEV then
  events.on("dev_motion", function(id, from, to)
    motions[#motions + 1] = { at = os.date("%H:%M:%S"), id = id, from = from, to = to }
    if #motions > MOTIONS then table.remove(motions, 1) end
  end)
end

-- dev.actor for the actors a report is most likely about: us, the target, the event's actors and everyone within
-- DEV_REACH yalms.
local DEV_REACH = 20
local function dev_actors(entities, target, ev)
  local want, out = {}, {}
  if type(entities) == "table" then
    for _, e in ipairs(entities) do
      if e.me or (e.distance or 99) <= DEV_REACH then want[e.id] = true end
    end
  end
  if type(target) == "table" and target.id then want[target.id] = true end
  if type(ev) == "table" and not ev.error then
    want[ev.actor or 0] = true
    for _, id in ipairs(ev.bound or {}) do want[id] = true end
  end
  for id in pairs(want) do
    local ok, a = pcall(dev.actor, id)
    if ok and a then out[#out + 1] = a end
  end
  table.sort(out, function(a, b) return a.id < b.id end)
  return out
end

local function report(id, text, shots)
  local player = try(game.player)
  local zone = type(player) == "table" and player.zone or nil
  local target = try(game.target)
  local entities = try(game.entities, { distance = REACH })
  local dev_event = DEV and try(dev.event) or nil
  return {
    id = id,
    text = text,
    time = os.date("%Y-%m-%d %H:%M:%S"),
    zone = zone,
    zone_name = zone and zone_name(zone),
    screenshots = shots,
    player = player,
    target = target,
    info = try(game.info),
    vana_time = try(game.time),
    weather = try(game.weather),
    event = try(game.event),
    event_running = current,
    event_lines = recent,
    entities = entities,
    dev = DEV or nil,
    dev_event = dev_event,
    dev_actors = DEV and dev_actors(entities, target, dev_event) or nil,
    dev_motions = DEV and motions or nil,
  }
end

-- `times`: when to take each screenshot, seconds from now; empty for none.
local function send(text, times, asked)
  local id = new_id()
  local shots, taken = {}, {}
  -- The state is read now, the moment of the command; the file is written once the last shot is asked for, so the
  -- report names every shot. Written as .part and renamed: the watcher only reads .json.
  local r = report(id, text, #times > 0 and shots or nil)
  r.asked = asked or nil
  r.shot_times = #times > 0 and taken or nil
  local t0 = clock()
  local write
  local function shoot(i)
    local ok, name = pcall(client.screenshot, ("%s/%s-%d"):format(DIR, id, i))
    shots[i] = ok and name or ("failed: " .. tostring(name))
    taken[i] = math.floor((clock() - t0) * 100 + 0.5) / 100
    if i < #times then
      timer.after(math.max(times[i + 1] - times[i], 0.05), function() shoot(i + 1) end)
    else
      timer.after(0.1, write)
    end
  end
  write = function()
    local path = ("%s/%s.json"):format(INBOX, id)
    local ok, err = pcall(function()
      -- json.encode refuses a number that is not finite or a string that is not UTF-8: the dev fields, read from
      -- the client's own structures, are the likeliest to hold one, so the report goes without them then.
      local fine, body = pcall(json.encode, r)
      if not fine then
        r.dev_error = tostring(body)
        r.dev_event, r.dev_actors, r.dev_motions = nil, nil, nil
        body = json.encode(r)
      end
      fs.write(path .. ".part", body)
      fs.rename(path .. ".part", path)
    end)
    if not ok then
      say("the report was not written: " .. tostring(err))
    elseif asked then
      say(("snapshot taken for the session (%s, %d shots)"):format(id, #times))
    elseif #times > 0 then
      say(("sent with %d screenshots (%s)"):format(#times, id))
    else
      say(("sent (%s)"):format(id))
    end
  end
  if #times > 0 then timer.after(times[1], function() shoot(1) end) else write() end
end

-- A snapshot's shot times from its ask: `shots` taken `every` seconds apart, both clamped.
local function burst(ask)
  local n = math.floor(tonumber(ask.shots) or #SHOTS)
  n = math.max(1, math.min(MAX_SHOTS, n))
  local every = math.max(0.1, math.min(5, tonumber(ask.every) or 0.4))
  local times = {}
  for i = 1, n do times[i] = (i - 1) * every end
  return times
end

-- Replies (every .txt in the outbox, each line of it as a chat line), lines to run (.run) and snapshots (.ask),
-- oldest name first.
timer.every(1, function()
  local ok, names = pcall(fs.list, OUTBOX)
  if not ok then return end
  for _, name in ipairs(names) do
    local path = OUTBOX .. "/" .. name
    if name:sub(-4) == ".txt" then
      local body = fs.read(path)
      pcall(fs.remove, path)
      for line in (body or ""):gmatch("[^\r\n]+") do say(line) end
    elseif name:sub(-4) == ".run" then
      local body = fs.read(path)
      pcall(fs.remove, path)
      local done = {}
      for raw in (body or ""):gmatch("[^\r\n]+") do
        local line = raw:match("^%s*(.-)%s*$")
        if line ~= "" then
          say("ran for you: " .. line)
          local ok, err = pcall(commands.run, line)
          if not ok then say("refused: " .. tostring(err)) end
          done[#done + 1] = { line = line, error = (not ok) and tostring(err) or nil }
        end
      end
      local out = ("%s/%s.ran"):format(INBOX, name:sub(1, -5))
      pcall(function()
        fs.write(out .. ".part", json.encode({ lines = done }))
        fs.rename(out .. ".part", out)
      end)
    elseif name:sub(-4) == ".ask" then
      local body = fs.read(path)
      pcall(fs.remove, path)
      local fine, ask = pcall(json.decode, body or "")
      if not fine or type(ask) ~= "table" then ask = {} end
      send(type(ask.text) == "string" and ask.text or "", burst(ask), true)
    end
  end
end)

commands.register("claude", function(...)
  local words = { ... }
  local shot = words[1] ~= nil and words[1]:lower() == "shot"
  if shot then table.remove(words, 1) end
  local text = table.concat(words, " ")
  if text == "" and not shot then
    say("/claude <what is wrong> sends it with the game's state to the Claude session that launched the game;"
      .. " /claude shot <what is wrong> adds screenshots, which freeze the game for a moment. Reports go to mod-data/mod-dev-utils/files/" .. INBOX .. ".")
    return
  end
  send(text, shot and SHOTS or {})
end)
