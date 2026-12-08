#!/bin/bash

sudo -v

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/scripts/utils.sh" "$@"

"$SCRIPT_DIR/scripts/generate-gpg-key.sh" "$@"
"$SCRIPT_DIR/scripts/generate-ssh-key.sh" "$@"
"$SCRIPT_DIR/scripts/write-ssh-config.sh" "$@"
"$SCRIPT_DIR/scripts/set-symlinks.sh" "$@"
"$SCRIPT_DIR/scripts/write-git-config.sh" "$@"

BACKGROUNDS="$DOTFILES_DIR/backgrounds"
THEME_NAME="$(cat "$HOME/.local/state/omarchy/current/theme.name" 2>/dev/null)"
OMARCHY_BACKGROUNDS="$HOME/.config/omarchy/backgrounds/$THEME_NAME"

if [[ -z "$THEME_NAME" ]]; then
  log "Warning: No current Omarchy theme, skipping background sync"
elif [[ -d "$BACKGROUNDS" ]] && [[ -n "$(ls -A "$BACKGROUNDS" 2>/dev/null)" ]]; then
  mkdir -p "$OMARCHY_BACKGROUNDS"
  rsync -a --delete "$BACKGROUNDS/" "$OMARCHY_BACKGROUNDS/"
  omarchy-theme-bg-cache 2>/dev/null || true
else
  log "Warning: Backgrounds directory empty or missing, skipping sync"
fi

CHROME_POLICIES="/etc/opt/chrome/policies/managed"
execute sudo mkdir -p "$CHROME_POLICIES"

# Rewrites on any difference, not just when missing, so switching between
# work and personal runs actually flips the policies on an existing machine.
write_chrome_policy() {
  local content
  content="$(cat)"
  [[ -r "$1" && "$(cat "$1")" == "$content" ]] && return
  # cp would inherit stdin's 0600 mode, leaving the policy unreadable to Chrome.
  execute sudo install -m 644 /dev/stdin "$1" <<< "$content"
}

# Extension IDs: uBlock Lite, 1Password, React DevTools
write_chrome_policy "$CHROME_POLICIES/extensions.json" <<EOF
{
  "ExtensionInstallForcelist": [
    "ddkjiahejlhfcafbddmgiahcphecmpfh",
    "aeblfdkhhhdcdjpifhhbdiojplfjncoa",
    "fmkadmapgofadopljbjfkapdkoienihi"
  ]
}
EOF

# 1Password isn't installed on work machines, so Chrome's own manager fills in.
write_chrome_policy "$CHROME_POLICIES/policy.json" <<EOF
{
  "PasswordManagerEnabled": $WORK
}
EOF

log "Files setup."
