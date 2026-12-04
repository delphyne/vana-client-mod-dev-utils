-- The cutscene browser: plays any event on a private server (LandSandBoat) with its GM commands, from a list.
--
--   //cs                       opens or closes the browser: the scenes by mission and quest line, by zone, by search,
--                              or a zone and event id typed in
--   //cs play <zone> <event> [parameters...]    plays one event (up to 8 parameters, then the text table), from
--                              in front of its NPC when the catalogue lists the event with one
--   //cs again                 plays the last one again
--   //cs skip                  ends the event that is running (!release), then zones in again where we stand,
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
local OWN_MAX = 6 -- events of the server's own ended in a row before giving up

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

-- The list's columns on each page: a table whose shape follows what the page lists. A row's cells are in the
-- page's column order; `width` 0 shares out what the fixed columns leave.
local function col(title, width, right)
  return { title = title, width = width or 0, align = right and "right" or nil }
end
local VIEWS = {
  lines = { col("Storyline"), col("Missions", 70, true) },
  line = { col("Mission or quest"), col("Scenes", 70, true) },
  entry = { col("Zone", 150), col("Event", 55, true), col("Scene"), col("Starts with", 140) },
  zones = { col("Zone"), col("Id", 45, true), col("Scenes", 65, true) },
  zone = { col("Event", 55, true), col("Scene"), col("Starts with", 120), col("From", 170) },
  search = { col("Where", 170), col("Event", 55, true), col("What") },
  askzone = { col("Zone"), col("Id", 45, true) },
  askway = { col("Which way"), col("Scenes", 70, true) },
  askoption = { col("Option"), col("Parameters", 110) },
}

-- A row of the list: what it is, its cells, and `text`, the cells as one line (what typing narrows by).
local function row_of(kind, cells, more)
  local r = more or {}
  r.kind, r.cells, r.text = kind, cells, table.concat(cells, "  ")
  return r
end

local function back_row() return row_of("back", { "< Back" }) end

-- One playable thing: a scene with one of its variants' parameters, in `zone` when the scene plays in several
-- (scene.zones) and one was chosen.
local function playable(scene, variant, zone)
  local p = { zone = zone or scene.zone, event = scene.event, params = variant.params,
    text_table = variant.text_table, pos = scene.pos }
  p.name = ("%s %d: %s"):format(zone_name(p.zone), scene.event, scene.label ~= "" and scene.label or "(no label)")
  return p
end

