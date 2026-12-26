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
# In an agent's session the git and gh wrappers come before them: a program that calls git or gh must
# meet the publish gate there. Not for ssh commands and jobs, which get no switch of the branch.
[[ -n $CLAUDECODE$ANTIGRAVITY_AGENT ]] && path=("$HOME/dotfiles/scripts/shims" $path)

# macOS over SSH: the login keychain is locked there, so `claude` said "Not logged in". Use the
# one-year token of cc-relay (renew: `claude setup-token`, then `zshenv-key CC_RELAY_OAUTH_TOKEN`).
# It is read from the file because ~/.zshenv sources this file before its own exports.
if [[ $OSTYPE == darwin* && -n $SSH_CONNECTION && -z $CLAUDE_CODE_OAUTH_TOKEN ]]; then
  export CLAUDE_CODE_OAUTH_TOKEN="$(sed -nE "s/^[[:space:]]*export[[:space:]]+CC_RELAY_OAUTH_TOKEN=['\"]?([^'\"[:space:]]+).*/\1/p" ~/.zshenv | tail -1)"
  [[ -n $CLAUDE_CODE_OAUTH_TOKEN ]] || unset CLAUDE_CODE_OAUTH_TOKEN
fi
