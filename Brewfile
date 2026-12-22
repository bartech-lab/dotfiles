# Minimal Dotfiles Brewfile
# Essential tools for a clean macOS setup
# 
# To install: brew bundle --file=~/dotfiles/Brewfile
# To check:   brew bundle check --file=~/dotfiles/Brewfile

# ============================================================================
# Core System Tools
# ============================================================================

# Essential utilities
brew "git"              # Version control (probably already installed, but ensures latest)
brew "gh"               # GitHub CLI for PRs, issues, repos
brew "corepack"         # pnpm and yarn at the version a project pins in package.json (install.sh runs `corepack enable`)
brew "curl"             # HTTP client (macOS built-in is outdated)
brew "coreutils"        # GNU core utilities (gcp, gmv, gdate, etc.)

# ============================================================================
# Modern CLI Replacements
# ============================================================================
# These replace default macOS commands with better alternatives
# See functions.md for usage details

brew "eza"              # Modern ls replacement (icons, git status, tree)
brew "ripgrep"          # Modern grep replacement (rg command, fast search)
# brew "jq"              # JSON parser — macOS ships /usr/bin/jq. Installed via pacman on Linux.
brew "yq"               # YAML parser/transformer with jq-like syntax
brew "sd"               # Intuitive sed replacement for simple substitutions
brew "dust"             # Modern du replacement (visual disk usage)
brew "bottom"           # Modern top replacement (btm command, graphs)
brew "duf"              # Modern df replacement (colorful disk free)

# Optional but recommended
brew "fzf"              # Fuzzy finder (interactive file/command selection)
brew "zoxide"           # Smart cd replacement (z command, learns your habits)
brew "fd"               # Fast find replacement (simple, fast, user-friendly)

# ============================================================================
# Zsh Shell Enhancements
# ============================================================================

brew "zinit"            # Zsh plugin manager (fast, parallel loading)
brew "powerlevel10k"    # Fast Zsh theme with git status, instant prompt
brew "zsh-syntax-highlighting"   # Command highlighting as you type
brew "zsh-autosuggestions"       # Fish-like suggestions from history

# ============================================================================
# Media Processing Pipeline
# ============================================================================
# Used by: optimize-images, video-* functions
# See docs/media.md for details

brew "ffmpeg"           # Universal media converter (required for video/gif)
brew "parallel"         # GNU parallel for batch processing images
brew "zstd"             # Fast compression for archive() function
brew "gnu-tar"          # Reproducible archives (--sort=name, --mtime)
brew "unar"             # Universal archive extractor (zip, rar, 7z)
brew "mozjpeg"          # Provides cjpeg binary for image optimization
# jpegli (cjpegli, ~30% smaller JPEGs at q85+) is preferred by optimize-images when present,
# but is NOT yet packaged in Homebrew (jpeg-xl 0.12 ships without the jpegli target). Revisit.
brew "yt-dlp"           # YouTube video downloader (ffmpeg companion)
# brew "aria2"          # Multi-connection download accelerator (yt-dlp companion) — optional, install manually if needed

# Image optimization tools (used by optimize-images)
brew "oxipng"           # PNG optimizer (lossless)
brew "pngquant"         # PNG quantizer (lossy, smaller files)
# Note: mozjpeg provides cjpeg for JPEG optimization

# ============================================================================
# Development Tools
# ============================================================================

