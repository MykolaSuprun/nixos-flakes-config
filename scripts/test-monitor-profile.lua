local source, workspace_source = assert(arg[1]), assert(arg[2])
local original_open, original_getenv = io.open, os.getenv
local total = 0
local last_calls = {}

local function copy(value)
	if type(value) ~= "table" then
		return value
	end
	local out = {}
	for key, child in pairs(value) do
		out[key] = copy(child)
	end
	return out
end

local profile = {
	primary = {
		selector = "desc:ASUS",
		defaultInput = "dp-2",
		inputs = {
			["dp-2"] = { connector = "DP-1", connectorType = "DP", mode = "3440x1440@165", bitdepth = 10 },
			["hdmi-1"] = { connector = "HDMI-A-2", connectorType = "HDMI-A", mode = "3440x1440@99.98", bitdepth = 8 },
		},
	},
	secondary = { selector = "desc:ARZOPA", connector = "DP-5", mode = "2560x1600@60", scale = 1.6 },
	_identities = { primary = "primary-identity", secondary = "secondary-identity" },
}
local inventory = {
	{ name = "DP-1", description = "Unrelated display", enabled = true },
	{ name = "DP-3", description = "ASUS DP serial", enabled = true },
	{ name = "HDMI-A-2", description = "ASUS HDMI serial", enabled = false },
	{ name = "DP-5", description = "ARZOPA serial", enabled = true },
}

local function run(definition, rows, state, load_workspaces)
	local calls, devices, bindings, callbacks = {}, {}, {}, {}
	last_calls = calls
	local current = rows
	package.loaded["monitor-profile"], package.loaded["lua/monitors"] = nil, nil
	package.preload["monitor-profile"] = definition and function()
		return definition
	end or nil
	io.open = function(path, mode)
		local value
		if path == "/test/runtime/qs-flow-displays/monitor-state" then
			value = state
		elseif path == "/proc/sys/kernel/random/boot_id" then
			value = "current-boot\n"
		else
			return original_open(path, mode)
		end
		if not value then
			return nil
		end
		return {
			lines = function()
				return value:gmatch("([^\n]+)")
			end,
			read = function()
				return value:match("([^\n]+)")
			end,
			close = function() end,
		}
	end
	os.getenv = function(name)
		return name == "XDG_RUNTIME_DIR" and "/test/runtime" or original_getenv(name)
	end
	hl = {
		get_monitors = function(options)
			assert(options.all)
			return current
		end,
		monitor = function(value)
			table.insert(calls, value)
		end,
		device = function(value)
			table.insert(devices, value)
		end,
		workspace_rule = function(value)
			table.insert(bindings, value)
		end,
		on = function(event, callback)
			callbacks[event] = callbacks[event] or {}
			table.insert(callbacks[event], callback)
		end,
	}
	local result = dofile(source)
	if load_workspaces then
		package.loaded["lua/monitors"] = result
		dofile(workspace_source)
	end
	return {
		model = result,
		calls = calls,
		devices = devices,
		bindings = bindings,
		event = function(event, next_rows)
			current = next_rows
			for _, callback in ipairs(callbacks[event] or {}) do
				callback()
			end
		end,
	}
end
local function output(result, name)
	for _, rule in ipairs(result.calls) do
		if rule.output == name then
			return rule
		end
	end
end
local function check(name, test)
	test()
	total = total + 1
	print("PASS " .. name)
end

