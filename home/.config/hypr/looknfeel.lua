-- Change the default Omarchy look'n'feel.

-- https://wiki.hypr.land/Configuring/Basics/Variables/#general
hl.config({
  general = {
    -- No gaps between windows.
    gaps_in = 2,
    gaps_out = 0,

    col = {
      active_border = { colors = { "rgba(4a6ab7ff)", "rgba(7b5ab7ff)" }, angle = 45 },
      inactive_border = "rgba(414868ff)",
    },
  },

  -- https://wiki.hypr.land/Configuring/Basics/Variables/#decoration
  decoration = {
    -- Use round window corners.
    rounding = 2,
  },
})

hl.env("HYPRCURSOR_SIZE", "20")
hl.env("XCURSOR_SIZE", "20")

-- Stop apps from yanking focus (and the workspace) when they request activation.
-- They mark themselves urgent instead.
hl.config({
  misc = {
    focus_on_activate = false,
  },
})

-- Opt another application in to Omarchy's standard transparency.
-- Find its class with: hyprctl clients
-- o.transparent_window("my-app")
-- o.transparent_window("my-app", "0.9 0.85") -- Custom active/inactive opacity.
