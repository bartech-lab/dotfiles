hs.accessibilityState(true) -- asks macOS for Accessibility access on first load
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
