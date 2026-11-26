-- Screenshotter: a screenshot of the full game window as drawn (the world, the game's windows, the HUD and every
-- mod's panels), saved under the game's screenshots folder as screenshotter/<date time>.png.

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
