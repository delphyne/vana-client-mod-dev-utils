--------------------------------------------------------------------------------------------------------------------
-- /spritetest: in-game checks for hud.image's game sprites and hud.sprite_info (vana-client PR #439: the sprite's
-- size and origin, and the one-texel border round each baked cell). Each step draws on the HUD, says what to look
-- for, and prints the numbers it can check itself as PASS / FAIL. /spritetest alone lists the steps; /spritetest
-- clear removes everything it drew. Every line goes to the chat log and to the client's log (search "spritetest").
-- Run each drawing step in the classic and in the modern interface.
--------------------------------------------------------------------------------------------------------------------

local KEYTOPS = "menu    keytops3"
local drawn = {}   -- ids of the elements a step made

local function say(line)
  chat.add("spritetest: " .. line)
  log.info("spritetest: " .. line)
end

local function put(kind, id, spec)
  id = "st_" .. id
  hud[kind](id, spec)
  drawn[#drawn + 1] = id
  return id
end

local function clear()
  for _, id in ipairs(drawn) do pcall(hud.remove, id) end
  drawn = {}
  pcall(hud.opacity, "spritetest", nil)
end

-- A cross of 1-pixel lines through (x, y), `r` long each way.
local function cross(id, x, y, r, colour)
  put("rect", id .. "_h", { x = x - r, y = y, w = 2 * r + 1, h = 1, colour = colour, layer = 30 })
  put("rect", id .. "_v", { x = x, y = y - r, w = 1, h = 2 * r + 1, colour = colour, layer = 30 })
end

local function label(id, x, y, text)
  put("text", id, { x = x, y = y, text = text, size = 0.8, colour = { 255, 255, 255 }, layer = 31,
    outline = { 0, 0, 0 } })
end

-- The map's markers, by keytops3 index, with what the game files give (the bake's bounds from the origin).
local MARKERS = {
  { 516, "home", 16, 16, 0, -2 }, { 517, "guide", 12, 12, 2, 2 }, { 522, "waypoint", 11, 11, 2, 1 },
  { 523, "maw", 18, 18, 0, -3 }, { 524, "beginner", 12, 12, 2, 0 }, { 525, "up", 8, 14, 4, -1 },
  { 526, "down", 8, 14, 4, -1 },
}

local steps = {}

-- The numbers alone: hud.sprite_info against the game files' values, nil for what is not there.
function steps.info()
  clear()
  local fails = 0
  for _, m in ipairs(MARKERS) do
    local s = hud.sprite_info(KEYTOPS, m[1])
    local got = s and ("{w %g, h %g, x %g, y %g}"):format(s.w, s.h, s.x, s.y) or "nil"
    local want = ("{w %g, h %g, x %g, y %g}"):format(m[3], m[4], m[5], m[6])
    local ok = got == want
    if not ok then fails = fails + 1 end
    say(("info: %d %s: %s, expect %s: %s"):format(m[1], m[2], got, want, ok and "PASS" or "FAIL"))
  end
  for _, c in ipairs({ { KEYTOPS, 100000 }, { KEYTOPS, -1 }, { "menu    nosuchlib", 0 } }) do
    local s = hud.sprite_info(c[1], c[2])
    if s ~= nil then fails = fails + 1 end
    say(("info: %q %d: %s, expect nil: %s"):format(c[1], c[2], s and "a table" or "nil", s == nil and "PASS" or "FAIL"))
  end
  local padded = hud.sprite_info("MENU    Keytops3", 525)
  local ok = padded ~= nil and padded.w == 8 and padded.h == 14
  if not ok then fails = fails + 1 end
  say("info: \"MENU    Keytops3\" 525 (another case): " .. (ok and "PASS" or "FAIL"))
  local w0 = hud.sprite_info("menu    win00", 0)
  say(("info: win00 0 in your window style now: %s (no fixed value: compare with /spritetest style after a"
    .. " change)"):format(w0 and ("{w %g, h %g, x %g, y %g}"):format(w0.w, w0.h, w0.x, w0.y) or "nil"))
  say(("info: %d check(s) failed"):format(fails))
end

