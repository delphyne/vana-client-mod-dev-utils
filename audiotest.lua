--------------------------------------------------------------------------------------------------------------------
-- /audiotest: in-game checks for the mods' sound handles (audio.play, audio.playing, audio.stop, audio.volume and
-- the sound_end event; vana-client PR #440). Each step plays tones from sounds/audiotest/ (make audiotest-sounds),
-- says what it expects, and reports how each of its sounds ended, with the time it played. /audiotest alone lists
-- the steps. Every line goes to the chat log and to the client's log (search it for "audiotest").
--------------------------------------------------------------------------------------------------------------------

local DIR = "sounds/audiotest/"
local mine = {}    -- handle -> { step, label, t0, quiet, after }
local tally = {}   -- step -> { finished = n, taken = n, ... }

local function say(line)
  chat.add("audiotest: " .. line)
  log.info("audiotest: " .. line)
end

-- Plays one tone for a step; the handle, or nil (and a line saying why) when it cannot.
local function play(step, label, file, volume, opts)
  local ok, h = pcall(audio.play, DIR .. file .. ".wav", volume)
  if not ok then
    say(("%s: %s could not play: %s (make audiotest-sounds in mod-dev-utils?)"):format(step, file, tostring(h)))
    return nil
  end
  opts = opts or {}
  mine[h] = { step = step, label = label, t0 = clock(), quiet = opts.quiet, after = opts.after }
  return h
end

-- The step's sounds that have not ended yet.
local function live(step)
  local n = 0
  for _, s in pairs(mine) do
    if step == nil or s.step == step then n = n + 1 end
  end
  return n
end

