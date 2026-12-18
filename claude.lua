-- /claude: a line to the Claude session that launched the game, with what the game shows at that moment, and the
-- session's answers in the chat log.
--
--   /claude <text>   takes a burst of screenshots (claude/<id>-1.png .. -3.png under the game's screenshots folder)
--                    and writes a report, claude/inbox/<id>.json in this mod's data folder: the text, the time, the
--                    zone, you, your target, the event under way (game.event() and the last event_start / end /
--                    zone lines, kept from the moment the mod loads), and every entity within REACH yalms, hidden
--                    ones included. On the fork's client (the dev API) also dev.event(), dev.actor() for us, the
--                    target, the event's actors and everyone within DEV_REACH yalms, and the last MOTIONS
--                    dev_motion changes. The session's watcher (the workspace's tools/claude_inbox.py) sees the
--                    report.
--   /claude          says whether replies have come and where reports go.
--
-- Replies: the session writes one file per message into claude/outbox/ (<name>.txt, written under another name and
-- renamed, so a file is never read half written). Once a second the mod shows each new file in the chat log, in the
-- tell colour, and removes it.
--
-- The folder claude/ is skipped by the workspace's settings sync (sync.json's mod_data_skip), so reports and
-- screenshots names stay on this machine.

local DIR = "claude"
local INBOX = DIR .. "/inbox"
local OUTBOX = DIR .. "/outbox"
local REACH = 50          -- yalms: entities further away are left out of a report
local SHOTS = { 0, 0.4, 0.8 } -- seconds after the command: a glitch in an animation is often in some frames only
local TELL = 12           -- the chat mode whose colour the session's lines take (incoming tells)
local KEEP = 30           -- event lines kept for the report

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

local seq = 0
local function new_id()
  seq = seq + 1
  return os.date("%Y%m%d-%H%M%S") .. (seq > 1 and ("-" .. seq) or "")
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

local function send(text)
  local id = new_id()
  local shots = {}
  for i, after in ipairs(SHOTS) do
    timer.after(after, function()
      local ok, name = pcall(client.screenshot, ("%s/%s-%d"):format(DIR, id, i))
      shots[i] = ok and name or ("failed: " .. tostring(name))
    end)
  end
  -- The state is read now, the moment of the command; the file is written once the last shot is asked for, so the
  -- report names every shot. Written as .part and renamed: the watcher only reads .json.
  local r = report(id, text, shots)
  timer.after(SHOTS[#SHOTS] + 0.1, function()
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
    if ok then say(("sent (%s)"):format(id)) else say("the report was not written: " .. tostring(err)) end
  end)
end

-- Replies: every .txt in the outbox, oldest name first, each line of it as a chat line.
timer.every(1, function()
  local ok, names = pcall(fs.list, OUTBOX)
  if not ok then return end
  for _, name in ipairs(names) do
    if name:sub(-4) == ".txt" then
      local path = OUTBOX .. "/" .. name
      local body = fs.read(path)
      pcall(fs.remove, path)
      for line in (body or ""):gmatch("[^\r\n]+") do say(line) end
    end
  end
end)

commands.register("claude", function(...)
  local text = table.concat({ ... }, " ")
  if text == "" then
    say("/claude <what is wrong> sends it with screenshots and the game's state to the Claude session that"
      .. " launched the game. Reports go to mod-data/mod-dev-utils/files/" .. INBOX .. ".")
    return
  end
  send(text)
end)
