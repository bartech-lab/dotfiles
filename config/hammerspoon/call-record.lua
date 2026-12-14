-- Records Teams and Google Meet calls on their own, through meet-record
-- (~/Projects/call-transcribe), and shows the state in the menu bar the whole time.
--
-- Detection: mic-users (same project) says which apps use the mic or play sound;
-- call-record-rules.lua decides. Recording: only meet-record starts and stops the
-- recorder; this file never touches its processes. The menu bar state comes from
-- `meet-record --status`, so a manual run or an orphaned recorder also shows "REC".
local rules = require("call-record-rules")

local M = {}
local HOME = os.getenv("HOME")
local PROJECT = HOME .. "/Projects/call-transcribe"
local MEET_RECORD = PROJECT .. "/meet-record"
local MIC_USERS = PROJECT .. "/mic-users"
local OPS = HOME .. "/.local/bin/ops"
local AUTO_KEY = "callRecord.autoStart"

local state = {}       -- rules state
local apps = {}        -- latest mic-users line
local recording = false
local recordingDirs = ""
local meetTab = false
local task = nil       -- the meet-record run we started (alive while it transcribes too)
local micUsers = nil
local micUsersRestarts = 0

local function env()
  local e = hs.task.new("/usr/bin/true", nil):environment()
  e.PATH = "/opt/homebrew/bin:" .. HOME .. "/.local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
  return e
end

local function notify(title, text, sticky)
  hs.notify.new({ title = title, informativeText = text or "", withdrawAfter = sticky and 0 or 8 }):send()
end

-- Problems also go through `ops notify`, which reaches the phone.
local function alarm(text)
  notify("Call recording problem", text, true)
  hs.task.new(OPS, nil, { "notify", "Call recording", text, "--priority", "4" }):start()
end

-- Off until switched on in the menu: the console probe comes first.
local function autoStart() return hs.settings.get(AUTO_KEY) == true end

---------------------------------------------------------------- menu bar
local bar = hs.menubar.new()

-- No words and no colour: the menu bar shows up in shared screens. A filled dot means
-- recording, a hollow one idle or transcribing; the menu says which.
local function refreshBar()
  bar:setTitle(recording and "•" or "◦")
end

local function startRecording(app)
  if task then
    alarm("A previous call is still being processed; starting another recording anyway.")
  end
  local buffer = ""
  local recDir = nil
  local run
  run = hs.task.new(MEET_RECORD, function(code)
    if task == run then task = nil end
    if code ~= 0 then alarm("meet-record ended with exit code " .. code) end
    -- Report what is actually on disk, not that the run ended.
    local function size(name)
      local attr = recDir and hs.fs.attributes(recDir .. "/" .. name)
      return attr and attr.size or 0
    end
    if size("transcript.md") == 0 then
      alarm("No transcript; audio kept. Re-run: after-call " .. (recDir or "(folder unknown)"))
    elseif size("summary.md") == 0 then
      alarm("Transcript saved, but no summary. Re-run: after-call " .. recDir)
    else
      notify("Call saved", "Transcript and summary ready in " .. recDir:match("[^/]+$"))
    end
    refreshBar()
  end, function(_, out, err)
    buffer = buffer .. (out or "") .. (err or "")
    for line in buffer:gmatch("([^\n]*)\n") do
      local clean = line:gsub("\27%[[%d;]*m", ""):gsub("\a", "")
      local problem = clean:match("!!! (.-) !!!")
      if problem then alarm(problem) end
      local dir = clean:match("^Recording to (.+)$")
      if dir then
        recDir = dir
        notify("Recording started", (app or "manual") .. " → " .. dir:match("[^/]+$"))
      end
    end
    buffer = buffer:match("[^\n]*$")
    return true
  end, {})
  run:setEnvironment(env())
  if not run:start() then
    alarm("meet-record could not be started")
    return
  end
  task = run
  if app then state.mine, state.startedAt, state.quietSince = app, hs.timer.secondsSinceEpoch(), nil end
  refreshBar()
end

local function stopRecording(why)
  state.mine, state.quietSince = nil, nil
  hs.task.new(MEET_RECORD, function(code)
    if code ~= 0 then alarm("meet-record --stop failed with exit code " .. code) end
  end, { "--stop" }):setEnvironment(env()):start()
  notify("Recording stopped", why .. " Transcribing now.")
