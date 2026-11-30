-- Mod Dev Utils: small tools for writing vana-client mods.
--
--   /ss, //screenshot (and the Screenshot key): a screenshot of the full game window as drawn (the world, the game's
--     windows, the HUD and every mod's panels), saved under the game's screenshots folder as
--     screenshotter/<date time>.png. The mod was called Screenshotter; the folder and the message keep that name.
--   /showfps: shows or hides the frames drawn a second, in the upper left corner.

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
