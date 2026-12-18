-- Mod Dev Utils: small tools for writing vana-client mods.
--
--   /ss, //screenshot (and the Screenshot key): a screenshot of the full game window as drawn (the world, the game's
--     windows, the HUD and every mod's panels), saved under the game's screenshots folder as
--     screenshotter/<date time>.png. The mod was called Screenshotter; the folder and the message keep that name.
--   /showfps: shows or hides the frames drawn a second, in the upper left corner.
--   /evlog: turns the event log on or off: each event's (cutscene's, NPC talk's) start and end, its message pages
--     and menus, the zone dialogue lines and the zone changes, in the chat log and in vana-client.log.
--     /evlog <note> prints the note as a mark there instead.
--   //cs: the cutscene browser, for a private server (cutscenes.lua).
--   /audiotest: checks for the mods' sound handles (audiotest.lua).
--   /claude <text>: a line, screenshots and the game's state to the Claude session that launched the game, and its
--     replies in the chat log (claude.lua).

--------------------------------------------------------------------------------------------------------------------
-- Screenshots
--------------------------------------------------------------------------------------------------------------------

local function shoot()
  local name = client.screenshot("screenshotter/" .. os.date("%Y-%m-%d %H.%M.%S"))
  chat.add("Screenshotter: " .. name)
end

local bound
local function bind()
  if bound then binds.unset(bound) end
  bound = nil
  local key = settings.get("key")
  if key and key ~= "" then
    local ok, err = pcall(binds.set, key, shoot)
    if ok then bound = key else chat.add("Screenshotter: " .. tostring(err)) end
  end
end

-- //screenshot, and its short form /ss (a mod's command answers to // and /).
commands.register("screenshot", shoot)
commands.register("ss", shoot)
events.on("settings_changed", function(k) if k == "key" then bind() end end)
bind()

--------------------------------------------------------------------------------------------------------------------
-- /showfps: the frames counted over half a second, so the number is steady (1 / dt jumps from frame to frame). The
-- frame event passes dt, the seconds since the frame before. Off when the mod loads.
--------------------------------------------------------------------------------------------------------------------

local FPS_ID = "fps"
local FPS_EVERY = 0.5
local fps = { on = false, frames = 0, elapsed = 0, shown = nil }

-- Draws the number, or "..." until the first half second is counted. The place is 8 UI units in from the corner.
local function draw_fps(value)
  local text = value and ("%d FPS"):format(math.floor(value + 0.5)) or "... FPS"
  if text == fps.shown then return end
  fps.shown = text
  local k = hud.screen().ui_scale
  hud.text(FPS_ID, { x = 8 * k, y = 8 * k, text = text, colour = { 255, 255, 255, 255 }, bg = { 0, 0, 0, 150 },
    layer = 100 })
end

events.on("frame", function(dt)
  if not fps.on then return end
  fps.frames, fps.elapsed = fps.frames + 1, fps.elapsed + dt
  if fps.elapsed >= FPS_EVERY then
    draw_fps(fps.frames / fps.elapsed)
    fps.frames, fps.elapsed = 0, 0
  end
end)

commands.register("showfps", function()
  fps.on = not fps.on
  fps.frames, fps.elapsed, fps.shown = 0, 0, nil
  if fps.on then draw_fps(nil) else hud.remove(FPS_ID) end
end)

--------------------------------------------------------------------------------------------------------------------
-- /evlog: what an event (a cutscene or an NPC talk) does, as a mod sees it. For writing mods that follow events and
-- for checking the client's event_start / event_end. Off when the mod loads.
--
-- event_start and event_end come from the client (it must have them: a client without them prints the pages and
-- menus only). The pages and menus have no event of their own, so game.event() is read every frame while the log is
-- on and a line is printed when what it shows changes.
--------------------------------------------------------------------------------------------------------------------

local evlog = { on = false, page = nil, open = 0, menu = nil }

-- Every line goes to the chat log and to vana-client.log (search it for "evlog").
local function evsay(line)
  chat.add("evlog: " .. line)
  log.info("evlog: " .. line)
end

-- "17830030 (Arciela)", or the id alone for an entity that is not in range.
local function who(id)
  local e = id and game.entity(id)
  return e and e.name and ("%d (%s)"):format(id, e.name) or tostring(id)
end

events.on("event_start", function(id, zone, actor)
  if not evlog.on then return end
  evsay(("start  id %d (0x%x) zone %d actor %s; game.event %s"):format(id, id, zone, who(actor),
    game.event() and "set" or "nil"))
end)

events.on("event_end", function(id, zone, cancelled)
  if not evlog.on then return end
  evsay(("end    id %d (0x%x) zone %d %s; game.event %s"):format(id, id, zone,
    cancelled and "cancelled" or "ran to its end", game.event() and "set" or "nil"))
end)

events.on("zone_text", function(id, actor, plain, packet)
  if not evlog.on then return end
  evsay(("zone text %d about %s, packet 0x%03x%s"):format(id, who(actor), packet, plain and ", plain" or ""))
end)

events.on("zone_change", function(zone, previous)
  if not evlog.on then return end
  evsay(("zone change %s -> %d"):format(tostring(previous), zone))
end)

-- A page is new when its text or actor differs from the last one printed, or when its time on screen went back (the
-- same text shown twice in a row). The same for a menu by its question and options.
events.on("frame", function()
  if not evlog.on then return end
  local ev = game.event()
  local text, menu = ev and ev.text, ev and ev.menu
  if text then
    local page = tostring(text.actor) .. "\n" .. table.concat(text.lines, "\n")
    if page ~= evlog.page or text.open < evlog.open then
      evsay(("page   actor %s%s: %s"):format(who(text.actor), text.waiting and ", waits for a key" or "",
        table.concat(text.lines, " | ")))
    end
    evlog.page, evlog.open = page, text.open
  else
    evlog.page, evlog.open = nil, 0
  end
  if menu then
    local shown = menu.question .. "\n" .. table.concat(menu.options, "\n")
    if shown ~= evlog.menu then
      evsay(("menu   %s: %s"):format(menu.question, table.concat(menu.options, " | ")))
    end
    evlog.menu = shown
  else
    evlog.menu = nil
  end
end)

-- /evlog turns the log on or off; /evlog <note> prints the note as a mark and leaves the log as it is (on or off),
-- to say in the log what was being tried.
commands.register("evlog", function(...)
  local note = table.concat({ ... }, " ")
  if note ~= "" then
    evsay("mark " .. note)
    return
  end
  evlog.on = not evlog.on
  evlog.page, evlog.open, evlog.menu = nil, 0, nil
  evsay(evlog.on and ("on; game.event " .. (game.event() and "set" or "nil")) or "off")
end)

--------------------------------------------------------------------------------------------------------------------
-- //cs: the cutscene browser (cutscenes.lua)
--------------------------------------------------------------------------------------------------------------------

require("cutscenes")
require("audiotest")
require("claude")