end

local function menu()
  local items = {}
  if recording then
    table.insert(items, { title = "Recording: " .. recordingDirs:gsub(PROJECT .. "/recordings/", ""), disabled = true })
    table.insert(items, { title = "Stop recording now", fn = function()
      state.skipped = true
      stopRecording("Stopped from the menu.")
    end })
  else
    table.insert(items, { title = task and "Processing the last call…" or "Not recording", disabled = true })
    table.insert(items, { title = "Start recording now", fn = function() startRecording(nil) end })
    if rules.liveCall({ apps = apps, meetTab = meetTab }) then
      table.insert(items, { title = "Don't record this call", checked = state.skipped, fn = function()
        state.skipped = not state.skipped
      end })
    end
  end
  table.insert(items, { title = "-" })
  table.insert(items, { title = "Start automatically", checked = autoStart(), fn = function()
    hs.settings.set(AUTO_KEY, not autoStart())
    refreshBar()
  end })
  table.insert(items, { title = "Open recordings folder", fn = function()
    hs.execute("open " .. PROJECT .. "/recordings")
  end })
  return items
end
bar:setMenu(menu)

---------------------------------------------------------------- observations
local function startMicUsers()
  local buffer = ""
  micUsers = hs.task.new(MIC_USERS, function(code)
    micUsersRestarts = micUsersRestarts + 1
    if micUsersRestarts > 3 then
      alarm("mic-users keeps exiting (code " .. code .. "); calls are not detected.")
      return
    end
    hs.timer.doAfter(5, startMicUsers)
  end, function(_, out)
    buffer = buffer .. (out or "")
    for line in buffer:gmatch("([^\n]*)\n") do
      local ok, data = pcall(hs.json.decode, line)
      if ok and data and data.apps then apps = data.apps end
    end
    buffer = buffer:match("[^\n]*$")
    return true
  end, {})
  micUsers:setEnvironment(env())
  micUsers:start()
end

-- Meet call tab in Chrome or Brave, checked only while a browser holds the mic.
-- The first check makes macOS ask once to let Hammerspoon read the browser's tabs.
local BROWSERS = { ["com.google.Chrome.helper"] = "com.google.Chrome", ["com.brave.Browser.helper"] = "com.brave.Browser" }
local MEET_URL = "meet%.google%.com/%l%l%l%-%l%l%l%l%-%l%l%l"

local function checkMeetTab()
  local found = false
  for _, a in ipairs(apps) do
    for helper, id in pairs(BROWSERS) do
      if a["in"] and a.bundle:sub(1, #helper) == helper and hs.application.get(id) then
        local ok, urls = hs.osascript.applescript(
          'tell application id "' .. id .. '" to get URL of every tab of every window')
        if ok then
          for _, win in ipairs(urls or {}) do
            for _, url in ipairs(type(win) == "table" and win or { win }) do
              if tostring(url):find(MEET_URL) then found = true end
            end
          end
        end
      end
    end
  end
  meetTab = found
end

local function pollStatus()
  hs.task.new(MEET_RECORD, function(code, out)
    local was = recording
    recording, recordingDirs = code == 0, (out or ""):gsub("%s+$", "")
    if was ~= recording then refreshBar() end
  end, { "--status" }):setEnvironment(env()):start()
end

local function tick()
  local now = hs.timer.secondsSinceEpoch()
  local action, app = rules.step(state, { apps = apps, meetTab = meetTab, recording = recording, autoStart = autoStart() }, now)
  if action == "start" then
    startRecording(app)
  elseif action == "stop" then
    stopRecording("The " .. (state.mine == "teams" and "Teams" or "Meet") .. " call ended.")
  elseif action == "lost" then
    state.mine = nil
    alarm("The recorder stopped on its own during the call.")
  end
end

function M.start()
  startMicUsers()
  M.timers = {
    hs.timer.doEvery(1, tick),
    hs.timer.doEvery(2, function()
      -- Reading tabs needs an Automation permission; ask only once auto-start is on.
      if autoStart() then checkMeetTab() else meetTab = false end
      pollStatus()
    end),
  }
  pollStatus()
  refreshBar()
end

M.bar, M.state, M.rules, M.startNow, M.stopNow = bar, state, rules, startRecording, stopRecording
M.start()
return M
