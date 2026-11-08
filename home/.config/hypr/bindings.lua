-- Keep only your personal keybinding overrides here. Add new bindings or
-- unbind defaults before replacing them.

-- See current bindings and descriptions:
--   omarchy menu keybindings --print

-- To disable every Omarchy default binding, set this in
-- ~/.config/hypr/hyprland.lua before require("default.hypr.omarchy"), then add
-- only the bindings you want below:
--   omarchy_default_bindings = false

-- To disable all preinstalled app/webapp bindings, set:
--   omarchy_preinstalled_bindings = false

-- Add a new binding.
-- o.bind("SUPER + SHIFT + R", "SSH", "alacritty -e ssh your-server")

-- Change an existing binding by unbinding it first, then binding the key again.
-- This example changes SUPER+SPACE from the launcher to the Omarchy root menu.
-- hl.unbind("SUPER + SPACE")
-- o.bind("SUPER + SPACE", "Omarchy menu", "omarchy-menu toggle root")

-- Disable a default binding without replacing it.
-- hl.unbind("SUPER + SHIFT + B")

-- Logitech MX Keys examples:
-- o.bind("SUPER + SHIFT + S", nil, "omarchy-capture-screenshot")
-- o.bind("SUPER + H", nil, "voxtype record toggle")
-- o.bind("SUPER + PERIOD", nil, "omarchy-shell shell toggle omarchy.emojis")

-- SUPER+SHIFT+S is bound to the Google Maps web app by default.
o.rebind("SUPER + SHIFT + S", "Screenshot to clipboard", "omarchy-capture-screenshot smart copy")

-- Swap the launcher menus: Super+Space goes straight to apps, Super+Alt+Space
-- opens the full Omarchy menu (settings, themes, etc).
o.rebind("SUPER + SPACE", "Apps menu", "omarchy-menu toggle apps")
o.rebind("SUPER + ALT + SPACE", "Omarchy menu", "omarchy-menu toggle")

-- Move window to workspace without following it
for workspace = 1, 10 do
  local key = "SUPER + SHIFT + code:" .. tostring(workspace + 9)
  o.rebind(key, "Move window to workspace " .. workspace,
    hl.dsp.window.move({ workspace = tostring(workspace), follow = false }))
end

hl.unbind("SUPER + SHIFT + Q")
hl.unbind("SUPER + SHIFT + T")
hl.unbind("SUPER + CTRL + N")
-- Must stay lower-case: xkbcommon has no "COMMA" keysym.
hl.unbind("SUPER + comma")
hl.unbind("SUPER + ALT + comma")
hl.unbind("SUPER + CTRL + ALT + comma")
