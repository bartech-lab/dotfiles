-- Autoclicker: Ctrl+Alt+Cmd+C toggles left clicks every 25 ms at the mouse position.
local clicker = nil
hs.hotkey.bind({"ctrl", "alt", "cmd"}, "C", function()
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
