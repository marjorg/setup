#!/bin/bash

# GTK keeps these in dconf, not a file, so they can't be symlinked.
FILE_CHOOSER_SETTINGS=(
  "org.gtk.gtk4.Settings.FileChooser show-hidden true"
  "org.gtk.gtk4.Settings.FileChooser sort-directories-first true"
)

post_install() {
  if ! command -v gsettings >/dev/null 2>&1; then
    log "gsettings not found, skipping file chooser settings"
    return
  fi

  for setting in "${FILE_CHOOSER_SETTINGS[@]}"; do
    read -r schema key value <<<"$setting"

    if [[ "$(gsettings get "$schema" "$key" 2>/dev/null)" == "$value" ]]; then
      debug "$schema $key is already $value. Skipping."
      continue
    fi

    log "Setting $schema $key to $value"
    gsettings set "$schema" "$key" "$value" || log "Failed to set $schema $key"
  done
}
