-- The cutscene browser: plays any event on a private server (LandSandBoat) with its GM commands, from a list.
--
--   //cs                       opens or closes the browser: the scenes by mission and quest line, by zone, by search,
--                              or a zone and event id typed in
--   //cs play <zone> <event> [parameters...]    plays one event (up to 8 parameters, then the text table), from
--                              in front of its NPC when the catalogue lists the event with one
--   //cs again                 plays the last one again
--   //cs skip                  ends the event that is running (!release), then leaves the zone and comes back,
--                              which clears what a scene cut short leaves on screen; a queue goes on
--   //cs stop                  the same, and the rest of a queue is dropped
--   //cs speed <1-4>           events play this many times faster
--   //cs auto [seconds|off]    moves waiting dialogue on by itself after that long (off when the mod loads)
--   //cs weather <id|name>     !setweather
--   //cs time <seconds>        !addtime: the server's clock that many seconds from the real one (0 puts it back)
--
-- The list is data/catalogue.lua, made by `make catalogue` from LandSandBoat's scripts; without it the typed forms
-- and the Manual page still work.
--
-- How it plays: `!zone <id>` when we are elsewhere, then `!cs <event> ...`, said as chat lines with commands.run.
-- That is a game action, so the mod needs the `actions` permission, and every play starts from the player's own
-- input (a typed //cs, a click in the window): the handler keeps that standing while it sleeps and waits, which is
-- how a queue of scenes and the auto-advance run without the `automation` permission.

local WIN = "cs"
local TABS = { "Storylines", "Zones", "Search", "Manual" }
local LISTS = { "l1", "l2", "l3" }
local ROWS = 14 -- list rows shown
local FOUND_MAX = 300 -- search results listed
local ZONE_WAIT = 90 -- seconds for a !zone to land
local SETTLE = 4 -- seconds in a new zone before !cs (the server drops a !cs sent as we arrive)
local START_WAIT = 20 -- seconds for the event to begin after !cs

local function say(text)
  chat.add("cs: " .. text)
  log.info("cs: " .. text)
end

--------------------------------------------------------------------------------------------------------------------
-- The catalogue
--------------------------------------------------------------------------------------------------------------------

local cat -- data/catalogue.lua's table, false when it could not be loaded, nil before the first try
local zones_sorted, index

local function zone_name(id)
  return res.zone(id) or (cat and cat.zones[id]) or ("zone " .. tostring(id))
end

local function catalogue()
  if cat == nil then
    local t0 = clock()
    local ok, data = pcall(require, "data.catalogue")
    if ok and type(data) == "table" and data.storylines then
      cat = data
      log.info(("cs: catalogue loaded in %.0f ms (LandSandBoat %s)"):format((clock() - t0) * 1000, tostring(data.lsb)))
    else
      cat = false
      log.info("cs: no catalogue: " .. tostring(data))
    end
  end
  return cat or nil
end

local function clip(text, n)
  if #text <= n then return text end
  return text:sub(1, n - 3) .. "..."
end

-- One playable thing: a scene with one of its variants' parameters.
local function playable(scene, variant, source)
  local p = { zone = scene.zone, event = scene.event, params = variant.params, text_table = variant.text_table,
    pos = scene.pos }
  local what = scene.label ~= "" and scene.label or "(no label)"
  local tail = ""
  if #variant.params > 0 then tail = tail .. " [" .. table.concat(variant.params, ", ") .. "]" end
  if variant.args then tail = tail .. " (" .. clip(variant.args, 40) .. ")" end
  if variant.label then tail = tail .. " - " .. clip(variant.label, 50) end
  if source and source ~= "" then tail = tail .. " <" .. source .. ">" end
  p.text = ("%d  %s%s"):format(scene.event, what, tail)
  p.name = ("%s %d: %s"):format(zone_name(scene.zone), scene.event, what)
  return p
end

-- A scene's rows: one for each variant.
local function scene_rows(rows, scene, with_zone, source)
  for _, v in ipairs(scene.variants) do
    local p = playable(scene, v, source)
    rows[#rows + 1] = { kind = "scene", play = p,
      text = clip(with_zone and (zone_name(scene.zone) .. "  " .. p.text) or p.text, 120) }
  end
end

-- The first variant of every scene, in order: what "play all" queues.
local function queue_of(entries)
  local q = {}
  for _, e in ipairs(entries) do
    for _, s in ipairs(e.scenes) do q[#q + 1] = playable(s, s.variants[1]) end
  end
  return q
end

local function sorted_zones()
  if not zones_sorted then
    zones_sorted = {}
    for id in pairs(cat.by_zone) do zones_sorted[#zones_sorted + 1] = { id = id, name = zone_name(id) } end
    table.sort(zones_sorted, function(a, b) return a.name < b.name end)
  end
  return zones_sorted
end

-- Everything the Search page looks through, with its text in lower case: zones, missions and quests, scenes.
local function search_index()
  if index then return index end
  index = {}
  local function add(text, row)
    row.hay = text:lower()
    index[#index + 1] = row
  end
  for _, z in ipairs(sorted_zones()) do
    add(z.name, { kind = "zone", zone = z.id, text = ("Zone: %s (%d scenes)"):format(z.name, #cat.by_zone[z.id]) })
  end
  for _, line in ipairs(cat.storylines) do
    for _, e in ipairs(line.entries) do
      add(e.name, { kind = "entry", line = line, entry = e, text = line.name .. ": " .. e.name })
      local rows = {}
      for _, s in ipairs(e.scenes) do scene_rows(rows, s, true, e.name) end
      for _, r in ipairs(rows) do add(r.text, r) end
    end
  end
  for _, z in ipairs(sorted_zones()) do
    local rows = {}
    for _, s in ipairs(cat.by_zone[z.id]) do
      if s.source == "" then scene_rows(rows, s, true) end -- a storyline's scenes are in the index already
    end
    for _, r in ipairs(rows) do add(r.text, r) end
  end
  return index
end

--------------------------------------------------------------------------------------------------------------------
-- Playing
--------------------------------------------------------------------------------------------------------------------

local run = { gen = 0, busy = false, started = nil, zoned = 0, dirty = false }
local built = false

local function status(text)
  if built then ui.update(WIN, "status", { text = text }) end
end

-- A GM command, said as a chat line. False (with a line in the log) when the mod may not act.
local said_at = -10
local function gm(line)
  -- The client sends one chat line a second, as retail does, and refuses a second one inside it ("...A command
  -- error occurred."): wait out what is left of the second.
  local wait = said_at + 1.2 - clock()
  if wait > 0 then sleep(wait) end
  said_at = clock()
  local ok, err = pcall(commands.run, "/say " .. line)
  if not ok then
    say(tostring(err))
    say("the browser needs the actions permission: /lua grant mod-dev-utils actions")
  end
  return ok
end

local function cs_line(p)
  local words = { "!cs", ("%d"):format(p.event) } -- %d: a number read back from storage may be a float
  if #p.params > 0 or p.text_table then
    for i = 1, 8 do words[#words + 1] = ("%d"):format(p.params[i] or 0) end
    if p.text_table then words[#words + 1] = ("%d"):format(p.text_table) end
  end
  return table.concat(words, " ")
end

events.on("event_start", function(id) run.started = id end)
events.on("zone_change", function() run.zoned = run.zoned + 1 end)

-- Where to stand for a scene an NPC starts: a step in front of it (its rotation is 0..255, 0 east, clockwise seen
-- from above). The event still runs on us, not on the NPC as a real talk would, but its cameras and the places it
-- walks us to are laid out for someone standing here.
local function stand(pos)
  local theta = (pos[4] or 0) / 256 * 2 * math.pi
  return pos[1] + 1.5 * math.cos(theta), pos[2], pos[3] - 1.5 * math.sin(theta)
end

local function near(x, z)
  local me = game.player()
  local at = me and me.pos
  return at and (at.x - x) ^ 2 + (at.z - z) ^ 2 < 9
end

-- Puts the zone back after a scene cut short, which leaves the client as the script had it (a black screen, the
-- event's own area in place of the zone, hidden actors): out to another zone and back to where we stood. A zone
-- change to the zone we are in is not enough: the client keeps the scene it has loaded for it, the event's area
-- included (the workspace's bug list has both). True when we are back.
local AWAY, AWAY_ALSO = 245, 246 -- Lower Jeuno, or Port Jeuno when that is where we are
local function reload()
  local me, zone = game.player(), game.zone()
  local at = me and me.pos
  if not (at and zone) then return false end
  local away = zone == AWAY and AWAY_ALSO or AWAY
  if not gm(("!zone %d"):format(away)) then return false end
  wait_until(function() return game.zone() == away end, ZONE_WAIT)
  if game.zone() ~= away then return false end
  sleep(2)
  if not gm(("!pos %.3f %.3f %.3f %d"):format(at.x, at.y, at.z, zone)) then return false end
  wait_until(function() return game.zone() == zone end, ZONE_WAIT)
  if game.zone() ~= zone then return false end
  sleep(SETTLE)
  return true
end

-- Waits while an event runs, and for the ones its ending starts (a server script may chain them). True when idle.
local function wait_idle(gen)
  while true do
    wait_until(function() return run.gen ~= gen or not game.event() end)
    if run.gen ~= gen then return false end
    sleep(1.5)
    if run.gen ~= gen then return false end
    if not game.event() then return true end
  end
end

-- Plays one scene to its end. Returns true, or false and why.
local function play_one(p, gen)
  if game.event() then
    say("waiting for the running event to end (//cs skip ends it)")
    if not wait_idle(gen) then return false, "stopped" end
  end
  if game.zone() ~= p.zone then
    say(("to %s"):format(zone_name(p.zone)))
    local go = ("!zone %d"):format(p.zone)
    if p.pos then go = ("!pos %.3f %.3f %.3f"):format(stand(p.pos)) .. (" %d"):format(p.zone) end
    if not gm(go) then return false, "stopped" end
    wait_until(function() return run.gen ~= gen or game.zone() == p.zone end, ZONE_WAIT)
    if run.gen ~= gen then return false, "stopped" end
    if game.zone() ~= p.zone then
      return false, ("still not in zone %d after %d seconds: is this character a GM on a private server?"):format(
        p.zone, ZONE_WAIT)
    end
    sleep(SETTLE)
    if run.gen ~= gen then return false, "stopped" end
    if game.event() and not wait_idle(gen) then return false, "stopped" end -- the zone's own zone-in event
  end
  if p.pos then
    local x, y, z = stand(p.pos)
    if not near(x, z) then
      if not gm(("!pos %.3f %.3f %.3f"):format(x, y, z)) then return false, "stopped" end
      wait_until(function() return run.gen ~= gen or near(x, z) end, 5)
      sleep(1)
      if run.gen ~= gen then return false, "stopped" end
    end
  end
  -- A zone-in event of the server's own may still be loading when we get here (it begins up to 10 seconds after the
  -- zone does, and game.event() is nil until then). The server keeps our !cs and starts it when that one ends, so:
  -- send, and when another event begins first, wait for it and then for ours; ask once more if ours never comes.
  local line = cs_line(p)
  for attempt = 1, 2 do
    run.started = nil
    say(line)
    if not gm(line) then return false, "stopped" end
    wait_until(function() return run.gen ~= gen or run.started or game.event() end, START_WAIT)
    if run.gen ~= gen then return false, "stopped" end
    if not (run.started or game.event()) then
      return false, ("event %d did not begin in %d seconds (the client's log and `make lsb-logs S=map` say why)"):format(
        p.event, START_WAIT)
    end
    if not run.started or run.started == p.event then break end
    say(("the server's own event %d plays first"):format(run.started))
    run.started = nil
    wait_until(function() return run.gen ~= gen or not game.event() end)
    wait_until(function() return run.gen ~= gen or run.started or game.event() end, 5)
    if run.gen ~= gen then return false, "stopped" end
    if run.started or game.event() then break end -- ours, kept by the server
    if attempt == 2 then return false, ("event %d did not begin after the server's own"):format(p.event) end
  end
  if not wait_idle(gen) then return false, "stopped" end
  return true
end

local function remember(p)
  storage.account.cs_last = { zone = p.zone, event = p.event, params = p.params, text_table = p.text_table,
    pos = p.pos, name = p.name }
end

-- Plays the scenes in order. Call it from the player's input only (see the top of the file).
local function play(scenes, title)
  if #scenes == 0 then return end
  if run.busy then
    say("already playing: //cs stop first")
    return
  end
  run.gen = run.gen + 1
  local gen = run.gen
  run.busy = true
  local reopen = ui.is_open(WIN)
  ui.close(WIN)
  local ok, err = pcall(function()
    for i, p in ipairs(scenes) do
      remember(p)
      local head = #scenes > 1 and ("%d/%d %s"):format(i, #scenes, p.name or "") or (p.name or "")
      status("Playing " .. head)
      if #scenes > 1 then say(head) end
      local done, why = play_one(p, gen)
      if run.dirty then wait_until(function() return not run.dirty end, 2 * ZONE_WAIT + SETTLE + 15) end
      if why == "stopped" then
        status("Stopped at " .. head)
        return
      elseif not done then
        say(why)
        status(why)
        if #scenes == 1 then return end
      else
        status("Played " .. head)
      end
    end
    if #scenes > 1 then
      say(("%s: all %d scenes played"):format(title or "queue", #scenes))
    end
  end)
  run.busy = false
  if not ok then say(tostring(err)) end
  if reopen then ui.open(WIN) end
end

-- Ends the running event with !release and loads the zone again (see `reload`). Without an event it does nothing.
-- A queue goes on with its next scene once the zone is back.
local function skip()
  if not game.event() then
    say("no event is running")
    return
  end
  if run.dirty then return end
  run.dirty = true
  local ok, err = pcall(function()
    if not gm("!release") then return end
    say("!release, then out of the zone and back to clear what the scene left")
    wait_until(function() return not game.event() end, 10)
    sleep(0.5)
    if not reload() then say("the zone did not load again: //cs play, or !zone, puts things right") end
  end)
  run.dirty = false
  if not ok then say(tostring(err)) end
end

-- Stops the queue, and the scene with it.
local function stop()
  run.gen = run.gen + 1
  if run.busy then say("stopped") end
  if game.event() then skip() end
end

--------------------------------------------------------------------------------------------------------------------
-- Auto-advance: off when the mod loads. The loop is the //cs auto handler itself, asleep between looks, so it acts
-- with the standing of the player's input that started it.
--------------------------------------------------------------------------------------------------------------------

local auto = { on = false, delay = 3, gen = 0 }

local function auto_set(arg)
  auto.gen = auto.gen + 1
  local gen = auto.gen
  local seconds = tonumber(arg)
  if arg == "off" or (not arg and auto.on) then
    auto.on = false
    say("auto-advance off")
    return
  elseif arg and not seconds then
    say("//cs auto [seconds|off]")
    return
  end
  auto.on, auto.delay = true, math.max(0, seconds or auto.delay)
  say(("auto-advance on: a waiting line moves on after %.1f seconds"):format(auto.delay))
  while auto.on and auto.gen == gen do
    local ev = game.event()
    if ev and ev.text and ev.text.waiting and not ev.menu and ev.text.open >= auto.delay then
      actions.advance()
      sleep(0.3)
    end
    sleep(0.1)
  end
end

--------------------------------------------------------------------------------------------------------------------
-- The window
--------------------------------------------------------------------------------------------------------------------

-- Each list page has a path into the catalogue (line, then entry; or zone), the text typed to narrow it, and the
-- cursor's row at each level, to come back to.
local nav = {
  tab = 1,
  { path = {}, at = { 1 }, find = "" },
  { path = {}, at = { 1 }, find = "" },
  { path = {}, at = { 1 }, find = "" },
}
local shown = { {}, {}, {} } -- the rows each list shows, as the tables made below

local function narrowed(rows, find)
  if find == "" then return rows end
  local out, needle = {}, find:lower()
  for _, r in ipairs(rows) do
    if r.kind == "back" or r.kind == "all" or r.text:lower():find(needle, 1, true) then out[#out + 1] = r end
  end
  return out
end

local function rows_for(tab)
  local n, rows, crumb = nav[tab], {}, TABS[tab]
  if not catalogue() then
    return {}, "No list of scenes: run `make catalogue` in the mod's folder, then /lua reload mod-dev-utils."
  end
  if tab == 1 then
    local line, entry = n.path[1], n.path[2]
    if entry then
      crumb = line.name .. " > " .. entry.name
      rows[1] = { kind = "back", text = "< Back" }
      local q = queue_of({ entry })
      if #q > 1 then rows[2] = { kind = "all", scenes = q, title = entry.name, text = ("> Play all %d in order"):format(#q) } end
      for _, s in ipairs(entry.scenes) do scene_rows(rows, s, true) end
    elseif line then
      crumb = line.name
      rows[1] = { kind = "back", text = "< Back" }
      local q = queue_of(line.entries)
      rows[2] = { kind = "all", scenes = q, title = line.name, text = ("> Play the whole line: %d scenes in order"):format(#q) }
      for _, e in ipairs(line.entries) do
        rows[#rows + 1] = { kind = "entry", line = line, entry = e, text = ("%s (%d)"):format(e.name, #e.scenes) }
      end
    else
      for _, l in ipairs(cat.storylines) do
        rows[#rows + 1] = { kind = "line", line = l, text = ("%s (%d)"):format(l.name, #l.entries) }
      end
    end
  elseif tab == 2 then
    local zone = n.path[1]
    if zone then
      crumb = ("%s (zone %d)"):format(zone_name(zone), zone)
      rows[1] = { kind = "back", text = "< Back" }
      for _, s in ipairs(cat.by_zone[zone] or {}) do scene_rows(rows, s, false, s.source) end
    else
      for _, z in ipairs(sorted_zones()) do
        rows[#rows + 1] = { kind = "zone", zone = z.id, text = ("%s (%d)"):format(z.name, #cat.by_zone[z.id]) }
      end
    end
  else
    if #n.find < 2 then return {}, "Search: type two letters or more" end
    local needle = n.find:lower()
    for _, r in ipairs(search_index()) do
      if r.hay:find(needle, 1, true) then
        rows[#rows + 1] = r
        if #rows == FOUND_MAX then break end
      end
    end
    return rows, ("Search: %s%d found"):format(#rows == FOUND_MAX and "the first " or "", #rows)
  end
  return narrowed(rows, n.find), crumb
end

local function refresh()
  local tab = nav.tab
  if tab > 3 then
    ui.update(WIN, "crumb", { text = "A zone and an event id; the parameters are numbers with spaces between." })
    return
  end
  local n = nav[tab]
  local rows, crumb = rows_for(tab)
  shown[tab] = rows
  local texts = {}
  for i, r in ipairs(rows) do texts[i] = r.text end
  local at = math.max(1, math.min(n.at[#n.path + 1] or 1, #rows))
  ui.update(WIN, LISTS[tab], { rows = texts, at = at })
  ui.update(WIN, "crumb", { text = crumb })
  ui.update(WIN, "find", { text = n.find })
end

local function build()
  if built then return end
  local last = storage.account.cs_last
  ui.window(WIN, {
    title = "Cutscenes",
    width = 560,
    help = "Enter on a row opens it or plays it. Typing narrows the list. //cs skip ends a scene, //cs stop a queue.",
    elements = {
      { type = "tabs", id = "tabs", items = TABS, at = nav.tab },
      { type = "text", id = "crumb", text = "", dim = true },
      { type = "list", id = "l1", page = 1, rows = {}, height = ROWS },
      { type = "list", id = "l2", page = 2, rows = {}, height = ROWS },
      { type = "list", id = "l3", page = 3, rows = {}, height = ROWS },
      { type = "input", id = "mzone", page = 4, label = "Zone id", text = tostring(last and last.zone or game.zone() or ""),
        max = 5 },
      { type = "input", id = "mevent", page = 4, label = "Event id", text = tostring(last and last.event or ""), max = 6 },
      { type = "input", id = "mparams", page = 4, label = "Parameters (up to 8, then the text table)", text = "",
        max = 120 },
      { type = "buttons", id = "mplay", page = 4, items = { "Play" } },
      { type = "input", id = "find", label = "Narrow the list (just type)", text = "", max = 40, filter = true },
      { type = "text", id = "status", text = last and ("Last: " .. (last.name or "")) or "" },
      { type = "buttons", id = "act", items = { "Play again", "Skip scene", "Stop" } },
    },
  })
  built = true
end

local function numbers(text)
  local out = {}
  for word in text:gmatch("%S+") do
    local n = tonumber(word)
    if not n then return nil, word end
    out[#out + 1] = math.floor(n)
  end
  return out
end

-- Where the catalogue has the NPC that starts this event standing, if it lists the event with one.
local function place(zone, event)
  local c = catalogue()
  for _, s in ipairs(c and c.by_zone[zone] or {}) do
    if s.event == event and s.pos then return s.pos, s.label end
  end
end

-- A playable from a zone, an event and the words after them (up to 8 parameters, then the text table).
local function typed(zone, event, words)
  local z, e = tonumber(zone), tonumber(event)
  local rest, bad = numbers(words or "")
  if not z or not e or not rest or #rest > 9 then
    return nil, bad and ("not a number: " .. bad) or "a zone id, an event id, then up to 8 parameters and the text table"
  end
  local p = { zone = math.floor(z), event = math.floor(e), params = {}, text_table = rest[9] }
  for i = 1, math.min(#rest, 8) do p.params[i] = rest[i] end
  local label
  p.pos, label = place(p.zone, p.event)
  p.name = ("%s %d: %s"):format(zone_name(p.zone), p.event, label and label ~= "" and label or "(typed)")
  return p
end

local function again()
  local last = storage.account.cs_last
  if not last then
    say("nothing played yet")
    return
  end
  last.params = last.params or {}
  last.pos = last.pos or place(last.zone, last.event) -- one kept before the catalogue had places
  play({ last })
end

local function activate(tab, row)
  local n = nav[tab]
  if not row then return end
  local depth = #n.path + 1
  if row.kind == "scene" then
    play({ row.play })
  elseif row.kind == "all" then
    play(row.scenes, row.title)
  elseif row.kind == "back" then
    n.path[#n.path], n.at[depth], n.find = nil, nil, ""
    refresh()
  else
    local target = tab
    if tab == 3 then -- a search result opens on its own page
      target = row.kind == "zone" and 2 or 1
      nav.tab = target
      n = nav[target]
      n.path, n.at = {}, { 1 }
      if row.kind == "entry" then n.path[1], n.at[2] = row.line, 1 end
      ui.update(WIN, "tabs", { at = target })
    end
    n.path[#n.path + 1] = row.zone or row.entry or row.line
    n.at[#n.path + 1], n.find = 1, ""
    refresh()
  end
end

ui.on(WIN, function(_, e)
  local tab = nav.tab
  if e.kind == "set" and e.id == "tabs" then
    nav.tab = e.index
    refresh()
  elseif e.kind == "select" and tab <= 3 and e.id == LISTS[tab] then
    nav[tab].at[#nav[tab].path + 1] = e.index
    activate(tab, shown[tab][e.index])
  elseif e.kind == "edit" and e.id == "find" and tab <= 3 then
    nav[tab].find = e.text
    nav[tab].at[#nav[tab].path + 1] = 1
    refresh()
  elseif e.kind == "press" and e.id == "mplay" then
    local p, why = typed(ui.get(WIN, "mzone").text, ui.get(WIN, "mevent").text, ui.get(WIN, "mparams").text)
    if p then play({ p }) else ui.update(WIN, "status", { text = why }) end
  elseif e.kind == "press" and e.id == "act" then
    if e.index == 1 then again() elseif e.index == 2 then skip() else stop() end
  end
end)

--------------------------------------------------------------------------------------------------------------------
-- //cs
--------------------------------------------------------------------------------------------------------------------

local function usage()
  for _, line in ipairs(commands.usage("cs")) do chat.add(line) end
end

commands.register("cs", function(cmd, ...)
  local words = { ... }
  if not cmd then
    if ui.is_open(WIN) then
      ui.close(WIN)
    else
      build()
      refresh()
      ui.open(WIN)
    end
  elseif cmd == "play" then
    local p, why = typed(words[1], words[2], table.concat(words, " ", 3))
    if p then play({ p }) else say("//cs play <zone> <event> [parameters...]: " .. why) end
  elseif cmd == "again" then
    again()
  elseif cmd == "skip" then
    skip()
  elseif cmd == "stop" then
    stop()
  elseif cmd == "speed" then
    local n = tonumber(words[1])
    if n and n >= 1 and n <= 4 then
      client.set_option("cutscene_speed", n)
      say(("events play at %sx"):format(tostring(n)))
    else
      say("//cs speed <1-4>")
    end
  elseif cmd == "auto" then
    auto_set(words[1])
  elseif cmd == "weather" and words[1] then
    gm("!setweather " .. words[1])
  elseif cmd == "time" and tonumber(words[1]) then
    gm("!addtime " .. math.floor(tonumber(words[1])))
  else
    usage()
  end
end)
