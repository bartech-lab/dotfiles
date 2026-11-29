# mic-voice-isolation (macOS)

macOS keeps the mic mode (Standard, Voice Isolation, Wide Spectrum) per app,
and has no global default. This LaunchAgent sets Voice Isolation for every app
the first time that app opens the mic, and once for every app that already
has. After that it leaves the app alone, so a choice made later in the
menu-bar Mic Mode menu sticks.

- Works only for apps that use Apple's voice processing (FaceTime, Chrome,
  WhatsApp and most call apps). Apps with their own audio pipeline never offer
  mic modes, and macOS refuses to set one for them.
- An app's first call may start in Standard; the agent sets it within about
  10 seconds of the app registering its mic modes.
- Uses private AVFCapture functions, so a macOS update can break it. The agent
  then stops and `job-status` reports `mic-voice-isolation` as failed.

Commands:

    ~/dotfiles/mic-voice-isolation/mic-voice-isolation --status   # mode per app
    ~/dotfiles/mic-voice-isolation/mic-voice-isolation --once     # one sweep

Handled apps are listed in `~/.local/state/mic-voice-isolation/done`. Delete a
line to have the agent set that app again. Log:
`~/Library/Logs/mic-voice-isolation.log`.
