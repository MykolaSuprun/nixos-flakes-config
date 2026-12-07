{
  mkWeztermConfig = _: ''
    local wezterm = require("wezterm")
    local config = wezterm.config_builder()

    -- Tab bar
    config.hide_tab_bar_if_only_one_tab = true
    config.use_fancy_tab_bar = false
    config.tab_bar_at_bottom = true
    config.tab_max_width = 32

    -- Appearance
    config.window_decorations = "NONE"
    config.window_background_opacity = 1
    config.display_pixel_geometry = "RGB"
    config.freetype_load_target = "Light"
    config.window_padding = {
      left = 2,
      right = 2,
      top = 0,
      bottom = 0,
    }

    config.font_size = 10
    config.font = wezterm.font({
      family = "JetBrainsMono Nerd Font",
      weight = "Medium",
      harfbuzz_features = { "calt=1", "clig=1", "liga=1" },
    })

    config.initial_rows = 60
    config.initial_cols = 200
    config.window_close_confirmation = "NeverPrompt"

    config.enable_wayland = true
    config.enable_kitty_graphics = true
    config.enable_kitty_keyboard = true
    config.send_composed_key_when_left_alt_is_pressed = false
    config.front_end = "WebGpu"

    config.term = "wezterm"
    config.set_environment_variables = {
      TERM = "wezterm",
      COLORTERM = "truecolor",
    }

    return config
  '';
}
