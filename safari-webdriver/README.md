# safari-webdriver (macOS)

Keeps Safari's WebDriver server (`safaridriver`) running on `127.0.0.1:4445` inside the desktop session, so a test
tool can drive real Safari from an SSH login or an agent. A `safaridriver` started from SSH cannot open Safari: new
sessions time out "while connecting to a Safari instance".

- Once per Mac: `sudo safaridriver --enable` ("Allow remote automation"; it stays on).
- Install: `bash safari-webdriver/setup.sh` (also run by `install.sh` on macOS).
- Use: point a W3C WebDriver client at `http://127.0.0.1:4445` with `browserName: safari`.
- Stuck sessions (a Safari left over from an earlier run): `safari-reset` quits Safari and restarts the agent.
- Only local processes can reach the port. Automated sessions open their own Safari windows without your browsing data.