-- What a variant starts the event with, for its own column: the parameters, the call's own text where a
-- parameter is not a number, and the variant's note.
local function starts_with(variant)
  local parts = {}
  if #variant.params > 0 then parts[#parts + 1] = "[" .. table.concat(variant.params, ", ") .. "]" end
  if variant.args then parts[#parts + 1] = "(" .. clip(variant.args, 30) .. ")" end
  if variant.label then parts[#parts + 1] = clip(variant.label, 40) end
  return table.concat(parts, " ")
end

-- A scene with something to choose before it plays: the zone, when it plays in several, or which of its options
-- (scene.ask: its variants are choices, not just the ways the scripts happen to start it).
local function asks(scene)
  return scene.either ~= nil or scene.zones ~= nil or (scene.ask and #scene.variants > 1)
end

-- A scene's rows on the page `view` ("entry", "zone" or "search"): one for each variant; or, for a scene with
-- something to choose, one row that opens the questions (ask_rows).
local function scene_rows(rows, scene, view, source)
  if scene.either and view == "search" then -- found by what plays: each way's own scenes
    for _, way in ipairs(scene.either) do
      for _, s in ipairs(way.scenes) do scene_rows(rows, s, view, source) end
    end
    return
  end
  local label = scene.label ~= "" and scene.label or "(no label)"
  local what = clip(label, view == "search" and 70 or 46) -- what its column holds; the whole of it is the row's tip
  local where = scene.zones and ("%d zones"):format(#scene.zones) or zone_name(scene.zone)
  local event = ("%d"):format(scene.event)
  if scene.either then where, event = ("%d ways"):format(#scene.either), "" end
  local function cells(starts)
    if view == "entry" then return { where, event, what, clip(starts, 24) } end
    if view == "zone" then return { event, what, clip(starts, 20), clip(source or "", 30) } end
    local tail = (starts ~= "" and ("  " .. starts) or "") .. (source and source ~= "" and ("  <" .. source .. ">") or "")
    return { where, event, what .. tail }
  end
  local function tip(starts)
    local under = {}
    if starts ~= "" then under[#under + 1] = "Starts with: " .. starts end
    if source and source ~= "" then under[#under + 1] = "From: " .. source end
    return { title = ("%s %s: %s"):format(where, event, label), text = table.concat(under, "\n") } -- named fields
  end
  if asks(scene) then
    rows[#rows + 1] = row_of("ask", cells("choose >"), { scene = scene, hover = tip("") })
    return
  end
  for _, v in ipairs(scene.variants) do
    local starts = starts_with(v)
    rows[#rows + 1] = row_of("scene", cells(starts), { play = playable(scene, v), hover = tip(starts) })
  end
end

-- The questions of a scene that asks, a page at a time: which zone, then which option. `ask` is the page's
-- place in the path, { ask = scene, zone = chosen or nil }.
local function ask_rows(ask)
  local scene, rows = ask.ask, { back_row() }
  if scene.either then -- which way, then that way's scenes as a mission's are listed
    if not ask.way then
      for _, way in ipairs(scene.either) do
        rows[#rows + 1] = row_of("askway", { way.label, ("%d"):format(#way.scenes) }, { ask = ask, way = way })
      end
      return rows, clip(scene.label, 60) .. ": which way?", "askway"
    end
    if #ask.way.scenes > 1 then
      rows[#rows + 1] = row_of("all", { ("> Play all %d in order"):format(#ask.way.scenes) },
        { entries = { { scenes = ask.way.scenes } }, title = ask.way.label })
    end
    for _, s in ipairs(ask.way.scenes) do scene_rows(rows, s, "entry") end
    return rows, ask.way.label, "entry"
  end
  local what = ("%d %s"):format(scene.event, clip(scene.label, 40))
  if scene.zones and not ask.zone then
    for _, zone in ipairs(scene.zones) do
      rows[#rows + 1] = row_of("askzone", { zone_name(zone), ("%d"):format(zone) }, { ask = ask, zone = zone })
    end
    return rows, what .. ": play it in which zone?", "askzone"
  end
  local zone = ask.zone or scene.zone
  for _, v in ipairs(scene.variants) do
    local params = #v.params > 0 and ("[" .. table.concat(v.params, ", ") .. "]") or ""
    rows[#rows + 1] = row_of("scene", { clip(v.label or "as it is", 90), params }, { play = playable(scene, v, zone) })
  end
  return rows, ("%s in %s: which option?"):format(what, zone_name(zone)), "askoption"
end

-- What "play all" queues, in order: a scene with nothing to choose as it plays, and one with something to choose
-- (an `either`, several zones, options) as a question to ask when the queue gets there ({ choose = scene }; `play`
-- asks and puts what was chosen in its place).
local function queue_item(scene)
  return asks(scene) and { choose = scene } or playable(scene, scene.variants[1])
end

local function queue_of(entries)
  local q = {}
  for _, e in ipairs(entries) do
    for _, s in ipairs(e.scenes) do q[#q + 1] = queue_item(s) end
  end
  return q
end

-- How many scenes a queue will play, counting an `either` as its first way's.
local function queue_size(q)
  local n = 0
  for _, item in ipairs(q) do n = n + (item.choose and item.choose.either and #item.choose.either[1].scenes or 1) end
  return n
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
  local function add(row, text)
    row.hay = (text or row.text):lower()
    index[#index + 1] = row
  end
  for _, z in ipairs(sorted_zones()) do
    add(row_of("zone", { "Zone", "", ("%s (%d scenes)"):format(z.name, #cat.by_zone[z.id]) }, { zone = z.id }), z.name)
  end
  for _, line in ipairs(cat.storylines) do
    for _, e in ipairs(line.entries) do
      add(row_of("entry", { clip(line.name, 34), "", e.name }, { line = line, entry = e }), e.name)
      local rows = {}
      for _, s in ipairs(e.scenes) do scene_rows(rows, s, "search", e.name) end
      for _, r in ipairs(rows) do add(r) end
    end
  end
  for _, z in ipairs(sorted_zones()) do
    local rows = {}
    for _, s in ipairs(cat.by_zone[z.id]) do
      if s.source == "" then scene_rows(rows, s, "search") end -- a storyline's scenes are in the index already
    end
    for _, r in ipairs(rows) do add(r) end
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

-- `run.own` is the event under way as the server named it, for ending one we did not ask for (dismiss).
events.on("event_start", function(id, zone, actor)
  run.started = id
  run.own = { id = id, zone = zone, actor = actor }
end)
events.on("event_end", function() run.own = nil end)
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
-- event's own area in place of the zone, hidden actors): a zone-in into the zone we are in, at the place we stand.
-- The retail client's event end does not put any of that back either; its zone-in does, and so does vana-client's
-- (one before the fix for "a zone change to the zone we are in keeps the event's area" keeps the event's area
-- here). The client says nothing when it kept the scene it had (no area to clear, so no load and no zone_change),
-- so that case is waited out. True when we are back.
local RELOAD_WAIT = 15 -- seconds for the zone to load again; without an event area up nothing loads
local function reload()
  local me, zone = game.player(), game.zone()
  local at = me and me.pos
  if not (at and zone) then return false end
  local zoned = run.zoned
  if not gm(("!pos %.3f %.3f %.3f %d"):format(at.x, at.y, at.z, zone)) then return false end
  wait_until(function() return run.zoned ~= zoned end, RELOAD_WAIT)
  if game.zone() ~= zone then return false end
  sleep(SETTLE)
  return true
end

-- Ends an event the server started by itself (a mission's zone-in cutscene, mostly) so that it never plays again:
-- the event-end packet the client sends when a scene finishes (c2s 0x05B, mode 0: the entity, the option, its
-- index, the mode, the zone, the event), which makes the server run the script's finish handler, where a scene is
-- marked as seen; then the server's own cancel, handed to the client (s2c 0x052 mode 2 with the event's id), which
-- ends the scene on screen. The handler does whatever the script says, not only mark it: it may move a mission on.
-- Needs the packets.write permission; false (and a line saying so, once) without it, and the scene then plays out.
local told_packets = false
local function dismiss(gen)
  local ev = run.own
  if not (ev and game.event()) then return false end
  local who = game.entity(ev.actor)
  local ok, err = pcall(function()
    packets.inject_out(0x05B, string.pack("<I4I4I2I2I2I2", ev.actor, 0, who and who.index or 0, 0, ev.zone, ev.id))
    packets.inject_in(0x052, string.pack("<I4", 2 | (ev.id << 8)))
  end)
  if not ok then
    if not told_packets then
      told_packets = true
      say(tostring(err))
      say("to end the server's own events at once: /lua grant mod-dev-utils packets.write")
    end
    return false
  end
  say(("the server's own event %d: ended, and marked as seen"):format(ev.id))
  wait_until(function() return run.gen ~= gen or not game.event() or (run.own and run.own.id ~= ev.id) end, 10)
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
    if game.event() then -- the zone's own zone-in event: end it and clear what it left, or let it play
      if dismiss(gen) then
        if not wait_idle(gen) then return false, "stopped" end
        if not reload() then return false, "the zone did not load again after the server's own event" end
      elseif not wait_idle(gen) then
        return false, "stopped"
      end
    end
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
  -- zone does, and game.event() is nil until then). The server keeps our !cs and starts it when that one ends. So:
  -- send, and when another event begins first, end it (dismiss). Ours then starts on whatever that one left on
  -- screen, so it is stopped too, the zone is loaded again and ours is asked for afresh; coming back into the zone
  -- may start the server's next one, which goes the same way. Without the permission to end it, wait for it and
  -- then for ours, and ask once more if ours never comes.
  local line = cs_line(p)
  for attempt = 1, OWN_MAX do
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
    local own = run.started
    if dismiss(gen) then
      if run.gen ~= gen then return false, "stopped" end
      sleep(1) -- ours, kept by the server, begins now
      if game.event() then
        if not gm("!release") then return false, "stopped" end
        wait_until(function() return run.gen ~= gen or not game.event() end, 10)
      end
      sleep(0.5)
      if run.gen ~= gen then return false, "stopped" end
      if not reload() then return false, "the zone did not load again after the server's own event" end
      if attempt == OWN_MAX then
        return false, ("the server keeps starting events of its own here (the last was %d)"):format(own)
      end
    else
      say(("the server's own event %d plays first"):format(own))
      run.started = nil
      wait_until(function() return run.gen ~= gen or not game.event() end)
      wait_until(function() return run.gen ~= gen or run.started or game.event() end, 5)
      if run.gen ~= gen then return false, "stopped" end
      if run.started or game.event() then break end -- ours, kept by the server
      if attempt >= 2 then return false, ("event %d did not begin after the server's own"):format(p.event) end
    end
  end
  if not wait_idle(gen) then return false, "stopped" end
  return true
end

local function remember(p)
  storage.account.cs_last = { zone = p.zone, event = p.event, params = p.params, text_table = p.text_table,
    pos = p.pos, name = p.name }
end

-- Asks the player to choose in mid-queue: a few short choices as buttons in the middle of the screen, more or
-- longer ones as a pop-up list at the pointer (the status line and the log say what is asked). The choice's number, or nil when the
-- player closed it or the queue was stopped; the queue then ends there.
local function ask(gen, question, labels)
  local answer, answered = nil, false
  local function got(k) answer, answered = k, true end
  status(question)
  say(question)
  local short = #labels <= 3
  for _, label in ipairs(labels) do short = short and #label <= 30 end -- a button holds a few words, not a line
  if short then ui.prompt(question, labels, got) else ui.menu(labels, got) end
  wait_until(function() return answered or run.gen ~= gen end)
  if run.gen ~= gen then return nil end
  if not answer then status("Stopped at the question: " .. question) end
  return answer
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
    local chosen, i = {}, 0 -- chosen: the way taken for each `choice` this queue has asked about
    while i < #scenes do
      i = i + 1
      -- A scene with something to choose: ask (the user, 2026-12-02: "instead of just picking the first, ask which
      -- to play", and the same for zones and options). An `either` is asked once for all the eithers of one
      -- decision and its way's scenes take its place; a zone is asked once for all the scenes of the same zones;
      -- a value the script works out once for all the scenes it starts with that value.
      while scenes[i].choose do
        local scene = scenes[i].choose
        if scene.either then
          local k = scene.choice and chosen[scene.choice]
          if not k then
            local labels = {}
            for n, w in ipairs(scene.either) do labels[n] = w.label end
            k = ask(gen, scene.label .. ": which way?", labels)
            if not k then return end
            if scene.choice then chosen[scene.choice] = k end
          end
          table.remove(scenes, i)
          for n, s in ipairs(scene.either[k].scenes) do table.insert(scenes, i + n - 1, queue_item(s)) end
        else
          local what = ("%d %s"):format(scene.event, clip(scene.label, 50))
          local zone, variant = scene.zone, scene.variants[1]
          if scene.zones then
            local key = "zones " .. table.concat(scene.zones, " ")
            if not chosen[key] then
              local labels = {}
              for n, z in ipairs(scene.zones) do labels[n] = zone_name(z) end
              chosen[key] = ask(gen, what .. ": play it in which zone?", labels)
              if not chosen[key] then return end
            end
            zone = scene.zones[chosen[key]]
          end
          if scene.asks then
            -- One question a value the script works out, kept by the script's own name for it: a queue asks
            -- "isLionGhost?" once and every later scene started with that value takes the answer (the user,
            -- 2026-12-02: "link the other redundant options, too -- like is lion a ghost?").
            local params = { table.unpack(scene.base) }
            for _, a in ipairs(scene.asks) do
              -- The same name with other numbers to choose from is another question (an event may read the
              -- value its own way), so the numbers are part of what is remembered.
              local nums = {}
              for n, v in ipairs(a.values) do nums[n] = v.value end
              table.sort(nums)
              local key = "value " .. a.name .. " " .. table.concat(nums, " ")
              if chosen[key] == nil then
                local labels = {}
                for n, v in ipairs(a.values) do labels[n] = clip(v.label, 60) end
                local k = ask(gen, ("%s: %s?"):format(what, a.name), labels)
                if not k then return end
                chosen[key] = a.values[k].value
              end
              params[a.index + 1] = chosen[key]
            end
            while #params > 0 and params[#params] == 0 do params[#params] = nil end
            variant = { params = params, text_table = variant.text_table }
          elseif scene.ask and #scene.variants > 1 then
            local labels = {}
            for n, v in ipairs(scene.variants) do labels[n] = clip(v.label or ("option %d"):format(n), 60) end
            local k = ask(gen, what .. ": which option?", labels)
            if not k then return end
            variant = scene.variants[k]
          end
          scenes[i] = playable(scene, variant, zone)
        end
      end
      local p = scenes[i]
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
    say("!release, then into the zone again to clear what the scene left")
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

-- The page a tab shows: its rows, the line over them, and which of VIEWS its columns are.
local function rows_for(tab)
  local n, rows, crumb, view = nav[tab], {}, TABS[tab], "lines"
  if not catalogue() then
    return {}, "No list of scenes: run `make catalogue` in the mod's folder, then /lua reload mod-dev-utils.", "lines"
  end
  local top = n.path[#n.path]
  if type(top) == "table" and top.ask then return ask_rows(top) end
  if tab == 1 then
    local line, entry = n.path[1], n.path[2]
    if entry then
      crumb, view = line.name .. " > " .. entry.name, "entry"
      rows[1] = back_row()
      local count = queue_size(queue_of({ entry }))
      if count > 1 then
        rows[2] = row_of("all", { ("> Play all %d in order"):format(count) }, { entries = { entry }, title = entry.name })
      end
      for _, s in ipairs(entry.scenes) do scene_rows(rows, s, "entry") end
    elseif line then
      crumb, view = line.name, "line"
      rows[1] = back_row()
      rows[2] = row_of("all", { "> Play the whole line in order", ("%d"):format(queue_size(queue_of(line.entries))) },
        { entries = line.entries, title = line.name })
      for _, e in ipairs(line.entries) do
        rows[#rows + 1] = row_of("entry", { e.name, ("%d"):format(#e.scenes) }, { line = line, entry = e })
      end
    else
      for _, l in ipairs(cat.storylines) do
        rows[#rows + 1] = row_of("line", { l.name, ("%d"):format(#l.entries) }, { line = l })
      end
    end
  elseif tab == 2 then
    local zone = n.path[1]
    if zone then
      crumb, view = ("%s (zone %d)"):format(zone_name(zone), zone), "zone"
      rows[1] = back_row()
      for _, s in ipairs(cat.by_zone[zone] or {}) do scene_rows(rows, s, "zone", s.source) end
    else
      view = "zones"
      for _, z in ipairs(sorted_zones()) do
        rows[#rows + 1] = row_of("zone", { z.name, ("%d"):format(z.id), ("%d"):format(#cat.by_zone[z.id]) }, { zone = z.id })
      end
    end
  else
    if #n.find < 2 then return {}, "Search: type two letters or more", "search" end
    local needle = n.find:lower()
    for _, r in ipairs(search_index()) do
      if r.hay:find(needle, 1, true) then
        rows[#rows + 1] = r
        if #rows == FOUND_MAX then break end
      end
    end
    return rows, ("Search: %s%d found"):format(#rows == FOUND_MAX and "the first " or "", #rows), "search"
  end
  return narrowed(rows, n.find), crumb, view
end

local function refresh()
  local tab = nav.tab
  if tab > 3 then
    ui.update(WIN, "crumb", { text = "A zone and an event id; the parameters are numbers with spaces between." })
    return
  end
  local n = nav[tab]
  local rows, crumb, view = rows_for(tab)
  shown[tab] = rows
  local cells = {}
  for i, r in ipairs(rows) do cells[i] = r.hover and { cells = r.cells, hover = r.hover } or r.cells end
  local at = math.max(1, math.min(n.at[#n.path + 1] or 1, #rows))
  ui.update(WIN, LISTS[tab], { columns = VIEWS[view], rows = cells, at = at }) -- each page has its own columns
  ui.update(WIN, "crumb", { text = crumb })
  ui.update(WIN, "find", { text = n.find })
end

local function build()
  if built then return end
  local last = storage.account.cs_last
  ui.window(WIN, {
    title = "Cutscenes",
    width = 640,
    help = "Enter on a row opens it or plays it. Typing narrows the list; / starts a command for the game. //cs skip ends a scene, //cs stop a queue.",
    elements = {
      { type = "tabs", id = "tabs", items = TABS, at = nav.tab },
      { type = "text", id = "crumb", text = "", dim = true },
      { type = "list", id = "l1", page = 1, rows = {}, columns = VIEWS.lines, height = ROWS },
      { type = "list", id = "l2", page = 2, rows = {}, columns = VIEWS.zones, height = ROWS },
      { type = "list", id = "l3", page = 3, rows = {}, columns = VIEWS.search, height = ROWS },
      { type = "input", id = "mzone", page = 4, label = "Zone id", text = tostring(last and last.zone or game.zone() or ""),
        max = 5 },
      { type = "input", id = "mevent", page = 4, label = "Event id", text = tostring(last and last.event or ""), max = 6 },
      { type = "input", id = "mparams", page = 4, label = "Parameters (up to 8, then the text table)", text = "",
        max = 120 },
      { type = "buttons", id = "mplay", page = 4, items = { "Play" } },
      -- A `filter` line takes every typed character while the window has the focus; a "/" is handed on to the
      -- game's chat line (the window's handler, below).
      { type = "input", id = "find", label = "Narrow the list (just type; / is for the game)", text = "", max = 40, filter = true },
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

-- The text table the catalogue's scripts start this event with, when every start it lists names the same one.
-- Such an event is in a shared file, not the zone's own (Aht Urhgan Whitegate's mission scenes, table 0), and
-- started without its table the client finds nothing to play.
local function table_of(zone, event)
  local c = catalogue()
  local found
  for _, s in ipairs(c and c.by_zone[zone] or {}) do
    if s.event == event then
      for _, v in ipairs(s.variants or {}) do
        if v.text_table == nil or (found ~= nil and found ~= v.text_table) then return nil end
        found = v.text_table
      end
    end
  end
  return found
end

-- A playable from a zone, an event and the words after them (up to 8 parameters, then the text table). With no
-- table typed the catalogue's is used.
local function typed(zone, event, words)
  local z, e = tonumber(zone), tonumber(event)
  local rest, bad = numbers(words or "")
  if not z or not e or not rest or #rest > 9 then
    return nil, bad and ("not a number: " .. bad) or "a zone id, an event id, then up to 8 parameters and the text table"
  end
  local p = { zone = math.floor(z), event = math.floor(e), params = {}, text_table = rest[9] }
  for i = 1, math.min(#rest, 8) do p.params[i] = rest[i] end
  if p.text_table == nil then p.text_table = table_of(p.zone, p.event) end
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
    play(queue_of(row.entries), row.title) -- made now: a scene of several zones plays in the one we are in
  elseif row.kind == "askway" then -- the way is chosen: its only scene plays (or asks), several are listed
    local way = row.way
    if #way.scenes == 1 and not asks(way.scenes[1]) then
      play({ playable(way.scenes[1], way.scenes[1].variants[1]) })
    elseif #way.scenes == 1 then
      n.path[#n.path + 1] = { ask = way.scenes[1] }
      n.at[#n.path + 1], n.find = 1, ""
      refresh()
    else
      row.ask.way = way
      n.at[depth], n.find = 1, ""
      refresh()
    end
  elseif row.kind == "askzone" then -- the zone is chosen: play, or go on to the options
    local scene = row.ask.ask
    if scene.ask and #scene.variants > 1 then
      row.ask.zone = row.zone
      n.at[depth], n.find = 1, ""
      refresh()
    else
      play({ playable(scene, scene.variants[1], row.zone) })
    end
  elseif row.kind == "back" then
    local top = n.path[#n.path]
    if type(top) == "table" and top.ask and top.way then
      top.way, n.at[depth], n.find = nil, 1, "" -- from a way's scenes back to the ways
    elseif type(top) == "table" and top.ask and top.zone and top.ask.zones then
      top.zone, n.at[depth], n.find = nil, 1, "" -- from the options back to the zones
    else
      n.path[#n.path], n.at[depth], n.find = nil, nil, ""
    end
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
    n.path[#n.path + 1] = row.kind == "ask" and { ask = row.scene } or row.zone or row.entry or row.line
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
  elseif e.kind == "edit" and e.id == "find" and tab <= 3 and e.text:find("/", 1, true) then
    -- "/" is never part of a search: it starts a command for the game (the user, 2026-12-02: "/ always goes to the
    -- game"). The filter line would swallow it and what follows, so take it back out, let go of the keys (the
    -- window stays up: a click on it takes them again) and open the chat line with the slash in it.
    ui.update(WIN, "find", { text = nav[tab].find })
    ui.close(WIN)
    ui.show(WIN)
    chat.set_line("/")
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