local function counts(step)
  local r, parts = tally[step] or {}, {}
  for _, how in ipairs({ "finished", "stopped", "taken", "failed" }) do
    if r[how] then parts[#parts + 1] = how .. " " .. r[how] end
  end
  for how, n in pairs(r) do
    if how ~= "finished" and how ~= "stopped" and how ~= "taken" and how ~= "failed" then
      parts[#parts + 1] = how .. " " .. n
    end
  end
  return #parts > 0 and table.concat(parts, ", ") or "none ended yet"
end

events.on("sound_end", function(h, how)
  local s = mine[h]
  if not s then return end
  mine[h] = nil
  local r = tally[s.step] or {}
  tally[s.step] = r
  r[how] = (r[how] or 0) + 1
  if not s.quiet then
    say(("%s: %s ended %s after %.1f s"):format(s.step, s.label, how, clock() - s.t0))
  end
  if s.after then s.after(how) end
end)

local function begin(step)
  tally[step] = {}
end

--------------------------------------------------------------------------------------------------------------------
-- The steps.
--------------------------------------------------------------------------------------------------------------------

local steps = {}

-- A 2 s tone that runs out. Also the step for Sound Effect Channels = 1.
function steps.one()
  begin("one")
  say("one: a 2 s tone. Expect: heard for 2 s, then 'ended finished after 2.0 s' and playing false.")
  say("one: with Sound Effect Channels at 1 in a zone with an ambient sound, expect the same (before the fix it"
    .. " ended at once, unheard).")
  local h = play("one", "the tone", "tone2")
  if not h then return end
  say(("one: audio.playing right after the call: %s (expect true)"):format(tostring(audio.playing(h))))
  sleep(3)
  say(("one: audio.playing after 3 s: %s (expect false)"):format(tostring(audio.playing(h))))
end

-- A 10 s tone stopped after 2 s.
function steps.stop()
  begin("stop")
  say("stop: a 10 s tone, stopped after 2 s. Expect: silence at 2 s, 'ended stopped after 2.0 s', playing false.")
  local h = play("stop", "the tone", "tone10")
  if not h then return end
  sleep(2)
  say(("stop: audio.playing before the stop: %s (expect true)"):format(tostring(audio.playing(h))))
  audio.stop(h)
  say(("stop: audio.playing right after the stop: %s (expect false)"):format(tostring(audio.playing(h))))
end

-- n long tones at once: the mods' share of the limit.
function steps.share(n)
  n = math.max(1, math.min(40, tonumber(n) or 8))
  local step = "share"
  begin(step)
  say(("share: %d 60 s tones at once. Expect: the mods keep half of your Sound Effect Channels (one at 1 to 3) and"
    .. " the oldest past that end 'taken' at once: at 12, %d kept and %d taken; at 20 (or in an event that raises"
    .. " the limit to 20), %d kept and %d taken."):format(n, math.min(n, 6), math.max(0, n - 6), math.min(n, 10),
    math.max(0, n - 10)))
  say("share: then fight or move about: the game's effects should still be heard while these play.")
  for i = 1, n do
    play(step, ("tone %d of %d"):format(i, n), "tone60")
  end
  sleep(1)
  say(("share: after 1 s, %d still playing (that is the share), %s"):format(live(step), counts(step)))
end

-- One long tone, for the checks that need a sound playing while the player does something.
function steps.long(seconds)
  local file = ({ ["10"] = "tone10", ["30"] = "tone30", ["60"] = "tone60" })[tostring(seconds or 60)] or "tone60"
  begin("long")
  say(("long: one %s s tone. Use it for: the effects volume slider (it should follow), a cutscene that mutes the"
    .. " world (it should stay audible), /lua reload mod-dev-utils (it should stop at once), and logging out (it"
    .. " should stop)."):format(file:sub(5)))
  play("long", "the tone", file)
end

-- Two lines, the second started when the first has finished (the events.md example).
function steps.chain()
  begin("chain")
  say("chain: line 1 (lower) then line 2 (higher), 2 s each. Expect: both heard in turn, line 1 'finished after"
    .. " 2.0 s', then line 2 the same; no overlap and no gap of silence where line 1 was skipped.")
  play("chain", "line 1", "line1", nil, {
    after = function(how)
      if how == "finished" then
        play("chain", "line 2", "line2")
      else
        say("chain: line 1 ended " .. how .. ", so line 2 is not played")
      end
    end,
  })
end

-- n short sounds asked for in one frame.
function steps.burst(n)
  n = math.max(1, math.min(500, tonumber(n) or 70))
  local step = "burst"
  begin(step)
  say(("burst: %d short dings asked for in one frame. Expect: no crackle or stall in the game's sound, and every"
    .. " one ends: %d in all, most 'taken' (each new one takes the oldest past the share), the last few"
    .. " 'finished'."):format(n, n))
  local asked = 0
  for _ = 1, n do
    if play(step, "a ding", "ding", 0.5, { quiet = true }) then asked = asked + 1 end
  end
  wait_until(function() return live(step) == 0 end, 15)
  local ended = 0
  for _, k in pairs(tally[step]) do ended = ended + k end
  say(("burst: %d asked for, %d ended (%s), %d not ended after 15 s (expect 0)"):format(asked, ended, counts(step),
    live(step)))
end

-- Every sound of ours to one volume (0-100): audio.volume on sounds already playing.
function steps.vol(v)
  local value = math.max(0, math.min(100, tonumber(v) or 100)) / 100
  local n = 0
  for h in pairs(mine) do
    audio.volume(h, value)
    n = n + 1
  end
  say(("vol: %d sound(s) set to %d%% (times the effects volume)"):format(n, math.floor(value * 100 + 0.5)))
end

function steps.stopall()
  local n = 0
  for h in pairs(mine) do
    audio.stop(h)
    n = n + 1
  end
  say(("stopall: %d sound(s) stopped"):format(n))
end

function steps.report()
  local any = false
  for step in pairs(tally) do
    any = true
    say(("report: %s: %d playing, %s"):format(step, live(step), counts(step)))
  end
  if not any then say("report: no step run yet") end
end

-- The limit falls when an event that raised it ends: report the share step's count then.
events.on("event_start", function()
  if live("share") > 0 then say(("event start: %d share tone(s) playing"):format(live("share"))) end
end)
events.on("event_end", function()
  if live("share") == 0 then return end
  say(("event end: %d share tone(s) playing; if the event had raised the limit to 20 (10 kept), expect 4 to end"
    .. " 'taken' now and 6 to remain"):format(live("share")))
  sleep(1)
  say(("event end + 1 s: %d share tone(s) playing, %s"):format(live("share"), counts("share")))
end)

local HELP = {
  "/audiotest one        a 2 s tone that runs out (also the Sound Effect Channels = 1 check)",
  "/audiotest stop       a 10 s tone stopped after 2 s",
  "/audiotest share [n]  n 60 s tones at once (8): the mods' share; run 20 inside a cutscene for the limit drop",
  "/audiotest long [s]   one 10, 30 or 60 s tone: slider, cutscene, /lua reload mod-dev-utils, logout",
  "/audiotest chain      two lines, the second on the first's 'finished'",
  "/audiotest burst [n]  n short dings in one frame (70)",
  "/audiotest vol <0-100>, stopall, report",
}

commands.register("audiotest", function(name, ...)
  local f = name and steps[name:lower()]
  if not f then
    for _, line in ipairs(HELP) do say(line) end
    return
  end
  f(...)
end)

