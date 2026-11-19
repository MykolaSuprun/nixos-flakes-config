-- Load monitor descriptors so workspace→monitor assignments stay in sync.
local monitors = require("lua/monitors")
local bound_primary, bound_secondary
local function bind_monitors()
	-- Workspaces 1–10 on the primary role; 11–14 on the secondary role.
	if monitors.main and monitors.main ~= bound_primary then
		for i = 1, 10 do
			hl.workspace_rule({
				workspace = tostring(i),
				monitor = monitors.main,
				default = (i == 1) or nil,
			})
		end
		bound_primary = monitors.main
	end
	if monitors.secondary and monitors.secondary ~= bound_secondary then
		for i = 11, 14 do
			hl.workspace_rule({ workspace = tostring(i), monitor = monitors.secondary })
		end
		bound_secondary = monitors.secondary
	end
end

bind_monitors()
monitors.onBindingsChanged = bind_monitors
hl.on("hyprland.start", bind_monitors)

-- on-created-empty launchers
hl.workspace_rule({ workspace = "11", on_created_empty = "pidof obsidian || uwsm app obsidian" })
