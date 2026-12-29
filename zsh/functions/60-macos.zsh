# macOS System Functions
# macOS defaults and system helpers
[[ "$DOTFILES_OS" != macos ]] && return 0

# Run WezTerm from its app bundle, not the Homebrew symlink. Started through the symlink,
# `wezterm connect archpc` opens a window macOS does not count as WezTerm: no Dock icon,
# and a minimized window lands beside the Trash.
wezterm() { /Applications/WezTerm.app/Contents/MacOS/wezterm "$@"; }

# Narrow the default Date, Size and Kind list columns in an exported Finder plist.
# Finder keeps the other columns at fixed widths, so wide ones push a list into a sideways scroll bar.
# Without saved columns (a fresh Mac), write Finder's full column list; a partial list breaks list view.
_macos_finder_list_widths() {
    local plist=$1 view i id visible ascending width
    local -A widths=(dateModified 120 dateCreated 120 dateAdded 120 dateLastOpened 120 size 65 kind 95)
    # identifier:visible:ascending:width, in Finder's own order.
    local -a all=(name:true:true:300 dateModified:true:false:120 dateCreated:false:false:120
        size:true:false:65 kind:true:true:95 label:false:true:100 version:false:true:75
        comments:false:true:300 dateLastOpened:false:false:120 shareOwner:false:false:200
        shareLastEditor:false:false:200)
    for view in StandardViewSettings FK_StandardViewSettings; do
        local cols=":${view}:ExtendedListViewSettingsV2:columns"
        if ! /usr/libexec/PlistBuddy -c "Print ${cols}:0" "$plist" >/dev/null 2>&1; then
            /usr/libexec/PlistBuddy -c "Delete ${cols}" "$plist" 2>/dev/null
            /usr/libexec/PlistBuddy -c "Add ${cols} array" "$plist"
            for i in {1..${#all}}; do
                IFS=: read -r id visible ascending width <<< "${all[$i]}"
                /usr/libexec/PlistBuddy -c "Add ${cols}:$((i - 1)) dict" \
                    -c "Add ${cols}:$((i - 1)):identifier string ${id}" \
                    -c "Add ${cols}:$((i - 1)):visible bool ${visible}" \
                    -c "Add ${cols}:$((i - 1)):ascending bool ${ascending}" \
                    -c "Add ${cols}:$((i - 1)):width integer ${width}" "$plist"
            done
        fi
        for i in {0..40}; do
            id=$(/usr/libexec/PlistBuddy -c "Print ${cols}:${i}:identifier" "$plist" 2>/dev/null) || break
            if [[ -n ${widths[$id]} ]]; then
                /usr/libexec/PlistBuddy -c "Set ${cols}:${i}:width ${widths[$id]}" "$plist"
            fi
        done
        for id in ${(k)widths}; do
            /usr/libexec/PlistBuddy -c "Set :${view}:ListViewSettings:columns:${id}:width ${widths[$id]}" "$plist" 2>/dev/null
        done
    done
    return 0
}

# Run one macos-defaults step that needs sudo; remember its label when it fails,
# for example when there is no terminal to ask for the password.
_macos_sudo_step() {
    local label=$1
    shift
    sudo "$@" || _macos_sudo_failed+=("$label")
}

# Print the macos-defaults result line. Fails when a sudo step did not run.
_macos_defaults_result() {
    if (( ${#_macos_sudo_failed} == 0 )); then
        echo "✅ macOS defaults applied successfully!"
        return 0
    fi
    echo "⚠️  macOS defaults applied, except ${#_macos_sudo_failed} setting(s) that need your password:"
    printf '  • %s\n' "${_macos_sudo_failed[@]}"
    echo "Run macos-defaults in a terminal window, so it can ask for the password."
    return 1
}

# Apply macOS system defaults
# This function configures various macOS system preferences for a better
# development experience. Run this after setting up a new Mac or when
# you want to reset system preferences to your preferred defaults.
#
# Settings applied:
# - Dock: auto-hide with immediate appearance, tile size 66, process indicators
# - Dock: disable all hot corners, translucent hidden apps, no recent apps
# - Finder: show path bar, status bar, all extensions, folders first
# - Finder: new window opens to the home folder, show Library folder
# - Finder: disable animations, extension change warnings
# - Finder: no .DS_Store on network/USB volumes
# - Finder: every icon and list view sorts by kind, so icons reflow to the window width
# - Finder: narrow Date, Size and Kind list columns, so lists fit windows from 670 pt wide
# - Screenshots: save to Downloads, disable shadow, PNG format
# - Keyboard: disable press-and-hold, enable fast key repeat
# - Keyboard: disable auto-capitalization, smart quotes, auto-correct
# - Keyboard: the fn (globe) key does nothing (no emoji picker)
# - Spotlight: results from apps and System Settings only
# - Privacy: no analytics, improvement data sharing or personalised ads; Apple's
#   diagnostics upload host is blocked in /etc/hosts
# - AutoFill: no "Fill code" pop-up for Mail and Messages codes in ordinary text fields
# - Siri Suggestions: no learning from or suggestions in any installed app
# - UI: faster window resize, expanded save panels, always show scrollbars
# - Security: application firewall on, disable quarantine dialog, login window info
# - System: disable boot sound, Photos auto-open
# - Power: never sleep when idle; the screen still dims, turns off and locks
# - Sound: no interface sound effects, no sound on volume change, alert volume 0%,
#   background sounds volume 0
# - Network: Wi-Fi DNS is Cloudflare (1.1.1.1), on every Wi-Fi network
# - Apps: VS Code, Spotify, Docker, Slack defaults
macos-defaults() {
    echo "Applying macOS system defaults..."
    typeset -ga _macos_sudo_failed=()
    
    # ============================================
    # SYSTEM SETTINGS (Require sudo)
    # ============================================
    
    # System: disable boot sound
    _macos_sudo_step "boot sound off" nvram SystemAudioVolume=" "
    
    # System: show IP address, hostname, OS version when clicking clock at login
    _macos_sudo_step "host name on the login window" defaults write /Library/Preferences/com.apple.loginwindow AdminHostInfo HostName

    # Security: application firewall on; Apple-signed services (sshd, used for SSH over Tailscale) stay allowed
    _macos_sudo_step "firewall on" /usr/libexec/ApplicationFirewall/socketfilterfw --setglobalstate on >/dev/null

    # Privacy: no Mac analytics to Apple, no crash and usage data to app developers
    _macos_sudo_step "Mac analytics to Apple off" defaults write "/Library/Application Support/CrashReporter/DiagnosticMessagesHistory.plist" AutoSubmit -bool false
    _macos_sudo_step "crash data to app developers off" defaults write "/Library/Application Support/CrashReporter/DiagnosticMessagesHistory.plist" ThirdPartyDataSubmit -bool false
    # Privacy: block the daily upload of resource and stall reports, which ignores AutoSubmit
    _macos_sudo_step "Apple diagnostics uploads blocked" sh -c 'grep -q "radarsubmissions.apple.com" /etc/hosts || printf "0.0.0.0 radarsubmissions.apple.com\n:: radarsubmissions.apple.com\n" >> /etc/hosts; dscacheutil -flushcache; killall -HUP mDNSResponder'

    # Power: never sleep when idle, on battery or charger (sleep breaks SSH, Tailscale
    # and running jobs); the display still turns off and the screen still locks
    _macos_sudo_step "never sleep when idle" pmset -a sleep 0

    # ============================================
    # PRIVACY: nothing shared to "help Apple improve"
    # ============================================

    # Improve Siri & Dictation off (2 = declined)
    defaults write com.apple.assistant.support "Siri Data Sharing Opt-In Status" -int 2

    # Spotlight: Help Apple Improve Search off (2 = declined)
    defaults write com.apple.assistant.support "Search Queries Data Sharing Status" -int 2

    # Improve Assistive Voice Features off
    defaults write com.apple.Accessibility AXSAudioDonationSiriImprovementEnabled -bool false

    # Apple Advertising: no personalised ads, no advertising identifier
    defaults write com.apple.AdLib allowApplePersonalizedAdvertising -bool false
    defaults write com.apple.AdLib allowIdentifierForAdvertising -bool false

    # Look Up: no suggestions fetched from Apple
    defaults write com.apple.lookup.shared LookupSuggestionsDisabled -bool true

    # AutoFill: no "Fill code" pop-up for Mail and Messages codes in ordinary text fields
    defaults write NSGlobalDomain NSAutoFillHeuristicsEnabled -bool false

    # Siri Suggestions & Privacy: every installed app off for "Learn from this App" and
    # "Show Siri Suggestions in App"; the hourly LaunchAgent covers apps installed later
    "$HOME/dotfiles/scripts/siri-suggestions-off"

    # Sound: turn off "Play user interface sound effects" (Trash, screenshot, etc.)
    defaults write NSGlobalDomain com.apple.sound.uiaudio.enabled -int 0

    # Sound: turn off "Play feedback when volume is changed"
    defaults write NSGlobalDomain com.apple.sound.beep.feedback -int 0

    # Sound: alert volume 0%
    osascript -e 'set volume alert volume 0'

    # Accessibility > Audio: background sounds volume 0
    defaults write com.apple.ComfortSounds relativeVolume -float 0

    # Accessibility: Live Captions saved as off. With no saved value the app tries to save one,
    # macOS refuses, and both restart each other every 10 seconds (macOS 26.7.3). Each start
    # stops the microphone for 0.8 s in every app
    defaults write com.apple.universalaccess systemTranscriptionEnabled -bool false

    # Network: Google DNS first, Cloudflare second, for the Wi-Fi service, which covers every
    # Wi-Fi network. Two providers, so that trouble at one does not stop both
    networksetup -setdnsservers Wi-Fi 8.8.8.8 1.1.1.1 2001:4860:4860::8888 2606:4700:4700::1111
    
    # ============================================
    # DOCK SETTINGS
    # ============================================
    
    # Dock: auto-hide
    defaults write com.apple.dock autohide -bool true
    
    # Dock: show almost immediately (no delay, no animation)
    defaults write com.apple.dock autohide-delay -float 0
    defaults write com.apple.dock autohide-time-modifier -float 0
    
    # Dock: set tile size to 66 pixels
    defaults write com.apple.dock tilesize -int 66
    
    # Dock: show indicator lights for open applications
    defaults write com.apple.dock show-process-indicators -bool true
    
    # Dock: make hidden application icons translucent
    defaults write com.apple.dock showhidden -bool true
    
    # Dock: don't show recent applications
    defaults write com.apple.dock show-recents -bool false
    
    # Dock: speed up Mission Control animations
    defaults write com.apple.dock expose-animation-duration -float 0.1

    # Dock: no Launchpad/Apps open, close or page animation; no swoosh between Spaces
    defaults write com.apple.dock springboard-show-duration -float 0
    defaults write com.apple.dock springboard-hide-duration -float 0
    defaults write com.apple.dock springboard-page-duration -float 0
    defaults write com.apple.dock workspaces-swoosh-animation-off -bool true
    
    # Dock: don't automatically rearrange Spaces based on most recent use
    defaults write com.apple.dock mru-spaces -bool false
    
    # Dock: use scale effect for minimizing windows (faster than genie)
    defaults write com.apple.dock mineffect -string "scale"
    
    # Dock: minimize windows into their application's icon
    defaults write com.apple.dock minimize-to-application -bool true
    
    # Dock: don't animate opening applications
    defaults write com.apple.dock launchanim -bool false
    
    # Dock: clear "Others" section (Downloads, etc.) but keep pinned apps
    defaults write com.apple.dock persistent-others -array
    
    # Dock: disable all hot corners (set all to 0 = no action)
    defaults write com.apple.dock wvous-tl-corner -int 0
    defaults write com.apple.dock wvous-tl-modifier -int 0
    defaults write com.apple.dock wvous-tr-corner -int 0
    defaults write com.apple.dock wvous-tr-modifier -int 0
    defaults write com.apple.dock wvous-bl-corner -int 0
    defaults write com.apple.dock wvous-bl-modifier -int 0
    defaults write com.apple.dock wvous-br-corner -int 0
    defaults write com.apple.dock wvous-br-modifier -int 0
    
    # ============================================
    # FINDER SETTINGS
    # ============================================
    
    # Finder: show path bar
    defaults write com.apple.finder ShowPathbar -bool true
    
    # Finder: show status bar
    defaults write com.apple.finder ShowStatusBar -bool true
    
    # Finder: show all filename extensions
    defaults write NSGlobalDomain AppleShowAllExtensions -bool true
    
    # Finder: keep folders on top when sorting by name
    defaults write com.apple.finder _FXSortFoldersFirst -bool true
    
    # Finder: search the current folder by default
    defaults write com.apple.finder FXDefaultSearchScope -string "SCcf"
    
    # Finder: disable the warning when changing a file extension
    defaults write com.apple.finder FXEnableExtensionChangeWarning -bool false
    
    # Finder: disable window animations and Get Info animations
    defaults write com.apple.finder DisableAllAnimations -bool true
    
    # Finder: show full POSIX path as window title
    defaults write com.apple.finder _FXShowPosixPathInTitle -bool true
    
    # Finder: allow quitting via ⌘ + Q
    defaults write com.apple.finder QuitMenuItem -bool true
    
    # Finder: set new window target to the home folder
    defaults write com.apple.finder NewWindowTarget -string "PfLo"
    defaults write com.apple.finder NewWindowTargetPath -string "file://$HOME/"
    
    # Finder: show the ~/Library folder
    chflags nohidden ~/Library
    
    # Finder: avoid creating .DS_Store files on network volumes
    defaults write com.apple.desktopservices DSDontWriteNetworkStores -bool true
    
    # Finder: avoid creating .DS_Store files on USB volumes
    defaults write com.apple.desktopservices DSDontWriteUSBStores -bool true

    # Finder: don't show icons on desktop (hide clutter)
    defaults write com.apple.finder CreateDesktop -bool false

    # Finder: icon views sort by kind (keeps icons on the grid), list views sort by kind.
    # Nested keys need PlistBuddy; export/import keeps cfprefsd in sync.
    local finder_plist
    finder_plist=$(mktemp -t finder-prefs) || return 1
    defaults export com.apple.finder "$finder_plist"
    local view
    for view in StandardViewSettings FK_StandardViewSettings DesktopViewSettings TrashViewSettings; do
        /usr/libexec/PlistBuddy -c "Delete :${view}:IconViewSettings:arrangeBy" "$finder_plist" 2>/dev/null
        /usr/libexec/PlistBuddy -c "Add :${view}:IconViewSettings:arrangeBy string kind" "$finder_plist"
    done
    for view in StandardViewSettings FK_StandardViewSettings; do
        /usr/libexec/PlistBuddy -c "Delete :${view}:ExtendedListViewSettingsV2:sortColumn" "$finder_plist" 2>/dev/null
        /usr/libexec/PlistBuddy -c "Add :${view}:ExtendedListViewSettingsV2:sortColumn string kind" "$finder_plist"
    done
    _macos_finder_list_widths "$finder_plist"
    defaults import com.apple.finder "$finder_plist"
    rm -f "$finder_plist"
    # Folders opened before then keep their own saved view; fix those too.
    # The Finder restart at the end loads the patched views.
    python3 "$HOME/dotfiles/scripts/finder-fit-folders.py"

    # ============================================
    # SCREENSHOT SETTINGS
    # ============================================
    
    # Captures save to Downloads. target stays "file": "clipboard" would also
    # catch Cmd+Shift+5 recordings, which must land in Downloads.
    defaults write com.apple.screencapture location -string "${HOME}/Downloads"
    defaults write com.apple.screencapture target -string "file"

    # Cmd+Shift+3 (whole screen, hotkey 29) and Cmd+Shift+4 (selected area, hotkey 31)
    # copy to the clipboard; with Ctrl added (hotkeys 28, 30) they save a file.
    # Parameters: character, key code, modifiers (Cmd+Shift 1179648, Ctrl+Cmd+Shift 1441792).
    local hk_id hk_char hk_code hk_mods
    for hk_id hk_char hk_code hk_mods in \
        28 51 20 1441792  29 51 20 1179648 \
        30 52 21 1441792  31 52 21 1179648; do
        defaults write com.apple.symbolichotkeys AppleSymbolicHotKeys -dict-add "$hk_id" \
            "<dict><key>enabled</key><true/><key>value</key><dict><key>type</key><string>standard</string><key>parameters</key><array><integer>${hk_char}</integer><integer>${hk_code}</integer><integer>${hk_mods}</integer></array></dict></dict>"
    done
    /System/Library/PrivateFrameworks/SystemAdministration.framework/Resources/activateSettings -u

    # Screenshots: disable shadow around windows
    defaults write com.apple.screencapture disable-shadow -bool true

    # Screenshots: save in PNG format (better quality than JPG)
    defaults write com.apple.screencapture type -string "png"

    # Screenshots: disable floating thumbnail
    defaults write com.apple.screencapture show-thumbnail -bool false

    # Handoff on, so Universal Clipboard (copy on the iPhone, paste on the Mac) works
    defaults -currentHost write com.apple.coreservices.useractivityd ActivityAdvertisingAllowed -bool true
    defaults -currentHost write com.apple.coreservices.useractivityd ActivityReceivingAllowed -bool true

    # AirPlay Receiver off: unused, and it keeps ControlCenter listening on ports 5000 and 7000
    defaults -currentHost write com.apple.controlcenter AirplayReceiverEnabled -bool false

    # ============================================
    # KEYBOARD SETTINGS
    # ============================================
    
    # Keyboard: disable press-and-hold for keys in favor of key repeat
    # This allows keys to repeat when held down instead of showing accent menu
    defaults write NSGlobalDomain ApplePressAndHoldEnabled -bool false

    # Menu bar: hide the keyboard input-source menu
    defaults write com.apple.TextInputMenu visible -bool false

    # Menu bar: battery percentage beside the battery icon
    defaults -currentHost write com.apple.controlcenter BatteryShowPercentage -bool true

    # Menu bar: no Spotlight icon (Cmd+Space still opens Spotlight)
    defaults -currentHost write com.apple.Spotlight MenuItemHidden -int 1

    # Spotlight: show only apps and System Settings. macOS 26 lists the categories to
    # HIDE in EnabledPreferenceRules, despite the name (checked against a toggle made in
    # System Settings). Takes effect at the next login; System Settings applies it live.
    defaults write com.apple.Spotlight EnabledPreferenceRules -array \
        System.files System.folders System.iphoneApps System.menuItems Custom.relatedContents \
        com.apple.AddressBook com.apple.AppStore com.apple.Dictionary com.apple.MobileSMS \
        com.apple.Music com.apple.Notes com.apple.Photos com.apple.Safari com.apple.VoiceMemos \
        com.apple.calculator com.apple.clock com.apple.freeform com.apple.games com.apple.iBooksX \
        com.apple.iCal com.apple.iWork.Keynote com.apple.iWork.Numbers com.apple.iWork.Pages \
        com.apple.mail com.apple.mobilephone com.apple.news com.apple.podcasts \
        com.apple.reminders com.apple.shortcuts com.apple.tips net.whatsapp.WhatsApp
    
    # Keyboard: set fast but comfortable key repeat rate (2 = fast, 6 = default)
    defaults write NSGlobalDomain KeyRepeat -int 5
    
    # Keyboard: set short delay before key repeat starts (10 = shortest)
    defaults write NSGlobalDomain InitialKeyRepeat -int 25
    
    # Keyboard: enable full keyboard access for all controls
    # Allows Tab to work in modal dialogs, not just text fields
    defaults write NSGlobalDomain AppleKeyboardUIMode -int 3

    # Keyboard: pressing fn (globe) does nothing (0 = do nothing, 2 = emoji picker)
    defaults write com.apple.HIToolbox AppleFnUsageType -int 0
    
    # ============================================
    # TYPING / TEXT SETTINGS
    # ============================================
    
    # Typing: disable automatic capitalization
    defaults write NSGlobalDomain NSAutomaticCapitalizationEnabled -bool false
    
    # Typing: disable smart dashes (converts -- to em-dash)
    defaults write NSGlobalDomain NSAutomaticDashSubstitutionEnabled -bool false
    
    # Typing: disable automatic period substitution (double-space)
    defaults write NSGlobalDomain NSAutomaticPeriodSubstitutionEnabled -bool false
    
    # Typing: disable smart quotes (converts " to curly quotes)
    defaults write NSGlobalDomain NSAutomaticQuoteSubstitutionEnabled -bool false
    
    # Typing: disable auto-correct
    defaults write NSGlobalDomain NSAutomaticSpellingCorrectionEnabled -bool false
    
    # ============================================
    # UI / WINDOW SETTINGS
    # ============================================
    
    # UI: disable window animations globally
    defaults write -g NSAutomaticWindowAnimationsEnabled -bool false
    
    # UI: increase window resize speed for Cocoa applications
    defaults write NSGlobalDomain NSWindowResizeTime -float 0.001

    # UI: no full-screen toolbar slide; Mail sends and replies without animation
    defaults write -g NSToolbarFullScreenAnimationDuration -float 0
    defaults write com.apple.Mail DisableSendAnimations -bool true
    defaults write com.apple.Mail DisableReplyAnimations -bool true
    
    # UI: disable QuickLook panel animations
    defaults write -g QLPanelAnimationDuration -float 0
    
    # UI: expand save panel by default (shows sidebar, favorites)
    defaults write NSGlobalDomain NSNavPanelExpandedStateForSaveMode -bool true
    defaults write NSGlobalDomain NSNavPanelExpandedStateForSaveMode2 -bool true
    
    # UI: expand print panel by default
    defaults write NSGlobalDomain PMPrintingExpandedStateForPrint -bool true
    defaults write NSGlobalDomain PMPrintingExpandedStateForPrint2 -bool true
    
    # UI: always show scrollbars (not just when scrolling)
    defaults write NSGlobalDomain AppleShowScrollBars -string "Always"
    
    # UI: disable the over-the-top focus ring animation
    defaults write NSGlobalDomain NSUseAnimatedFocusRing -bool false
    
    # UI: reduce motion (disable animations)
    defaults write com.apple.universalaccess reduceMotion -bool true
    
    # UI: reduce transparency (better performance)
    defaults write com.apple.universalaccess reduceTransparency -bool true
    
    # UI: disable window manager (Stage Manager)
    defaults write com.apple.WindowManager GloballyEnabled -bool false

    # Desktop: no widgets on the desktop or in Stage Manager
    defaults write com.apple.WindowManager StandardHideWidgets -bool true
    defaults write com.apple.WindowManager StageManagerHideWidgets -bool true
    
    # ============================================
    # TRACKPAD SETTINGS
    # ============================================
    
    # Trackpad: no tap to click; a click needs a real press
    defaults write com.apple.AppleMultitouchTrackpad Clicking -bool false
    defaults write com.apple.driver.AppleBluetoothMultitouch.trackpad Clicking -bool false

    # Trackpad: tracking speed (System Settings scale 0-3; set on privmac 2026-11-27)
    defaults write NSGlobalDomain com.apple.trackpad.scaling -float 1
    defaults -currentHost write NSGlobalDomain com.apple.mouse.tapBehavior -int 0
    defaults write NSGlobalDomain com.apple.mouse.tapBehavior -int 0

    # Trackpad: no gestures; keep two-finger scroll and secondary click
    for domain in com.apple.AppleMultitouchTrackpad com.apple.driver.AppleBluetoothMultitouch.trackpad; do
        defaults write "$domain" TrackpadPinch -bool false
        defaults write "$domain" TrackpadRotate -bool false
        defaults write "$domain" TrackpadTwoFingerDoubleTapGesture -int 0
        defaults write "$domain" TrackpadTwoFingerFromRightEdgeSwipeGesture -int 0
        defaults write "$domain" TrackpadFiveFingerPinchGesture -int 0
        defaults write "$domain" TrackpadThreeFingerHorizSwipeGesture -int 0
        defaults write "$domain" TrackpadThreeFingerVertSwipeGesture -int 0
        defaults write "$domain" TrackpadThreeFingerTapGesture -int 0
        defaults write "$domain" TrackpadFourFingerHorizSwipeGesture -int 0
        defaults write "$domain" TrackpadFourFingerVertSwipeGesture -int 0
        defaults write "$domain" TrackpadFourFingerPinchGesture -int 0
    done
    defaults write com.apple.dock showMissionControlGestureEnabled -bool false
    defaults write com.apple.dock showAppExposeGestureEnabled -bool false
    defaults write com.apple.dock showLaunchpadGestureEnabled -bool false
    defaults write com.apple.dock showDesktopGestureEnabled -bool false
    defaults write NSGlobalDomain AppleEnableSwipeNavigateWithScrolls -bool false
    defaults write NSGlobalDomain com.apple.trackpad.forceClick -bool false

    # Magic Mouse: no gestures; scrolling stays
    for domain in com.apple.AppleMultitouchMouse com.apple.driver.AppleBluetoothMultitouch.mouse; do
        defaults write "$domain" MouseOneFingerDoubleTapGesture -int 0
        defaults write "$domain" MouseTwoFingerDoubleTapGesture -int 0
        defaults write "$domain" MouseTwoFingerHorizSwipeGesture -int 0
    done
    defaults write NSGlobalDomain AppleEnableMouseSwipeNavigateWithScrolls -bool false
    
    # ============================================
    # PHOTOS SETTINGS
    # ============================================
    
    # Photos: prevent from opening automatically when devices are plugged in
    defaults -currentHost write com.apple.ImageCapture disableHotPlug -bool true
    
    # ============================================
    # CHROME SETTINGS
    # ============================================
    
    # Chrome: disable backswipe on trackpad (prevents accidental navigation)
    defaults write com.google.Chrome AppleEnableSwipeNavigateWithScrolls -bool false
    defaults write com.google.Chrome.canary AppleEnableSwipeNavigateWithScrolls -bool false

    # Brave: disable backswipe on trackpad
    defaults write com.brave.Browser AppleEnableSwipeNavigateWithScrolls -bool false
    defaults write com.brave.Browser AppleEnableMouseSwipeNavigateWithScrolls -bool false
    
    # Chrome: use system-native print preview dialog
    defaults write com.google.Chrome DisablePrintPreview -bool true
    defaults write com.google.Chrome.canary DisablePrintPreview -bool true
    
    # Chrome: expand print dialog by default
    defaults write com.google.Chrome PMPrintingExpandedStateForPrint2 -bool true
    defaults write com.google.Chrome.canary PMPrintingExpandedStateForPrint2 -bool true
    
    # ============================================
    # VS CODE / VSCODIUM SETTINGS
    # ============================================
    
    # VS Code: disable smooth scrolling (better performance)
    defaults write com.microsoft.VSCode ApplePressAndHoldEnabled -bool false
    defaults write com.vscodium ApplePressAndHoldEnabled -bool false
    
    # VS Code: disable native full screen (use macOS full screen)
    defaults write com.microsoft.VSCode AppleWindowTabbingMode -string "manual"
    defaults write com.vscodium AppleWindowTabbingMode -string "manual"
    
    # ============================================
    # SPOTIFY SETTINGS
    # ============================================
    
    # Spotify: disable auto-start on login
    defaults write com.spotify.client AutoStart -bool false
    
    # ============================================
    # CONTAINERS (Colima replaced Docker Desktop 2026-07)
    # ============================================

    # Colima is on-demand by design: `colima start` / `colima stop`.
    # No login items or defaults to manage.
    
    # ============================================
    # SLACK SETTINGS
    # ============================================
    
    # Slack: disable spell checking
    defaults write com.tinyspeck.slackmacgap SpellCheckingEnabled -bool false
    
    # Slack: disable smart quotes and dashes
    defaults write com.tinyspeck.slackmacgap AutomaticQuoteSubstitutionEnabled -bool false
    defaults write com.tinyspeck.slackmacgap AutomaticDashSubstitutionEnabled -bool false
    
    # ============================================
    # RESTART AFFECTED APPLICATIONS
    # ============================================
    
    echo "Restarting affected applications..."
    
    # Restart Finder to apply changes
    killall Finder 2>/dev/null || true
    
    # Restart Dock to apply changes
    killall Dock 2>/dev/null || true
    
    # Restart SystemUIServer for some UI changes
    killall SystemUIServer 2>/dev/null || true
    killall TextInputMenuAgent 2>/dev/null || true
    killall ControlCenter 2>/dev/null || true
    killall Spotlight 2>/dev/null || true
    
    echo ""
    local result=0
    _macos_defaults_result || result=1
    echo ""
    echo "Some changes may require a logout/restart to take full effect."
    echo ""
    echo "Key changes:"
    echo "  • Dock auto-hides with immediate appearance (size: 66px)"
    echo "  • All hot corners disabled"
    echo "  • Finder opens to the home folder, Library folder visible"
    echo "  • Desktop icons hidden (clutter-free)"
    echo "  • No .DS_Store files on network/USB drives"
    echo "  • Screenshots saved to Downloads as PNG (no shadow)"
    echo "  • Fast key repeat, no press-and-hold"
    echo "  • Disabled auto-correct, smart quotes, auto-capitalization"
    echo "  • Reduced motion and transparency (better performance)"
    echo "  • Window animations disabled globally"
    echo "  • Stage Manager disabled"
    echo "  • Boot sound disabled"
    echo "  • Interface sound effects off"
    echo "  • No sound on volume change"
    echo "  • Alert volume 0%, background sounds volume 0"
    echo "  • Wi-Fi DNS: Cloudflare (1.1.1.1)"
    echo "  • Chrome backswipe disabled"
    echo "  • Photos won't auto-open on device connect"
    return $result
}

# Debloat macOS by removing unnecessary apps and disabling services
# WARNING: This function makes destructive changes. Review carefully before running.
# Apps can be re-downloaded from App Store if needed.
# Pinned Dock apps, left to right. Finder always stays first.
# Apps in /System/Applications cannot be deleted; they are only left out of the Dock.
MACOS_DOCK_APPS=(
    "/System/Applications/Calendar.app"
    "/System/Applications/Mail.app"
    "$HOME/Applications/WebCatalog Apps/Proton Mail.app"
    "/Applications/Standard Notes.app"
    "/Applications/WhatsApp.app"
    "/Applications/Telegram Desktop.app"
    "/Applications/Slack.app"
    "/Applications/Google Chrome.app"
    "/Applications/Brave Browser.app"
    "/Applications/Spotify.app"
    "/System/Applications/Utilities/Activity Monitor.app"
    "/Applications/Visual Studio Code.app"
    "/Applications/WezTerm.app"
)

# Finder sidebar favorites, in order; the same places as the archpc Dolphin sidebar.
MACOS_SIDEBAR=(
    "/Applications"
    "$HOME"
    "$HOME/logbook"
    "$HOME/dotfiles"
    "$HOME/Documents"
    "$HOME/Downloads"
    "$HOME/Pictures"
    "$HOME/Projects"
)

# Replace the Finder sidebar favorites with MACOS_SIDEBAR. Missing folders are skipped and named.
# Builds scripts/macos/finder-sidebar.c once into ~/.cache/dotfiles (needs the Command Line Tools).
macos-sidebar() {
    local src="$HOME/dotfiles/scripts/macos/finder-sidebar.c" bin="$HOME/.cache/dotfiles/finder-sidebar"
    if [[ ! -x "$bin" || "$src" -nt "$bin" ]]; then
        mkdir -p "${bin:h}"
        clang -framework CoreServices -framework CoreFoundation -o "$bin" "$src" || return 1
    fi
    local dir places=()
    for dir in "${MACOS_SIDEBAR[@]}"; do
        if [[ -d "$dir" ]]; then
            places+=("$dir")
        else
            echo "  skipped, missing: $dir"
        fi
    done
    "$bin" set "${places[@]}" && echo "✅ Finder sidebar set from MACOS_SIDEBAR"
}

# Apps opened at login; the same set archpc autostarts, plus Mac-only menu bar apps.
MACOS_LOGIN_ITEMS=(
    "/Applications/Filen.app"
    "/Applications/Standard Notes.app"
    "/Applications/Google Chrome.app"
    "/Applications/Bitwarden.app"
    "/Applications/LocalSend.app"
    "/Applications/Stats.app"
    "/Applications/Tailscale.app"
)

# Add MACOS_LOGIN_ITEMS as login items; existing ones and other items stay. Missing apps are named.
macos-login-items() {
    local app name
    for app in "${MACOS_LOGIN_ITEMS[@]}"; do
        name="${${app:t}%.app}"
        if [[ ! -d "$app" ]]; then
            echo "  skipped, not installed: $name"
            continue
        fi
        osascript -e "tell application \"System Events\" to if not (exists login item \"$name\") then make login item at end with properties {path:\"$app\", hidden:false}" >/dev/null \
            || echo "  could not add: $name"
    done
    echo "✅ Login items: $(osascript -e 'tell application "System Events" to get the name of every login item')"
}

# Restart the Dock and wait until the list of pinned apps is final: mod-count rises when a Dock saves a
# list. The new Dock does it about 4 s after its start. An old Dock that was itself just starting does
# it while it quits, with its old list, and then the new one has nothing left to save.
_macos_dock_restart() {
    local old_pid=$(pgrep -x Dock) old_count=$(defaults read com.apple.dock mod-count 2>/dev/null)
    local deadline=$(( SECONDS + 20 ))
    killall Dock 2>/dev/null
    until [[ -n "$(pgrep -x Dock)" && "$(pgrep -x Dock)" != "$old_pid" ]]; do
        (( SECONDS < deadline )) || return 1
        sleep 0.1
    done
    until [[ "$(defaults read com.apple.dock mod-count 2>/dev/null)" != "$old_count" ]]; do
        (( SECONDS < deadline )) || return 1
        sleep 0.1
    done
}

# Replace the Dock with MACOS_DOCK_APPS. Missing apps are skipped and named.
macos-dock() {
    if ! command -v dockutil >/dev/null 2>&1; then
        echo "dockutil missing: brew install dockutil" >&2
        return 1
    fi
    local app attempt shown installed=()
    for app in "${MACOS_DOCK_APPS[@]}"; do
        if [[ -d "$app" ]]; then
            installed+=("$app")
        else
            echo "  skipped, not installed: ${${app:t}%.app}"
        fi
    done
    # A Dock that is still relaunching (macos-defaults restarts it just before) can write its
    # old list over these edits, so check the result and redo it once.
    for attempt in 1 2; do
        dockutil --remove all --no-restart >/dev/null
        for app in "${installed[@]}"; do
            dockutil --add "$app" --no-restart >/dev/null
        done
        if ! _macos_dock_restart; then
            shown="an unknown number of"
            continue
        fi
        shown=$(defaults read com.apple.dock persistent-apps | grep -c '"tile-type"')
        if [[ "$shown" == "${#installed}" ]]; then
            echo "✅ Dock set from MACOS_DOCK_APPS"
            return 0
        fi
    done
    echo "❌ Dock not set: it shows $shown apps instead of ${#installed}. Run macos-dock again." >&2
    return 1
}

macos-debloat() {
    echo "⚠️  macOS Debloat - Destructive Operations"
    echo "=========================================="
    echo ""
    echo "This will:"
    echo "  • Remove optional Apple apps (re-downloadable from App Store)"
    echo "  • Disable non-essential background services"
    echo "  • Optionally clean Xcode dev files"
    echo ""
    echo "Protected services (will NOT be touched):"
    echo "  • Notification Center, Mail, Messages, iCloud"
    echo "  • System security services (trustd, securityd)"
    echo "  • Networking (mDNSResponder, apsd)"
    echo ""
    
    local confirm=n assume_yes=false
    [[ "${1:-}" == --yes ]] && assume_yes=true
    if [[ "$assume_yes" == true ]]; then
        confirm=y
    else
        echo -n "Continue? (y/N): "
        read confirm
    fi
    
    if [[ ! "$confirm" =~ ^[Yy]$ ]]; then
        echo "Cancelled."
        return 1
    fi
    
    echo ""
    echo "Starting debloat process..."
    echo ""

    # ============================================
    # APP REMOVAL (Re-downloadable from App Store)
    # ============================================
    
    echo "📦 Checking for removable Apple apps..."

    # When a macOS release bundles another app nobody uses, add its name here.
    local apps_to_remove=(
        "GarageBand.app"
        "iMovie.app"
        "Keynote.app"
        "Pages.app"
        "Numbers.app"
        "Keynote Creator Studio.app"
        "Pages Creator Studio.app"
        "Numbers Creator Studio.app"
        "TV.app"
        "Podcasts.app"
        "Home.app"
        "Stocks.app"
        "News.app"
        "Tips.app"
        "Freeform.app"
        "Chess.app"
        "Photo Booth.app"
        "VoiceMemos.app"
        "Books.app"
    )
    
    local removed_count=0
    for app in "${apps_to_remove[@]}"; do
        if [[ -d "/Applications/$app" ]]; then
            echo "  Removing: $app"
            if sudo rm -rf "/Applications/$app" && [[ ! -e "/Applications/$app" ]]; then
                removed_count=$((removed_count + 1))
            else
                echo "  Could not remove: $app" >&2
            fi
        fi
    done
    
    if [[ $removed_count -eq 0 ]]; then
        echo "  No removable apps found (already removed or not present)"
    else
        echo "  Removed $removed_count app(s)"
    fi
    
    echo ""

    # ============================================
    # SERVICE DISABLING (User-level only)
    # ============================================
    
    echo "🔧 Disabling non-essential background services..."
    
    # Tips app - shows "helpful" tips
    echo "  Disabling: Tips"
    launchctl disable gui/$(id -u)/com.apple.Tips 2>/dev/null || true
    
    # Game Center - gaming social features
    echo "  Disabling: Game Center"
    launchctl disable gui/$(id -u)/com.apple.gamed 2>/dev/null || true
    
    # Photo analysis - face detection, scene recognition
    echo "  Disabling: Photo Analysis"
    launchctl disable gui/$(id -u)/com.apple.photoanalysisd 2>/dev/null || true
    
    # Cloud photo daemon - if not using iCloud Photos
    echo "  Disabling: Cloud Photos"
    launchctl disable gui/$(id -u)/com.apple.cloudphotod 2>/dev/null || true
    
    # Siri - voice assistant
    echo "  Disabling: Siri"
    defaults write com.apple.Siri StatusMenuVisible -bool false
    defaults write com.apple.assistant.support "Assistant Enabled" -bool false
    launchctl disable gui/$(id -u)/com.apple.siri 2>/dev/null || true
    
    echo ""

    # ============================================
    # XCODE CLEANUP (Optional)
    # ============================================
    
    if [[ -d "$HOME/Library/Developer/Xcode" ]]; then
        echo "🛠️  Xcode cleanup detected"
        echo ""
        echo "The following can be safely cleaned:"
        echo "  1. DerivedData (build artifacts)"
        echo "  2. iOS DeviceSupport (old device debug symbols)"
        echo "  3. Unavailable simulators"
        echo ""
        
        local xcode_choice=n
        if [[ "$assume_yes" != true ]]; then
            echo -n "Run Xcode cleanup? (y/N): "
            read xcode_choice
        fi
        
        if [[ "$xcode_choice" =~ ^[Yy]$ ]]; then
            echo ""
            echo "Cleaning Xcode files..."
            
            # DerivedData - build artifacts, safe to delete
            if [[ -d "$HOME/Library/Developer/Xcode/DerivedData" ]]; then
                echo "  Cleaning DerivedData..."
                rm -rf "$HOME/Library/Developer/Xcode/DerivedData"/*
            fi
            
            # iOS DeviceSupport - debug symbols for old devices
            if [[ -d "$HOME/Library/Developer/Xcode/iOS DeviceSupport" ]]; then
                echo "  Cleaning old iOS DeviceSupport files..."
                # Remove version folders not modified in 30 days
                find "$HOME/Library/Developer/Xcode/iOS DeviceSupport" -mindepth 1 -maxdepth 1 -type d -mtime +30 -exec rm -rf {} + 2>/dev/null || true
            fi
            
            # Unavailable simulators
            if command -v xcrun &> /dev/null; then
                echo "  Removing unavailable simulators..."
                xcrun simctl delete unavailable 2>/dev/null || true
            fi
            
            echo "  Xcode cleanup complete"
        else
            echo "  Skipped Xcode cleanup"
        fi
    fi
    
    echo ""
    echo "✅ Debloat complete!"
    echo ""
    echo "Summary:"
    echo "  • Removed $removed_count optional Apple app(s)"
    echo "  • Disabled: Tips, Game Center, Photo Analysis, Cloud Photos, Siri"
    echo ""
    echo "To re-enable any service:"
    echo "  launchctl enable gui/\$(id -u)/com.apple.SERVICE"
    echo ""
    echo "To restore apps: Download from Mac App Store"
}

# Analyze system launchctl services (diagnostic only)
# This function provides advisory information about running services.
# It does NOT make any changes - review output and disable manually if desired.
macos-system-analysis() {
    echo "🔍 macOS System Analysis"
    echo "========================"
    echo ""
    echo "This will analyze system services and provide recommendations."
    echo "No changes will be made automatically."
    echo ""
    
    local confirm
    echo -n "Continue? (y/N): "
    read confirm
    
    if [[ ! "$confirm" =~ ^[Yy]$ ]]; then
        echo "Cancelled."
        return 1
    fi
    
    echo ""
    echo "Gathering system information..."
    echo ""

    # ============================================
    # USER SERVICES ANALYSIS
    # ============================================
    
    echo "📊 User Services (gui/$(id -u))"
    echo "--------------------------------"
    
    # Get list of user services
    local user_services=$(launchctl print gui/$(id -u) 2>/dev/null | grep -E "^\s+[0-9]+" | awk '{print $NF}' | sort -u)
    
    local apple_core=()
    local apple_optional=()
    local third_party=()
    
    while IFS= read -r service; do
        [[ -z "$service" ]] && continue
        
        if [[ "$service" == com.apple.* ]]; then
            # Classify Apple services
            case "$service" in
                # Core system - NEVER disable
                com.apple.WindowServer|com.apple.distnoted|com.apple.notificationcenterui|\
                com.apple.apsd|com.apple.cloudd|com.apple.mDNSResponder|\
                com.apple.trustd|com.apple.securityd|com.apple.identityservicesd|\
                com.apple.accountsd|com.apple.loginwindow|com.apple.dock|\
                com.apple.finder|com.apple.systemuiserver)
                    apple_core+=("$service")
                    ;;
                # Optional - can be reviewed
                *)
                    apple_optional+=("$service")
                    ;;
            esac
        else
            third_party+=("$service")
        fi
    done <<< "$user_services"
    
    echo ""
    echo "🔒 Apple Core Services (${#apple_core[@]}):"
    echo "   (Protected - do not disable)"
    for svc in "${apple_core[@]}"; do
        echo "     • $svc"
    done
    
    echo ""
    echo "⚙️  Apple Optional Services (${#apple_optional[@]}):"
    echo "   (Review these - some can be disabled)"
    
    # Highlight commonly disabled services
    for svc in "${apple_optional[@]}"; do
        local note=""
        case "$svc" in
            *gamed*) note=" ← Game Center (safe to disable if not gaming)" ;;
            *Tips*) note=" ← Tips app (safe to disable)" ;;
            *siri*) note=" ← Siri (safe to disable if not using voice)" ;;
            *photoanalysisd*) note=" ← Photo analysis (safe to disable)" ;;
            *cloudphotod*) note=" ← iCloud Photos (disable if not using iCloud Photos)" ;;
        esac
        echo "     • $svc$note"
    done
    
    echo ""
    echo "🔌 Third-Party Services (${#third_party[@]}):"
    for svc in "${third_party[@]}"; do
        echo "     • $svc"
    done
    
    echo ""

    # ============================================
    # SYSTEM SERVICES ANALYSIS (requires sudo)
    # ============================================
    
    echo "📊 System Services"
    echo "------------------"
    echo ""
    echo "Note: Full system service list requires sudo."
    echo "Run manually if needed: sudo launchctl print system"
    echo ""
    
    # Try to get system services without sudo (limited)
    local system_services=$(launchctl print system 2>/dev/null | head -50)
    
    if [[ -n "$system_services" ]]; then
        echo "System services (first 50 lines):"
        echo "$system_services"
    else
        echo "Unable to read system services without elevated privileges."
    fi
    
    echo ""

    # ============================================
    # RECOMMENDATIONS
    # ============================================
    
    echo "📋 Recommendations"
    echo "------------------"
    echo ""
    echo "Safe to disable (if not using):"
    echo "  • com.apple.gamed - Game Center social features"
    echo "  • com.apple.Tips - Help tips popup"
    echo "  • com.apple.photoanalysisd - Photo face/scene detection"
    echo "  • com.apple.cloudphotod - iCloud Photos sync"
    echo "  • com.apple.siri* - Voice assistant"
    echo ""
    echo "⚠️  NEVER disable these (will break system):"
    echo "  • WindowServer, distnoted, notificationcenterui"
    echo "  • apsd (push notifications), cloudd (iCloud)"
    echo "  • mDNSResponder (AirDrop, network discovery)"
    echo "  • trustd, securityd (security validation)"
    echo "  • identityservicesd, accountsd (sign-in)"
    echo ""
    echo "To disable a service:"
    echo "  launchctl disable gui/\$(id -u)/com.apple.SERVICE"
    echo ""
    echo "To re-enable:"
    echo "  launchctl enable gui/\$(id -u)/com.apple.SERVICE"
    echo ""
    echo "✅ Analysis complete. Review the list above and disable services manually."
}

# Export current macOS defaults to a shell script
# Useful for backing up or migrating settings to another Mac
# Usage: macos-defaults-export > ~/macos-settings-backup.sh
macos-defaults-export() {
    echo "#!/usr/bin/env zsh"
    echo "# macOS Defaults Export"
    echo "# Generated: $(date)"
    echo "# This script will restore your macOS system preferences"
    echo ""
    echo "set -euo pipefail"
    echo ""
    echo 'echo "Restoring macOS defaults..."'
    echo ""
    
    # System settings (require sudo)
    echo "# System settings (require sudo)"
    echo "sudo nvram SystemAudioVolume=\" \""
    sudo defaults read /Library/Preferences/com.apple.loginwindow AdminHostInfo >/dev/null 2>&1 && echo "sudo defaults write /Library/Preferences/com.apple.loginwindow AdminHostInfo HostName"
    
    echo ""
    
    # Dock settings
    echo "# Dock settings"
    defaults read com.apple.dock autohide >/dev/null 2>&1 && echo "defaults write com.apple.dock autohide -bool $(defaults read com.apple.dock autohide)"
    defaults read com.apple.dock autohide-delay >/dev/null 2>&1 && echo "defaults write com.apple.dock autohide-delay -float $(defaults read com.apple.dock autohide-delay)"
    defaults read com.apple.dock autohide-time-modifier >/dev/null 2>&1 && echo "defaults write com.apple.dock autohide-time-modifier -float $(defaults read com.apple.dock autohide-time-modifier)"
    defaults read com.apple.dock tilesize >/dev/null 2>&1 && echo "defaults write com.apple.dock tilesize -int $(defaults read com.apple.dock tilesize)"
    defaults read com.apple.dock show-process-indicators >/dev/null 2>&1 && echo "defaults write com.apple.dock show-process-indicators -bool $(defaults read com.apple.dock show-process-indicators)"
    defaults read com.apple.dock showhidden >/dev/null 2>&1 && echo "defaults write com.apple.dock showhidden -bool $(defaults read com.apple.dock showhidden)"
    defaults read com.apple.dock show-recents >/dev/null 2>&1 && echo "defaults write com.apple.dock show-recents -bool $(defaults read com.apple.dock show-recents)"
    defaults read com.apple.dock expose-animation-duration >/dev/null 2>&1 && echo "defaults write com.apple.dock expose-animation-duration -float $(defaults read com.apple.dock expose-animation-duration)"
    defaults read com.apple.dock mru-spaces >/dev/null 2>&1 && echo "defaults write com.apple.dock mru-spaces -bool $(defaults read com.apple.dock mru-spaces)"
    defaults read com.apple.dock mineffect >/dev/null 2>&1 && echo "defaults write com.apple.dock mineffect -string ${(qq)"$(defaults read com.apple.dock mineffect)"}"
    defaults read com.apple.dock minimize-to-application >/dev/null 2>&1 && echo "defaults write com.apple.dock minimize-to-application -bool $(defaults read com.apple.dock minimize-to-application)"
    defaults read com.apple.dock launchanim >/dev/null 2>&1 && echo "defaults write com.apple.dock launchanim -bool $(defaults read com.apple.dock launchanim)"
    defaults read com.apple.dock wvous-tl-corner >/dev/null 2>&1 && echo "defaults write com.apple.dock wvous-tl-corner -int $(defaults read com.apple.dock wvous-tl-corner)"
    defaults read com.apple.dock wvous-tl-modifier >/dev/null 2>&1 && echo "defaults write com.apple.dock wvous-tl-modifier -int $(defaults read com.apple.dock wvous-tl-modifier)"
    defaults read com.apple.dock wvous-tr-corner >/dev/null 2>&1 && echo "defaults write com.apple.dock wvous-tr-corner -int $(defaults read com.apple.dock wvous-tr-corner)"
    defaults read com.apple.dock wvous-tr-modifier >/dev/null 2>&1 && echo "defaults write com.apple.dock wvous-tr-modifier -int $(defaults read com.apple.dock wvous-tr-modifier)"
    defaults read com.apple.dock wvous-bl-corner >/dev/null 2>&1 && echo "defaults write com.apple.dock wvous-bl-corner -int $(defaults read com.apple.dock wvous-bl-corner)"
    defaults read com.apple.dock wvous-bl-modifier >/dev/null 2>&1 && echo "defaults write com.apple.dock wvous-bl-modifier -int $(defaults read com.apple.dock wvous-bl-modifier)"
    defaults read com.apple.dock wvous-br-corner >/dev/null 2>&1 && echo "defaults write com.apple.dock wvous-br-corner -int $(defaults read com.apple.dock wvous-br-corner)"
    defaults read com.apple.dock wvous-br-modifier >/dev/null 2>&1 && echo "defaults write com.apple.dock wvous-br-modifier -int $(defaults read com.apple.dock wvous-br-modifier)"
    
    echo ""
    
    # Finder settings
    echo "# Finder settings"
    defaults read com.apple.finder ShowPathbar >/dev/null 2>&1 && echo "defaults write com.apple.finder ShowPathbar -bool $(defaults read com.apple.finder ShowPathbar)"
    defaults read com.apple.finder ShowStatusBar >/dev/null 2>&1 && echo "defaults write com.apple.finder ShowStatusBar -bool $(defaults read com.apple.finder ShowStatusBar)"
    defaults read com.apple.finder _FXSortFoldersFirst >/dev/null 2>&1 && echo "defaults write com.apple.finder _FXSortFoldersFirst -bool $(defaults read com.apple.finder _FXSortFoldersFirst)"
    defaults read com.apple.finder FXDefaultSearchScope >/dev/null 2>&1 && echo "defaults write com.apple.finder FXDefaultSearchScope -string ${(qq)"$(defaults read com.apple.finder FXDefaultSearchScope)"}"
    defaults read com.apple.finder FXEnableExtensionChangeWarning >/dev/null 2>&1 && echo "defaults write com.apple.finder FXEnableExtensionChangeWarning -bool $(defaults read com.apple.finder FXEnableExtensionChangeWarning)"
    defaults read com.apple.finder DisableAllAnimations >/dev/null 2>&1 && echo "defaults write com.apple.finder DisableAllAnimations -bool $(defaults read com.apple.finder DisableAllAnimations)"
    defaults read com.apple.finder _FXShowPosixPathInTitle >/dev/null 2>&1 && echo "defaults write com.apple.finder _FXShowPosixPathInTitle -bool $(defaults read com.apple.finder _FXShowPosixPathInTitle)"
    defaults read com.apple.finder QuitMenuItem >/dev/null 2>&1 && echo "defaults write com.apple.finder QuitMenuItem -bool $(defaults read com.apple.finder QuitMenuItem)"
    defaults read com.apple.finder NewWindowTarget >/dev/null 2>&1 && echo "defaults write com.apple.finder NewWindowTarget -string ${(qq)"$(defaults read com.apple.finder NewWindowTarget)"}"
    defaults read com.apple.finder NewWindowTargetPath >/dev/null 2>&1 && echo "defaults write com.apple.finder NewWindowTargetPath -string ${(qq)"$(defaults read com.apple.finder NewWindowTargetPath)"}"
    defaults read com.apple.desktopservices DSDontWriteNetworkStores >/dev/null 2>&1 && echo "defaults write com.apple.desktopservices DSDontWriteNetworkStores -bool $(defaults read com.apple.desktopservices DSDontWriteNetworkStores)"
    defaults read com.apple.desktopservices DSDontWriteUSBStores >/dev/null 2>&1 && echo "defaults write com.apple.desktopservices DSDontWriteUSBStores -bool $(defaults read com.apple.desktopservices DSDontWriteUSBStores)"
    
    echo ""
    
    # Screenshot settings
    echo "# Screenshot settings"
    defaults read com.apple.screencapture location >/dev/null 2>&1 && echo "defaults write com.apple.screencapture location -string ${(qq)"$(defaults read com.apple.screencapture location)"}"
    defaults read com.apple.screencapture disable-shadow >/dev/null 2>&1 && echo "defaults write com.apple.screencapture disable-shadow -bool $(defaults read com.apple.screencapture disable-shadow)"
    defaults read com.apple.screencapture type >/dev/null 2>&1 && echo "defaults write com.apple.screencapture type -string ${(qq)"$(defaults read com.apple.screencapture type)"}"
    defaults read com.apple.screencapture target >/dev/null 2>&1 && echo "defaults write com.apple.screencapture target -string ${(qq)"$(defaults read com.apple.screencapture target)"}"
    defaults read com.apple.screencapture show-thumbnail >/dev/null 2>&1 && echo "defaults write com.apple.screencapture show-thumbnail -bool $(defaults read com.apple.screencapture show-thumbnail)"
    
    echo ""
    
    # Global settings (NSGlobalDomain)
    echo "# Global settings"
    defaults read NSGlobalDomain AppleShowAllExtensions >/dev/null 2>&1 && echo "defaults write NSGlobalDomain AppleShowAllExtensions -bool $(defaults read NSGlobalDomain AppleShowAllExtensions)"
    defaults read NSGlobalDomain ApplePressAndHoldEnabled >/dev/null 2>&1 && echo "defaults write NSGlobalDomain ApplePressAndHoldEnabled -bool $(defaults read NSGlobalDomain ApplePressAndHoldEnabled)"
    defaults read NSGlobalDomain KeyRepeat >/dev/null 2>&1 && echo "defaults write NSGlobalDomain KeyRepeat -int $(defaults read NSGlobalDomain KeyRepeat)"
    defaults read NSGlobalDomain InitialKeyRepeat >/dev/null 2>&1 && echo "defaults write NSGlobalDomain InitialKeyRepeat -int $(defaults read NSGlobalDomain InitialKeyRepeat)"
    defaults read NSGlobalDomain AppleKeyboardUIMode >/dev/null 2>&1 && echo "defaults write NSGlobalDomain AppleKeyboardUIMode -int $(defaults read NSGlobalDomain AppleKeyboardUIMode)"
    defaults read NSGlobalDomain NSAutomaticCapitalizationEnabled >/dev/null 2>&1 && echo "defaults write NSGlobalDomain NSAutomaticCapitalizationEnabled -bool $(defaults read NSGlobalDomain NSAutomaticCapitalizationEnabled)"
    defaults read NSGlobalDomain NSAutomaticDashSubstitutionEnabled >/dev/null 2>&1 && echo "defaults write NSGlobalDomain NSAutomaticDashSubstitutionEnabled -bool $(defaults read NSGlobalDomain NSAutomaticDashSubstitutionEnabled)"
    defaults read NSGlobalDomain NSAutomaticPeriodSubstitutionEnabled >/dev/null 2>&1 && echo "defaults write NSGlobalDomain NSAutomaticPeriodSubstitutionEnabled -bool $(defaults read NSGlobalDomain NSAutomaticPeriodSubstitutionEnabled)"
    defaults read NSGlobalDomain NSAutomaticQuoteSubstitutionEnabled >/dev/null 2>&1 && echo "defaults write NSGlobalDomain NSAutomaticQuoteSubstitutionEnabled -bool $(defaults read NSGlobalDomain NSAutomaticQuoteSubstitutionEnabled)"
    defaults read NSGlobalDomain NSAutomaticSpellingCorrectionEnabled >/dev/null 2>&1 && echo "defaults write NSGlobalDomain NSAutomaticSpellingCorrectionEnabled -bool $(defaults read NSGlobalDomain NSAutomaticSpellingCorrectionEnabled)"
    defaults read NSGlobalDomain NSWindowResizeTime >/dev/null 2>&1 && echo "defaults write NSGlobalDomain NSWindowResizeTime -float $(defaults read NSGlobalDomain NSWindowResizeTime)"
    defaults read NSGlobalDomain NSNavPanelExpandedStateForSaveMode >/dev/null 2>&1 && echo "defaults write NSGlobalDomain NSNavPanelExpandedStateForSaveMode -bool $(defaults read NSGlobalDomain NSNavPanelExpandedStateForSaveMode)"
    defaults read NSGlobalDomain NSNavPanelExpandedStateForSaveMode2 >/dev/null 2>&1 && echo "defaults write NSGlobalDomain NSNavPanelExpandedStateForSaveMode2 -bool $(defaults read NSGlobalDomain NSNavPanelExpandedStateForSaveMode2)"
    defaults read NSGlobalDomain PMPrintingExpandedStateForPrint >/dev/null 2>&1 && echo "defaults write NSGlobalDomain PMPrintingExpandedStateForPrint -bool $(defaults read NSGlobalDomain PMPrintingExpandedStateForPrint)"
    defaults read NSGlobalDomain PMPrintingExpandedStateForPrint2 >/dev/null 2>&1 && echo "defaults write NSGlobalDomain PMPrintingExpandedStateForPrint2 -bool $(defaults read NSGlobalDomain PMPrintingExpandedStateForPrint2)"
    defaults read NSGlobalDomain AppleShowScrollBars >/dev/null 2>&1 && echo "defaults write NSGlobalDomain AppleShowScrollBars -string ${(qq)"$(defaults read NSGlobalDomain AppleShowScrollBars)"}"
    defaults read NSGlobalDomain NSUseAnimatedFocusRing >/dev/null 2>&1 && echo "defaults write NSGlobalDomain NSUseAnimatedFocusRing -bool $(defaults read NSGlobalDomain NSUseAnimatedFocusRing)"
    defaults read NSGlobalDomain com.apple.mouse.tapBehavior >/dev/null 2>&1 && echo "defaults write NSGlobalDomain com.apple.mouse.tapBehavior -int $(defaults read NSGlobalDomain com.apple.mouse.tapBehavior)"
    
    echo ""
    
    # Trackpad
    echo "# Trackpad settings"
    defaults read com.apple.driver.AppleBluetoothMultitouch.trackpad Clicking >/dev/null 2>&1 && echo "defaults write com.apple.driver.AppleBluetoothMultitouch.trackpad Clicking -bool $(defaults read com.apple.driver.AppleBluetoothMultitouch.trackpad Clicking)"
    
    echo ""
    
    # Photos
    echo "# Photos settings"
    defaults read -currentHost com.apple.ImageCapture disableHotPlug >/dev/null 2>&1 && echo "defaults -currentHost write com.apple.ImageCapture disableHotPlug -bool $(defaults read -currentHost com.apple.ImageCapture disableHotPlug)"
    
    echo ""
    
    # Chrome
    echo "# Chrome settings"
    defaults read com.google.Chrome AppleEnableSwipeNavigateWithScrolls >/dev/null 2>&1 && echo "defaults write com.google.Chrome AppleEnableSwipeNavigateWithScrolls -bool $(defaults read com.google.Chrome AppleEnableSwipeNavigateWithScrolls)"
    defaults read com.google.Chrome.canary AppleEnableSwipeNavigateWithScrolls >/dev/null 2>&1 && echo "defaults write com.google.Chrome.canary AppleEnableSwipeNavigateWithScrolls -bool $(defaults read com.google.Chrome.canary AppleEnableSwipeNavigateWithScrolls)"
    defaults read com.google.Chrome DisablePrintPreview >/dev/null 2>&1 && echo "defaults write com.google.Chrome DisablePrintPreview -bool $(defaults read com.google.Chrome DisablePrintPreview)"
    defaults read com.google.Chrome.canary DisablePrintPreview >/dev/null 2>&1 && echo "defaults write com.google.Chrome.canary DisablePrintPreview -bool $(defaults read com.google.Chrome.canary DisablePrintPreview)"
    defaults read com.google.Chrome PMPrintingExpandedStateForPrint2 >/dev/null 2>&1 && echo "defaults write com.google.Chrome PMPrintingExpandedStateForPrint2 -bool $(defaults read com.google.Chrome PMPrintingExpandedStateForPrint2)"
    defaults read com.google.Chrome.canary PMPrintingExpandedStateForPrint2 >/dev/null 2>&1 && echo "defaults write com.google.Chrome.canary PMPrintingExpandedStateForPrint2 -bool $(defaults read com.google.Chrome.canary PMPrintingExpandedStateForPrint2)"
    
    echo ""
    
    # VS Code
    echo "# VS Code settings"
    defaults read com.microsoft.VSCode ApplePressAndHoldEnabled >/dev/null 2>&1 && echo "defaults write com.microsoft.VSCode ApplePressAndHoldEnabled -bool $(defaults read com.microsoft.VSCode ApplePressAndHoldEnabled)"
    defaults read com.vscodium ApplePressAndHoldEnabled >/dev/null 2>&1 && echo "defaults write com.vscodium ApplePressAndHoldEnabled -bool $(defaults read com.vscodium ApplePressAndHoldEnabled)"
    defaults read com.microsoft.VSCode AppleWindowTabbingMode >/dev/null 2>&1 && echo "defaults write com.microsoft.VSCode AppleWindowTabbingMode -string ${(qq)"$(defaults read com.microsoft.VSCode AppleWindowTabbingMode)"}"
    defaults read com.vscodium AppleWindowTabbingMode >/dev/null 2>&1 && echo "defaults write com.vscodium AppleWindowTabbingMode -string ${(qq)"$(defaults read com.vscodium AppleWindowTabbingMode)"}"
    
    echo ""
    
    # Spotify
    echo "# Spotify settings"
    defaults read com.spotify.client AutoStart >/dev/null 2>&1 && echo "defaults write com.spotify.client AutoStart -bool $(defaults read com.spotify.client AutoStart)"
    defaults read com.spotify.client DisableHardwareAcceleration >/dev/null 2>&1 && echo "defaults write com.spotify.client DisableHardwareAcceleration -bool $(defaults read com.spotify.client DisableHardwareAcceleration)"
    
    echo ""
    
    # Containers (Colima, on-demand — no defaults to export)
    echo "# Containers: colima (no persisted defaults)"
    
    echo ""
    
    # Slack
    echo "# Slack settings"
    defaults read com.tinyspeck.slackmacgap SpellCheckingEnabled >/dev/null 2>&1 && echo "defaults write com.tinyspeck.slackmacgap SpellCheckingEnabled -bool $(defaults read com.tinyspeck.slackmacgap SpellCheckingEnabled)"
    defaults read com.tinyspeck.slackmacgap AutomaticQuoteSubstitutionEnabled >/dev/null 2>&1 && echo "defaults write com.tinyspeck.slackmacgap AutomaticQuoteSubstitutionEnabled -bool $(defaults read com.tinyspeck.slackmacgap AutomaticQuoteSubstitutionEnabled)"
    defaults read com.tinyspeck.slackmacgap AutomaticDashSubstitutionEnabled >/dev/null 2>&1 && echo "defaults write com.tinyspeck.slackmacgap AutomaticDashSubstitutionEnabled -bool $(defaults read com.tinyspeck.slackmacgap AutomaticDashSubstitutionEnabled)"
    
    echo ""
    echo 'echo "Restarting affected applications..."'
    echo "killall Finder 2>/dev/null || true"
    echo "killall Dock 2>/dev/null || true"
    echo "killall SystemUIServer 2>/dev/null || true"
    echo ""
    echo 'echo "✅ macOS defaults restored!"'
}

# Disable notification sounds for macOS apps listed in System Settings.
# Uses Accessibility automation, skips locked or MDM-managed apps, and
# supports dry-run and exact-name exclusions.
macos-disable-notification-sounds() {
    local script_path="${DOTFILES_DIR:-$HOME/dotfiles}/scripts/macos-disable-notification-sounds.sh"

    if [[ ! -x "$script_path" ]]; then
        echo "❌ Script not found or not executable: $script_path"
        return 1
    fi

    "$script_path" "$@"
}

# Hide every app's notifications from Notification Center (banners still show).
macos-disable-notification-center() {
    "${DOTFILES_DIR:-$HOME/dotfiles}/scripts/bin/notification-center-off" "$@"
}



# Tracked app settings (config/macos-apps): `macos-app-settings apply [--dry-run]`,
# or `macos-app-settings export DOMAIN` after changing an app's settings by hand.
macos-app-settings() {
    python3 "$HOME/dotfiles/scripts/macos-app-settings.py" "$@"
}
