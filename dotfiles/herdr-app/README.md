# Herdr desktop configuration

`myconf.herdrApp.enable` links the Catppuccin themes and the `nixconf-prefix`
mod into Herdr's desktop configuration. It merges `keys.patch.json` and
`settings.patch.json` into the app's own writable files during activation.
Unmanaged keys and settings are retained. The first changed version of each
existing file is saved as `keys.json.nixconf-before-migration` or
`settings.json.nixconf-before-migration` in `~/.config/herdr-app/`.

This is a migration of preferences, not running processes or TUI workspaces:
the old Herdr server and its `~/.config/herdr/config.toml` remain separate.

The mod adapts the upstream Apache-2.0 tmux-prefix example. `Ctrl+E` opens
the prefix popup; press `Ctrl+E` again to send that key to the terminal.
Pane and tab navigation, splits, zoom, and workspace navigation follow the
existing Herdr TUI configuration where desktop commands have equivalents.
Direct `Alt+Shift+H/J/K/L` and `Alt+Shift+I/U` work without the prefix.
`Ctrl+E`, then `?` expands the binding list. `Ctrl+E`, then `q` closes the
desktop window; herdr-core keeps its terminals running.

The desktop app's searchable picker stands in for the old TUI plugin
bindings (`w`, `t`, `a`, `g`, `f`, `Shift+O` after the prefix, and
`Ctrl+Shift+E`). It is not the preview grid, jump-code popup, or the old
project picker. Agent number selection uses `agents()` order, which can
differ from the visible agent list's sorting. Resize mode, keyboard copy
mode, edit scrollback, plugin actions and automatic agent conversation
restore have no equivalent in this migration. Desktop themes follow the
system appearance unless the app already has an explicit appearance or a
per-layout theme choice.

Herdr applies these files live. Validate the mod in a desktop session with
`herdr-app check dotfiles/herdr-app/mods/nixconf-prefix`, then try its popup
and commands in the app. If needed, Herdr's built-in recovery shortcut is
`Ctrl+Alt+Shift+Escape`. To revert the persistent migration, disable the
`myconf.herdrApp` flag and restore the two backup files after reviewing any
later changes; the app owns its runtime state and may have changed it since.

Theme assets are adapted from `lluchkaa/herdr-app` under MIT; the original
copyright and license are in `themes/LICENSE.catppuccin`. The mod's upstream
license is in `mods/nixconf-prefix/LICENSE`.

The `myconf.ovis.enable` option installs the separately packaged Ovis CLI.
`ovis tui` attaches to the selected herdr-core session and reads the existing
Herdr TUI key configuration. The package defaults the optional Ovis web
server to `herdr-core`, disables telemetry and automatic updates by default,
and does not start a server or expose a port at login. Use `ovis start` only
when the web client is wanted; its default address is `127.0.0.1:7317`.
The selected core can be changed using `HC_SESSION` or `HC_SOCKET`. Ovis and
the desktop app have separate layout ownership rules; test layout changes in
an unused session before relying on interchangeability.
