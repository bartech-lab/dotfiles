# Sourced from ~/.zshenv so every zsh invocation gets it, including
# non-interactive agent shells that never read .zshrc.
#
# Wraps git to switch back to the default branch after a finished push.
# See docs/functions.md. Disable for one command: GIT_AUTOSWITCH_OFF=1 git push
if [[ -x "$HOME/dotfiles/scripts/bin/git-autoswitch" ]]; then
  git() { "$HOME/dotfiles/scripts/bin/git-autoswitch" "$@" }
fi

# Wraps gh to pick the work or personal GitHub account. See scripts/bin/gh-account.
if [[ -x "$HOME/dotfiles/scripts/bin/gh-account" ]]; then
  gh() { "$HOME/dotfiles/scripts/bin/gh-account" "$@" }
fi

# Commands run over ssh and by agent tools read only ~/.zshenv, so they missed ~/.local/bin (claude,
# ops tools) and, on macOS, Homebrew. Put them first, as .zshrc does, so they get the same tools
# (Homebrew python3, not the old /usr/bin one).
typeset -U path
[[ -d "$HOME/.local/bin" ]] && path=("$HOME/.local/bin" $path)
[[ -d /opt/homebrew/bin ]] && path=(/opt/homebrew/bin $path)
