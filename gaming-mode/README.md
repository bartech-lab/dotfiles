# gaming-mode

Linux only. Stops Docker, heavy timers and monitor apps for a game, then restores what it stopped.

## Use

Press **Meta+Shift+G**, or type `gaming`. Press or type it again after the game.

| Command | Effect |
|---|---|
| `gaming` | toggle |
| `gaming on` / `gaming off` | explicit |
| `gaming status` | what is stopped, since when, VRAM free |
| `gaming run -- %command%` | Steam launch option: on before the game, off after it exits |

`gaming run` leaves game mode on in two cases: it was switched on by hand (the shortcut, `gaming`
or `gaming on`), or another `gaming run` still lasts. Path of Exile 2 and `comfyui` both start
through it, so the last one to exit switches game mode off. A run that was killed, or whose
terminal window was closed, does not count. `gaming off` always switches off.

## New games

`game-quirks` lists every installed Steam and Lutris game with its frame generation decision, kept in `games.conf`. `game-quirks.path` runs it when a game is installed, and `ops notify` names any game without a decision.

| Command | Effect |
|---|---|
| `game-quirks` | show every game; exit 1 if one needs attention |
| `game-quirks afmf steam:<appid>` or `lutris:<slug>` | turn `afmf-linux` on for that game. Steam must be closed |
| `game-quirks afmf-off lutris:<slug> [why]` | turn it off again, for a measured baseline |
| `game-quirks skip <game> <why>` | record that the game stays without it |

Lutris reads environment variables from `system: env:`. It ignores `game: env:`.

## Path of Exile 2 session recorder

The game's desktop icon runs `poe2-session`. It switches game mode on, starts the game
through Lutris with `gamelog play`, waits until the game exits, then switches game mode off
(unless it was switched on by hand or ComfyUI is still open). It records nothing.

Recording is off since 2026-12-13: the settings were settled. To record again, change `play`
to `record --launch` in `poe2-session` and run `gamelog install-env`. A recorded session then
ends with a report and an `ops notify` with three numbers and the report path.
Nothing runs between sessions.

| Command | Effect |
|---|---|
| `gamelog list` | recorded sessions |
| `gamelog report [SESSION]` | rebuild a session's `report.html` and print its path |
| `gamelog compare` | current settings against the previous ones; needs 30 minutes of play in 5 area visits each |
| `gamelog next` | what is worth testing next and why; nothing is applied |
| `gamelog backfill` | crashes, disconnects and memory warnings in the game's old log |
| `gamelog play` | start the game and wait until it exits; records nothing |
| `gamelog install-env` | once: make Lutris start the game with the frame-logging MangoHud config |
| `gamelog uninstall-env` | remove that MangoHud config from Lutris |

Each session is a directory in `~/.local/state/gaming/poe2/sessions/`:

- `frames/`: every frame's length, from MangoHud (`~/.config/gaming/poe2-mangohud.conf`).
  Nothing is drawn in the game.
- `sampler.csv`: one row per second. CPU per core, the game's busiest threads, CPU power and
  temperature; graphics card load, memory, clocks, power, temperature and throttle reasons;
  the game's memory, files and disk use; pressure stall; round trip of the game's own
  server connection; shader cache size.
- `events.jsonl`: start, renderer, area changes, loading screens, focus changes, memory
  warnings and the exit, from the game's `Client.txt`. Chat lines and server addresses are
  never stored.
- `meta.json`, `config.ini`: versions and settings in effect, including the environment
  the game process really got, the Proton build and the sync method in use.
- `summary.json`, `report.html`: numbers, findings and charts. The report is one offline file.

Numbers leave out loading screens and time with the window unfocused. A stutter is a frame
at least 2.5 times the local median and at least 25 ms. `compare` groups sessions by the
settings you chose; kernel, driver, Proton and package updates are listed, not grouped. It
compares only the kind of area the latest session spent most time in (town, map or other) and
counts area visits of at least 30 s. Each group needs 30 minutes of such play in at least 5
visits, so one long session is enough but one long visit is not: the range comes from
resampling visits. A change counts only when the 95% range excludes zero and the change is at
least 2 fps (1% low), 1 fps (average), 0.3 ms (99th percentile) or 10 stutters per 10 min.
Its stutter rate leaves out the first 20 s after each loading screen: shaders compile there
whatever the settings.
Compare like with like: a group from early acts against one from endgame maps measures the content.

The recorder only reads: the game's log and config, OS counters and MangoHud's log. It never
reads game memory and never sends input. `gamelog install-env` is the one setting it writes.
Frame logs are deleted after 30 days, the rest of a session after 180, summaries stay.

## What `on` stops

Only units that are running are recorded in `$XDG_RUNTIME_DIR/gaming/state`, and `off`
starts only those, in reverse order. A reboot clears the state; the units autostart anyway.

- `docker.socket`, `docker.service`, through `sudo -n`. Without a passwordless rule they are
  reported as not stopped; `sudoers.example` holds a narrow rule.
- `system-update.timer`, `toolsmith.timer`, `logbook-sync.timer`. A run already in progress is
  left alone and named in the notification.
- Desktop apps matching the globs in `~/.config/gaming/apps.conf` (monitors by default; Discord stays open).
  These are not reopened.

## Heartbeat

`on` writes `$XDG_RUNTIME_DIR/heartbeat-pause`. The heartbeat reports the listed checks as
`paused` instead of failing, and raises `pause-gaming` as stale after 12 hours without a big
GPU job, so a forgotten `gaming off` reaches ntfy. A big GPU job is one process holding at
least 1 GiB of graphics memory (a game, ComfyUI); `gaming-gpu-log` records the last time it
saw one. A long render therefore keeps game mode quiet, up to 72 hours in total.

## Install

```bash
bash ~/dotfiles/gaming-mode/setup.sh
```

Installs `~/.local/bin/gaming`, `~/.config/gaming/apps.conf` (kept if present), the
`gaming-toggle.desktop` entry and the Meta+Shift+G shortcut. It also links `game-quirks`,
`gamelog` and `poe2-session`. For the recorder, point the game's desktop icon at
`~/.local/bin/poe2-session` and run `gamelog install-env` once.

## GPU log

While game mode is on, `gaming-gpu-log.service` appends a row every second to
`~/.local/state/gaming/gpu-log-YYYY-MM-DD.csv`: graphics memory used and total, and
for Chrome's graphics process its memory, open file handles and handle limit,
and the process holding the most graphics memory (PID, MiB, program and working
directory, so ComfyUI shows as `python` in `ComfyUI`). A day file started with
older columns moves to `gpu-log-YYYY-MM-DD-old.csv`. It is a diagnostic for `VK_ERROR_OUT_OF_DEVICE_MEMORY` in browser games. Find the
error times with `journalctl --user | grep VK_ERROR` and read the rows around them.

## Tests

```bash
bash ~/dotfiles/gaming-mode/tests/test-gaming.sh
bash ~/dotfiles/gaming-mode/tests/test-poe2-session.sh
python3 -m unittest discover -s ~/dotfiles/gaming-mode/tests -p 'test_*.py'
```
