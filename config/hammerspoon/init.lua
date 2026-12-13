hs.accessibilityState(true) -- asks macOS for Accessibility access on first load
hs.autoLaunch(true) -- start Hammerspoon at login: the call recorder lives here
require("hs.ipc") -- the `hs` command line tool (runs tests/call-record-rules.test.lua)
-- Modules sit beside this file in dotfiles; ~/.hammerspoon holds only the init.lua link.
package.path = os.getenv("HOME") .. "/dotfiles/config/hammerspoon/?.lua;" .. package.path

-- Call recording: Teams and Meet calls through meet-record, state in the menu bar.
callRecord = require("call-record")
-- Autoclicker: Cmd+Option+. toggles left clicks every 25 ms at the mouse position.
local clicker = nil
hs.hotkey.bind({"cmd", "alt"}, ".", function()
  if clicker then
    clicker:stop(); clicker = nil
    hs.alert.show("Autoclicker OFF")
  else
    clicker = hs.timer.doEvery(0.025, function()
      hs.eventtap.leftClick(hs.mouse.absolutePosition())
    end)
    hs.alert.show("Autoclicker ON")
  end
end)