check("fresh boot resolves physical identity and ignores a reused connector hint", function()
	local r = run(copy(profile), copy(inventory), nil, true)
	assert(r.model.main == "DP-3" and r.model.secondary == "DP-5")
	assert(not output(r, "DP-3").disabled and output(r, "DP-3").mode == "3440x1440@165")
	assert(output(r, "HDMI-A-2").disabled and output(r, "HDMI-A-2").bitdepth == 8)
	assert(not output(r, "DP-1"))
	assert(r.bindings[1].monitor == "DP-3" and r.bindings[11].monitor == "DP-5")
end)
check("matching boot and identity preserve HDMI intent", function()
	local r = run(
		copy(profile),
		copy(inventory),
		"boot_id=current-boot\nprimary_identity=primary-identity\nprimary_input=hdmi-1\nprimary_enabled=true\n"
	)
	assert(output(r, "DP-3").disabled and not output(r, "HDMI-A-2").disabled)
	assert(r.model.main == "HDMI-A-2")
end)
check("external source intent keeps all local paths off for primary and named roles", function()
	local definition = copy(profile)
	definition.monitors = {
		dock = {
			selector = "desc:Dock panel",
			defaultInput = "dp-1",
			inputs = {
				["dp-1"] = { connector = "DP-9", connectorType = "DP", mode = "1920x1080@60" },
			},
		},
	}
	definition._identities.dock = "dock-identity"
	local rows = copy(inventory)
	table.insert(rows, { name = "DP-9", description = "Dock panel serial", enabled = true })
	local state =
		"boot_id=current-boot\nprimary_identity=primary-identity\nprimary_input=dp-2\nprimary_enabled=true\nprimary_external=true\ndock_identity=dock-identity\ndock_input=dp-1\ndock_enabled=true\ndock_external=true\n"
	local r = run(copy(definition), rows, state)
	assert(output(r, "DP-3").disabled and output(r, "HDMI-A-2").disabled and output(r, "DP-9").disabled)
	assert(r.model.main == "DP-3", "future bindings retain the last local target")
	local missing = { copy(rows[3]), copy(rows[4]), copy(rows[5]) }
	local absent = run(copy(definition), missing, state)
	assert(output(absent, "HDMI-A-2").disabled and output(absent, "DP-9").disabled)
end)
check("external intent with a stale identity cannot disable a new primary", function()
	local r = run(
		copy(profile),
		copy(inventory),
		"boot_id=current-boot\nprimary_identity=old-monitor\nprimary_input=dp-2\nprimary_external=true\nprimary_enabled=true\n"
	)
	assert(not output(r, "DP-3").disabled and output(r, "HDMI-A-2").disabled)
end)
for label, state in pairs({
	previous_boot = "boot_id=old-boot\nprimary_identity=primary-identity\n",
	changed_identity = "boot_id=current-boot\nprimary_identity=other-monitor\n",
	legacy_alias = "boot_id=current-boot\n",
}) do
	check(label .. " cannot replay stale input or disabled state", function()
		local r = run(copy(profile), copy(inventory), state .. "primary_input=hdmi-1\nprimary_enabled=false\n")
		assert(not output(r, "DP-3").disabled and output(r, "HDMI-A-2").disabled)
	end)
