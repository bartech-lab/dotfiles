-- When call-record.lua starts and stops a recording. Pure functions, no Hammerspoon
-- calls, so tests/call-record-rules.lua can check them through `hs -c`.
--
-- obs (one observation, taken every second):
--   apps      apps using audio, from mic-users: { {bundle=, ["in"]=bool, out=bool}, ... }
--   meetTab   a Chrome or Brave tab is on a Meet call address (meet.google.com/abc-defg-hij)
--   recording meet-record --status reports a recording (ours, a manual one, or an orphan)
--   autoStart the menu's "Start automatically" switch
-- state (kept between steps; call-record.lua sets mine and startedAt when it starts one):
--   mine      "teams" or "meet" while a recording we started automatically runs
--   since     when the current call first held the mic
--   quietSince when our call last went quiet
--   skipped   the user said "not this call"; cleared when the call ends
local M = {}

M.START_AFTER = 5 -- seconds a call holds the mic before recording starts
M.STOP_AFTER = 30 -- seconds without signs of the call before recording stops
M.LOST_AFTER = 10 -- seconds after our start with no recorder running: it died

local function startsWith(s, p) return s:sub(1, #p) == p end

-- The call app an audio process belongs to: "teams", "meet" (a browser), or nil.
function M.callApp(bundle)
  if startsWith(bundle, "com.microsoft.teams2") then return "teams" end
  if startsWith(bundle, "com.google.Chrome.helper") or startsWith(bundle, "com.brave.Browser.helper") then
    return "meet"
  end
  return nil
end

-- The call that holds the mic now. Teams holds it only in a call (lobby and mic test
-- count, which costs a minute of silence). A browser holds it for any site, so Meet
-- also needs its call tab open.
function M.liveCall(obs)
  for _, a in ipairs(obs.apps) do
    local app = M.callApp(a.bundle)
    if a["in"] and (app == "teams" or (app == "meet" and obs.meetTab)) then return app end
  end
  return nil
end

-- Whether call `app` still shows signs of life. Teams: mic or sound, so a call where
-- Teams drops the mic on mute keeps recording. Browser: mic only, as another tab may
-- be playing sound.
function M.callActive(obs, app)
  for _, a in ipairs(obs.apps) do
    if M.callApp(a.bundle) == app then
      if app == "teams" and (a["in"] or a.out) then return true end
      if app == "meet" and a["in"] and obs.meetTab then return true end
    end
  end
  return false
end

-- One step. Returns "start" plus the app, "stop", "lost" (our recorder died), or nil.
function M.step(state, obs, now)
  if state.mine then
    if not obs.recording and now - (state.startedAt or now) >= M.LOST_AFTER then return "lost" end
    if M.callActive(obs, state.mine) then
      state.quietSince = nil
      return nil
    end
    state.quietSince = state.quietSince or now
    if now - state.quietSince >= M.STOP_AFTER then return "stop" end
    return nil
  end
  local live = M.liveCall(obs)
  if not live then
    state.since, state.skipped = nil, false
    return nil
  end
  if state.skipped or obs.recording or not obs.autoStart then return nil end
  state.since = state.since or now
  if now - state.since >= M.START_AFTER then return "start", live end
  return nil
end

return M