brew "spicetify-cli"    # Spotify client customizer (themes, extensions)
brew "fnm"              # Fast Node Manager (faster nvm alternative)
brew "colima"           # Container runtime (replaced Docker Desktop/OrbStack 2026-07: free, no license checks)
brew "docker"           # Docker CLI (daemon provided by colima)
brew "docker-compose"   # Compose plugin (wired via ~/.docker/config.json cliPluginsExtraDirs)
brew "docker-credential-helper"  # docker-credential-osxkeychain (was bundled with Docker Desktop)
brew "shellcheck"       # Static analysis for Bash and POSIX sh scripts
brew "actionlint"       # Static analysis for GitHub Actions workflows
brew "openjdk@25"       # JDK (LTS) for Gradle and the Android SDK tools; install.sh registers it for java_home
brew "bitwarden-cli"    # Bitwarden vault CLI
brew "htop"             # Interactive process viewer
brew "dockutil"         # Sets the Dock from MACOS_DOCK_APPS (macos-dock)
brew "utiluti"          # Default apps per file type (config/utiluti/types.plist)
brew "poppler"          # pdfinfo, pdftotext for the job-offer CV checks
brew "uv"               # Python tool runner; agents skills (job-offer, interview-prep) call it. Replaced pipx 2026-07
brew "unison"           # Two-way file sync; ~/.agents/ops/bin/projects-data-sync needs the same version on both machines

# ============================================================================
# GUI Applications (Casks)
# ============================================================================

cask "font-meslo-for-powerlevel10k"  # MesloLGS NF, the WezTerm, Ghostty and p10k font
cask "brave-browser"            # Privacy-focused browser
cask "android-platform-tools"   # ADB, fastboot for Android development
cask "android-commandlinetools" # Android SDK manager (sdkmanager, avdmanager); SDK root is ANDROID_HOME, set in zshrc
cask "ghostty"                  # Modern terminal emulator (GPU-accelerated)
cask "wezterm@nightly"                 # GPU terminal and multiplexer; archpc runs wezterm-nightly-bin, upgrade both the same day or the mux link breaks
cask "hammerspoon"              # Hotkeys and automation; autoclicker on Cmd+Option+. (config/hammerspoon)
cask "iina"                     # Modern macOS video player
cask "keka"                     # Archive extractor (7z, rar support)
cask "kekaexternalhelper"       # Keka Finder integration
# cask "paintbrush"             # Removed 2026-07: abandoned upstream since 2021 — use Preview markup or Pinta
cask "stats"                    # System monitor in menu bar
# cask "tg-pro"                 # Fan control; paid license, install by hand: brew install --cask tg-pro
cask "visual-studio-code"       # Code editor
cask "localsend"                # Cross-platform file sharing
cask "bitwarden"                # Password manager
cask "bruno"                    # API client
cask "coteditor"                # Plain-text editor
cask "dbeaver-community"        # Database client
cask "filen"                    # Encrypted cloud sync
cask "finicky"                  # Link router: picks the browser per URL (rules in ~/.agents/repos/dotfiles/finicky.js)
cask "google-chrome"            # Browser for testing
cask "imageoptim"               # Image optimizer GUI
cask "pinta"                    # Image editor
cask "protonvpn"                # VPN client
cask "shutter-encoder"          # Media converter GUI
cask "slack"                    # Team chat
cask "spotify"                  # Music player
cask "standard-notes"           # Encrypted notes
cask "webcatalog"               # Web apps as desktop apps
cask "whatsapp"                 # Messenger
cask "tailscale-app"            # Mesh VPN: the SSH route between the machines (privmac has the standalone app; brew adopts or skips it)
cask "telegram-desktop"         # Messenger (official Telegram Desktop, the same client as archpc)
cask "ungoogled-chromium"       # Chromium with a debug port for live page inspection (scripts/bin/chromium-cdp)

# ============================================================================
# VS Code Extensions
# ============================================================================
# Installed automatically with VS Code

vscode "davidanson.vscode-markdownlint"   # Markdown linting
vscode "tombi-toml.tombi"                 # TOML support (successor of unmaintained even-better-toml)
vscode "ms-playwright.playwright"         # Playwright test support
vscode "eamodio.gitlens"                  # Git history and blame
vscode "ms-azuretools.vscode-containers"  # Container tooling
vscode "anthropic.claude-code"             # Claude Code in the editor
vscode "dbaeumer.vscode-eslint"            # ESLint
vscode "esbenp.prettier-vscode"            # Prettier formatter
vscode "golang.go"                         # Go language support