end
check("layout-only changes retain input ownership", function()
	local changed = copy(profile)
	changed.primary.inputs["hdmi-1"].position = "100x200"
	local r =
		run(changed, copy(inventory), "boot_id=current-boot\nprimary_identity=primary-identity\nprimary_input=hdmi-1\n")
	assert(not output(r, "HDMI-A-2").disabled and output(r, "HDMI-A-2").position == "100x200")
end)
check("common record layout applies to paths while explicit path values win", function()
	local changed = copy(profile)
	changed.primary.mode, changed.primary.scale, changed.primary.bitdepth = "1920x1080@60", 1.25, 10
	changed.primary.inputs["dp-2"].mode, changed.primary.inputs["dp-2"].bitdepth = nil, nil
	local r = run(changed, copy(inventory))
	assert(output(r, "DP-3").mode == "1920x1080@60" and output(r, "DP-3").scale == 1.25)
	assert(output(r, "HDMI-A-2").mode == "3440x1440@99.98" and output(r, "HDMI-A-2").bitdepth == 8)
end)
check("overlapping physical roles cannot share output, devices or future bindings", function()
	local changed = copy(profile)
	changed.primary.selector = "desc:Fixture"
	changed.primary.devices = { { name = "Primary touch" } }
	changed.secondary.selector = "desc:Fixture Panel"
	changed.secondary.devices = { { name = "Secondary touch" } }
	local shared = { { name = "DP-8", description = "Fixture Panel serial", enabled = true } }
	for _, rows in ipairs({ shared, {} }) do
		local r = run(copy(changed), rows, nil, true)
		assert(#r.calls == 0 and #r.devices == 0 and not r.model.main and not r.model.secondary)
		local bindings = #r.bindings
		r.event("monitor.added", shared)
		r.event("monitor.layout_changed", shared)
		r.event("hyprland.start", shared)
		assert(#r.calls == 0 and #r.devices == 0 and #r.bindings == bindings)
		assert(not r.model.main and not r.model.secondary)
	end
end)
check("ambiguous identity cannot use a matching connector hint or retire the working link", function()
	local rows = copy(inventory)
	rows[1].description = "ASUS second unit"
	local r = run(copy(profile), rows)
	assert(not output(r, "DP-1") and not output(r, "DP-3") and not output(r, "HDMI-A-2"))
end)
check("a uniquely identified secondary can move from DP to HDMI", function()
	local rows = copy(inventory)
	rows[4].name = "HDMI-A-9"
	local r = run(copy(profile), rows)
	assert(r.model.secondary == "HDMI-A-9" and not output(r, "DP-5"))
	assert(output(r, "HDMI-A-9").mode == "2560x1600@60")
end)
check("missing target leaves an existing HDMI path untouched", function()
	local r = run(copy(profile), { copy(inventory[3]), copy(inventory[4]) })
	assert(not output(r, "HDMI-A-2"))
end)
check("selector-only laptop panels preserve HDR and resolved touch output", function()
	local panels = {
		primary = { selector = "desc:Samsung", mode = "2880x1800@120", scale = 1.5 },
		secondary = {
			selector = "desc:BOE",
			mode = "2880x864@120",
			hyprland = { cm = "hdr", sdrbrightness = 1.4 },
			devices = { { name = "Touch", output = "wrong" } },
		},
	}
	local r = run(
		panels,
		{ { name = "eDP-9", description = "Samsung panel" }, { name = "eDP-2", description = "BOE panel" } }
	)
	assert(r.model.main == "eDP-9" and r.model.secondary == "eDP-2")
	assert(
		output(r, "eDP-2").cm == "hdr" and output(r, "eDP-2").sdrbrightness == 1.4 and r.devices[1].output == "eDP-2"
	)
end)
check("initial missing monitor objects resolve at compositor start", function()
	local r = run(copy(profile), {}, nil, true)
	assert(not output(r, "DP-1"))
	r.event("hyprland.start", copy(inventory))
	assert(r.model.main == "DP-3" and not output(r, "DP-3").disabled and r.bindings[#r.bindings].monitor == "DP-5")
end)
check("late laptop panels already have persistent layout rules before hotplug", function()
	local panels = {
		primary = { selector = "desc:Samsung", mode = "2880x1800@120", scale = 1.5 },
		secondary = { selector = "desc:BOE", mode = "2880x864@120", scale = 1.5, hyprland = { cm = "hdr" } },
	}
	local rows = { { name = "eDP-9", description = "Samsung panel", enabled = true } }
	local r = run(panels, rows, nil, true)
	assert(output(r, "desc:BOE").mode == "2880x864@120" and output(r, "desc:BOE").cm == "hdr")
	local writes = #r.calls
	table.insert(rows, { name = "eDP-2", description = "BOE panel", enabled = true })
	r.event("monitor.added", rows)
	assert(r.model.secondary == "eDP-2" and #r.calls == writes)
	assert(r.bindings[#r.bindings].monitor == "eDP-2")
end)
check("handover events update future workspace bindings without hardware reconciliation", function()
	local rows = copy(inventory)
	local r =
		run(copy(profile), rows, "boot_id=current-boot\nprimary_identity=primary-identity\nprimary_input=dp-2\n", true)
	local writes, initial_rules = #r.calls, #r.bindings
	rows[3].enabled = true
	r.event("monitor.added", rows)
	assert(r.model.main == "DP-3" and #r.bindings == initial_rules)
	rows[2].enabled = false
	r.event("monitor.removed", rows)
	assert(r.model.main == "HDMI-A-2" and #r.calls == writes and #r.bindings == initial_rules + 10)
	assert(r.bindings[#r.bindings].monitor == "HDMI-A-2")
	r.event("monitor.layout_changed", rows)
	assert(#r.calls == writes and #r.bindings == initial_rules + 10)
end)
for _, key in ipairs({ "output", "disabled", "mode", "position", "scale", "transform", "bitdepth", "vrr" }) do
	check("compositor extras cannot override " .. key, function()
		local changed = copy(profile)
		changed.primary.hyprland = { [key] = "unsafe" }
		local ok, message = pcall(run, changed, copy(inventory))
		assert(not ok and tostring(message):find("cannot override " .. key))
		assert(#last_calls == 0)
	end)
end
for label, mutate in pairs({
	schema = function(value)
		value.schemaVersion = 2
	end,
	default_input = function(value)
		value.primary.defaultInput = "hdmi-2"
	end,
	empty_inputs = function(value)
		value.primary.inputs = {}
	end,
	malformed_record = function(value)
		value.primary = "invalid"
	end,
	malformed_roles = function(value)
		value.monitors = { { selector = "desc:Another" } }
	end,
	invalid_selector = function(value)
		value.primary.selector = "desc:   "
	end,
	path_selector = function(value)
		value.primary.inputs["dp-2"].selector = "desc:Unrelated"
	end,
	device = function(value)
		value.secondary.devices = { false }
	end,
}) do
	check("invalid " .. label .. " fails before monitor writes", function()
		local changed = copy(profile)
		mutate(changed)
		local ok, message = pcall(run, changed, copy(inventory))
		assert(not ok and tostring(message):find("MonitorProfile:"))
		assert(#last_calls == 0)
	end)
end
check("missing generated profile leaves standalone automatic discovery", function()
	local r = run(nil, copy(inventory))
	assert(r.model.main == nil and r.model.secondary == nil and #r.calls == 0)
end)
io.open, os.getenv = original_open, original_getenv
print("Monitor profile: " .. total .. " renderer cases passed")
