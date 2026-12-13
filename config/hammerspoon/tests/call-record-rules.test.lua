-- Tests for call-record-rules.lua. Run on the Mac with Hammerspoon open:
--   hs -c 'dofile(os.getenv("HOME").."/dotfiles/config/hammerspoon/tests/call-record-rules.test.lua")'
-- Prints "call-record-rules: N passed" or raises on the first failure.
package.loaded["call-record-rules"] = nil
local rules = require("call-record-rules")

local TEAMS = "com.microsoft.teams2"
local CHROME = "com.google.Chrome.helper"
local BRAVE = "com.brave.Browser.helper"
local SLACK = "com.tinyspeck.slackmacgap.helper"
local passed = 0

local function app(bundle, input, out) return { bundle = bundle, ["in"] = input, out = out or false } end
local function obs(t)
  return { apps = t.apps or {}, meetTab = t.meetTab or false, recording = t.recording or false,
           autoStart = t.autoStart ~= false }
end
-- Feeds the same observation from t=0 to t=last; returns the first action and its time.
local function run(state, o, last)
  for t = 0, last do
    local action, which = rules.step(state, o, t)
    if action then return action, t, which end
  end
end
local function check(name, got, want)
  if got ~= want then error(name .. ": got " .. tostring(got) .. ", want " .. tostring(want), 2) end
  passed = passed + 1
end

-- Starting
do
  local a, t, which = run({}, obs({ apps = { app(TEAMS, true) } }), 20)
  check("Teams mic starts after START_AFTER", t, rules.START_AFTER); check("action", a, "start"); check("app", which, "teams")
end
check("Teams mic held 1 s short of START_AFTER: no start",
  run({}, obs({ apps = { app(TEAMS, true) } }), rules.START_AFTER - 1), nil)
check("Teams playing sound only: no start", run({}, obs({ apps = { app(TEAMS, false, true) } }), 20), nil)
check("Chrome mic without a Meet tab (other site): no start", run({}, obs({ apps = { app(CHROME, true) } }), 20), nil)
check("Chrome helper mic with a Meet tab: start",
  select(3, run({}, obs({ apps = { app(CHROME .. " (Renderer)", true) }, meetTab = true }), 20)), "meet")
check("Brave helper mic with a Meet tab: start", run({}, obs({ apps = { app(BRAVE, true) }, meetTab = true }), 20), "start")
check("Meet tab open but browser mic off: no start", run({}, obs({ apps = { app(CHROME, false, true) }, meetTab = true }), 20), nil)
check("Slack huddle: no start", run({}, obs({ apps = { app(SLACK, true, true) }, meetTab = true }), 20), nil)
check("Manual recording already running: no start", run({}, obs({ apps = { app(TEAMS, true) }, recording = true }), 20), nil)
check("Auto-start switched off: no start", run({}, obs({ apps = { app(TEAMS, true) }, autoStart = false }), 20), nil)

-- A mic blip resets the countdown
do
  local s = {}
  for t = 0, 3 do rules.step(s, obs({ apps = { app(TEAMS, true) } }), t) end
  rules.step(s, obs({}), 4)
  local a
  for t = 5, 5 + rules.START_AFTER - 1 do a = a or rules.step(s, obs({ apps = { app(TEAMS, true) } }), t) end
  check("countdown restarts after the mic is released", a, nil)
end

-- Skipping
do
  local s = { skipped = true }
  check("skipped call: no start", run(s, obs({ apps = { app(TEAMS, true) } }), 20), nil)
  rules.step(s, obs({}), 21)
  check("skip clears when the call ends", s.skipped, false)
end

-- Stopping
local function mine(app_) return { mine = app_, startedAt = 0 } end
do
  local a, t = run(mine("teams"), obs({ recording = true }), 60)
  check("Teams silent: stops after STOP_AFTER", t, rules.STOP_AFTER); check("action", a, "stop")
end
check("Teams muted but playing sound: keeps recording",
  run(mine("teams"), obs({ apps = { app(TEAMS, false, true) }, recording = true }), 120), nil)
check("Meet: browser sound alone does not keep it going (another tab may play)",
  select(2, run(mine("meet"), obs({ apps = { app(CHROME, false, true) }, meetTab = true, recording = true }), 60)), rules.STOP_AFTER)
check("Meet mic on but call tab closed: stops",
  run(mine("meet"), obs({ apps = { app(CHROME, true) }, meetTab = false, recording = true }), 60), "stop")
check("Meet in call: keeps recording",
  run(mine("meet"), obs({ apps = { app(CHROME, true) }, meetTab = true, recording = true }), 120), nil)
do
  local s = mine("teams")
  for t = 0, rules.STOP_AFTER - 1 do rules.step(s, obs({ recording = true }), t) end
  rules.step(s, obs({ apps = { app(TEAMS, true) }, recording = true }), rules.STOP_AFTER)
  check("call comes back before STOP_AFTER: quiet timer resets", s.quietSince, nil)
end
do
  local a, t = run(mine("teams"), obs({ apps = { app(TEAMS, true) }, recording = false }), 60)
  check("recorder gone after LOST_AFTER: lost", a, "lost"); check("lost time", t, rules.LOST_AFTER)
end

print("call-record-rules: " .. passed .. " passed")