-- Each marker at 1x and at k, its origin on a red cross, its bounds in a faint box from hud.sprite_info.
function steps.markers(k)
  clear()
  k = math.max(1, math.min(12, tonumber(k) or 4))
  say(("markers: the map's seven markers at 1x (top row) and at %gx (bottom row). Each red cross is where the"
    .. " sprite's origin is put; the grey box is its bounds from hud.sprite_info."):format(k))
  say("markers: expect each marker whole (not a strip or a sliver) and inside its box; up and down (525, 526)"
    .. " taller than wide, not squashed square; the home crystal (516) reaching 2 sprite pixels above its cross,"
    .. " the maw (523) 3; guide (517) and beginner (524) to the right of and below theirs.")
  local sw = hud.screen().width
  local gap = 22 * k + 30
  local x0 = math.floor(sw / 2 - gap * #MARKERS / 2)
  for i, m in ipairs(MARKERS) do
    local s = hud.sprite_info(KEYTOPS, m[1])
    if not s then
      say(("markers: %d %s: no sprite_info"):format(m[1], m[2]))
    else
      for row, scale in ipairs({ 1, k }) do
        local ox, oy = x0 + (i - 1) * gap, row == 1 and 220 or 300
        local id = ("m%d_%d"):format(m[1], row)
        local bx, by = ox + s.x * scale, oy + s.y * scale
        put("rect", id .. "_box", { x = bx, y = by, w = s.w * scale, h = s.h * scale, colour = { 128, 128, 128, 70 },
          layer = 28 })
        put("image", id, { game = KEYTOPS, index = m[1], x = bx, y = by, w = s.w * scale, h = s.h * scale,
          layer = 29, window = "spritetest" })
        cross(id .. "_x", ox, oy, 4 + scale, { 255, 40, 40, 220 })
        if row == 2 then label(id .. "_t", ox - 10, oy + 20 * scale / 2 + 12, ("%d %s"):format(m[1], m[2])) end
      end
    end
  end
end

-- A button sprite and the home crystal blown up, for the cells' edges (the one-texel border).
function steps.edge(k)
  clear()
  k = math.max(2, math.min(16, tonumber(k) or 8))
  say(("edge: keytops3 501 (a captioned button: two frame cells side by side, cut from different places of their"
    .. " texture) and 516 (the crystal) at %gx."):format(k))
  say("edge: look at the button's seam (about 48 sprite pixels from its left, the join of its two frame pieces)"
    .. " and its top and bottom edges: no hairline of another colour along them (that was the far side of the"
    .. " cell bleeding in). The edges should soften the way a scaled game window's do, not show a line.")
  say("edge: the crystal's outline should be clean all round, with no faint copy of its opposite side on any edge."
    .. " Compare the classic and the modern interface: they should look the same at the edges.")
  local sw = hud.screen().width
  local b = hud.sprite_info(KEYTOPS, 501)
  local c = hud.sprite_info(KEYTOPS, 516)
  if not (b and c) then
    say("edge: no sprite_info for 501 or 516")
    return
  end
  local bw = b.w * k
  local x = math.floor(sw / 2 - (bw + c.w * k + 40) / 2)
  put("rect", "edge_bg", { x = x - 20, y = 380, w = bw + c.w * k + 80, h = math.max(b.h, c.h) * k + 40,
    colour = { 230, 230, 230, 255 }, layer = 27 })
  put("image", "edge_btn", { game = KEYTOPS, index = 501, x = x, y = 400, w = bw, h = b.h * k, layer = 29 })
  put("image", "edge_crystal", { game = KEYTOPS, index = 516, x = x + bw + 40, y = 400, w = c.w * k, h = c.h * k,
    layer = 29 })
  -- A tick under the seam.
  put("rect", "edge_seam", { x = x + 48 * k, y = 400 + b.h * k + 4, w = 1, h = 12, colour = { 255, 40, 40 },
    layer = 30 })
  say("edge: they sit on a light panel so a dark line shows; for a light line, look at the ones in /spritetest"
    .. " markers " .. k .. ", which sit over the game.")
end

-- A fade in both interfaces: the tint's alpha from 255 to 0 over 4 s, then the window's opacity at 0.5.
function steps.fade()
  clear()
  say("fade: the crystal and the button at 4x fade from whole to nothing over 4 s, then come back at half the"
    .. " window opacity. Expect: every piece fades together and evenly (no piece staying solid and then vanishing,"
    .. " none turning black), the same in the classic and the modern interface.")
  local sw = hud.screen().width
  local x = math.floor(sw / 2 - 250)
  put("image", "fade_crystal", { game = KEYTOPS, index = 516, x = x, y = 520, w = 64, h = 64, layer = 29,
    window = "spritetest" })
  put("image", "fade_btn", { game = KEYTOPS, index = 501, x = x + 100, y = 530, w = 352, h = 60, layer = 29,
    window = "spritetest" })
  for i = 0, 40 do
    local a = math.floor(255 * (1 - i / 40) + 0.5)
    hud.set("st_fade_crystal", { colour = { 255, 255, 255, a } })
    hud.set("st_fade_btn", { colour = { 255, 255, 255, a } })
    sleep(0.1)
  end
  hud.set("st_fade_crystal", { colour = { 255, 255, 255, 255 } })
  hud.set("st_fade_btn", { colour = { 255, 255, 255, 255 } })
  hud.opacity("spritetest", 0.5)
  say("fade: now at window opacity 0.5. /spritetest clear when done.")
end

-- The window style's pieces and their size now; run again after changing the window style in Config.
function steps.style()
  clear()
  local s = hud.sprite_info("menu    win00", 0)
  say(("style: win00 0 is %s in your window style now."):format(s and ("{w %g, h %g, x %g, y %g}"):format(s.w, s.h,
    s.x, s.y) or "nil"))
  say("style: win00 0..9 are drawn below at 2x, unsized (so each takes its size in the current style). Change the"
    .. " window style (Config, window style 1..8), then run /spritetest style again: expect the pieces in the new"
    .. " style's colours, each at that style's size, and the printed size to follow it if the style's differs.")
  local x = 200
  for i = 0, 9 do
    local p = hud.sprite_info("menu    win00", i)
    if p then
      put("image", "win" .. i, { game = "menu    win00", index = i, x = x, y = 640, w = p.w * 2, h = p.h * 2,
        layer = 29 })
      label("win" .. i .. "_t", x, 625, tostring(i))
      x = x + p.w * 2 + 12
    end
  end
end

-- A bind's function has the game's UI data (hud.md said it raised there; it never did).
function steps.where()
  clear()
  say("where: binding ctrl+f11 to draw the crystal through hud.sprite_info. Press ctrl+f11: expect 'bind: PASS'"
    .. " and the crystal at the top left (a bind's function has the game's UI data). /spritetest clear unbinds.")
  binds.set("^f11", function()
    local ok, s = pcall(hud.sprite_info, KEYTOPS, 516)
    say(("where: bind: %s"):format(ok and s and "PASS" or ("FAIL: " .. tostring(s))))
    if ok and s then put("image", "where", { game = KEYTOPS, index = 516, x = 40, y = 120, w = 32, h = 32 }) end
  end)
end

local HELP = {
  "/spritetest info          hud.sprite_info's numbers for the map's markers, checked (PASS / FAIL)",
  "/spritetest markers [k]   the seven markers at 1x and kx (4), each on its origin cross, in its bounds box",
  "/spritetest edge [k]      a button and the crystal at kx (8), for the cells' edges",
  "/spritetest fade          a tint fade to nothing, then window opacity 0.5",
  "/spritetest style         the window style's pieces; again after changing the style",
  "/spritetest where         a bind (ctrl+f11) that reads a game sprite",
  "/spritetest clear         remove what it drew (and the bind)",
}

commands.register("spritetest", function(name, ...)
  name = name and name:lower()
  if name == "clear" then
    clear()
    pcall(binds.unset, "^f11")
    say("cleared")
    return
  end
  local f = name and steps[name]
  if not f then
    for _, line in ipairs(HELP) do say(line) end
    return
  end
  f(...)
end)
