# mic-camera-defaults (macOS)

Default Mic Mode and camera effects for every app that uses the mic or
camera: call apps, browsers, recorders and the rest.

macOS keeps the Mic Mode and the camera effects per app, with no global
default. This LaunchAgent gives every app these defaults once:

| Setting | Default | Why |
|---|---|---|
| Mic Mode | Voice Isolation | removes keyboard, fan and room noise |
| Center Stage | off | the frame stays still instead of following you |
| Portrait | on | blurs the room behind you |
| Gesture reactions | off | a thumbs-up on camera does not set off fireworks |

Studio Light, Edge Light and Background stay at the macOS default (off).

- A setting changed later in the menu-bar video menu is recorded and kept.
- At login the agent compares each app with its record and puts back what
  macOS reset, as soon as the app can take it.
- The mic mode works only in apps that use Apple's voice processing, and can
  only be set after the app first opens the mic. The agent sets it within about
  10 seconds of that. Camera effects are set ahead of time for every installed
  app.
- Uses private AVFCapture functions, so a macOS update can break it. The agent
  then stops and `job-status` reports `mic-camera-defaults` as failed.

Commands:

    ~/dotfiles/mic-camera-defaults/mic-camera-defaults --status   # recorded and current values
    ~/dotfiles/mic-camera-defaults/mic-camera-defaults --once     # one sweep

Records live in `~/.local/state/mic-camera-defaults/settings`, one line per app and
setting. Delete a line to apply the default again. Log:
`~/Library/Logs/mic-camera-defaults.log`.
