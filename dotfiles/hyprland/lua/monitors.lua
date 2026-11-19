-- Physical roles and layouts are generated once from hyprconf.monitorProfile.
local loaded, profile = pcall(require, "monitor-profile")
if not loaded then
	if not tostring(profile):find("module 'monitor%-profile' not found") then
		error("MonitorProfile: could not load the generated profile: " .. tostring(profile))
	end
	return { main = nil, secondary = nil }
end
if type(profile) ~= "table" then
	error("MonitorProfile: the generated profile must be a table")
end
if profile.schemaVersion ~= nil and profile.schemaVersion ~= 1 then
	error("MonitorProfile: schemaVersion must be 1")
end
if profile.monitors ~= nil and type(profile.monitors) ~= "table" then
	error("MonitorProfile: monitors must be a table")
end

local roles = {}
for _, role in ipairs({ "primary", "secondary" }) do
	if profile[role] ~= nil and type(profile[role]) ~= "table" then
		error("MonitorProfile: monitor records must be tables")
	end
	if type(profile[role]) == "table" then
		roles[role] = profile[role]
	end
end
for role, record in pairs(profile.monitors or {}) do
	if type(role) ~= "string" or not role:match("^[A-Za-z][A-Za-z0-9_-]*$") or roles[role] ~= nil then
		error("MonitorProfile: monitor role is invalid or duplicated")
	end
	roles[role] = record
end

local result = { main = nil, secondary = nil }
local layout_fields = { "mode", "position", "scale", "transform", "bitdepth", "vrr" }
local owned_fields = { output = true, disabled = true }
for _, key in ipairs(layout_fields) do
	owned_fields[key] = true
end

local function connector(value)
	return type(value) == "string" and #value <= 64 and value:match("^[A-Za-z][A-Za-z0-9_-]*$")
end
local function selector(value)
	return type(value) == "string"
		and #value <= 256
		and not value:find("[%c]")
		and (connector(value) or value:sub(1, 5) == "desc:" and value:sub(6):match("%S"))
end
local function validate_extras(record)
	if type(record) ~= "table" or record.hyprland ~= nil and type(record.hyprland) ~= "table" then
		error("MonitorProfile: monitor records and compositor extras must be tables")
	end
	for key in pairs(record.hyprland or {}) do
		if owned_fields[key] then
			error("MonitorProfile: compositor extras cannot override " .. key)
		end
	end
end
for role, record in pairs(roles) do
	validate_extras(record)
	if
		record.selector ~= nil and not selector(record.selector)
		or record.connector ~= nil and not connector(record.connector)
	then
		error("MonitorProfile: monitor selector or connector is invalid")
	end
	if record.inputs ~= nil then
		if type(record.inputs) ~= "table" or next(record.inputs) == nil then
			error("MonitorProfile: inputs must be a nonempty table")
		end
		local names = {}
		for input, path in pairs(record.inputs) do
			validate_extras(path)
			if path.selector ~= nil then
				error("MonitorProfile: selectors belong to physical monitor records, not input paths")
			end
			if
				type(input) ~= "string"
				or not record.selector and not connector(path.connector)
				or path.connector ~= nil and not connector(path.connector)
				or path.connectorType ~= nil and type(path.connectorType) ~= "string"
			then
				error("MonitorProfile: input path is invalid")
			end
			table.insert(names, input)
		end
		table.sort(names)
		record.defaultInput = record.defaultInput or (role == "primary" and "dp-1" or names[1])
		if type(record.defaultInput) ~= "string" or not record.inputs[record.defaultInput] then
			error("MonitorProfile: defaultInput must name an existing path")
		end
	elseif record.defaultInput ~= nil or not record.selector and not connector(record.connector) then
		error("MonitorProfile: output-only records require a selector or connector")
	end
	if record.devices ~= nil and type(record.devices) ~= "table" then
		error("MonitorProfile: monitor devices must be a list")
	end
	for _, device in pairs(record.devices or {}) do
		if type(device) ~= "table" or type(device.name) ~= "string" or device.name == "" then
			error("MonitorProfile: monitor devices require a name")
		end
	end
end

local function runtime_state()
	local state = {}
	local runtime = os.getenv("XDG_RUNTIME_DIR")
	if not runtime then
		return state
	end
	local file = io.open(runtime .. "/qs-flow-displays/monitor-state", "r")
	if file then
		for line in file:lines() do
			local key, value = line:match("^([%w_%-]+)=(.*)$")
			if key then
				state[key] = value
			end
		end
		file:close()
	end
	local boot = io.open("/proc/sys/kernel/random/boot_id", "r")
	local boot_id = boot and boot:read("*l") or nil
	if boot then
		boot:close()
	end
	return boot_id and state.boot_id == boot_id and state or {}
end

local function role_state(state, role)
	local expected = (profile._identities or {})[role]
	return expected and expected ~= "" and state[role .. "_identity"] == expected
end

local function matches(monitor, selector)
	selector = selector and selector:match("^%s*(.-)%s*$")
	if not selector or selector == "" then
		return false
	end
	if selector:sub(1, 5) == "desc:" then
		local prefix = selector:sub(6):match("^%s*(.-)%s*$")
		return prefix ~= "" and (monitor.description or ""):sub(1, #prefix) == prefix
	end
	return monitor.name == selector
end

local function active_output(record, inventory)
	local active = {}
	for _, monitor in ipairs(inventory) do
		if monitor.enabled then
			for _, path in pairs(record.inputs or { local_output = record }) do
				local selector = record.selector
				local type_matches = not path.connectorType
					or monitor.name:sub(1, #path.connectorType + 1) == path.connectorType .. "-"
				if
					type_matches
					and (selector and matches(monitor, selector) or not selector and monitor.name == path.connector)
				then
					active[monitor.name] = true
				end
			end
		end
	end
	local target, count = nil, 0
	for name in pairs(active) do
		target, count = name, count + 1
	end
	return count == 1 and target or nil
end

local resolve_profile
local function refresh_bindings()
	local inventory = hl.get_monitors({ all = true })
	local _, blocked = resolve_profile(inventory)
	local changed = false
	for role, key in pairs({ primary = "main", secondary = "secondary" }) do
		local record = roles[role]
		local output = record and not blocked[role] and active_output(record, inventory)
		-- During handover both paths may exist, and powered-off roles have none.
		-- Keep the preceding binding until the compositor has one active target.
		if blocked[role] and result[key] ~= nil then
			result[key], changed = nil, true
		elseif output and output ~= result[key] then
			result[key], changed = output, true
		end
	end
	if changed and result.onBindingsChanged then
		result.onBindingsChanged()
	end
end

local function resolve(record, path, inventory)
	local selector = record.selector
	local candidates = {}
	for _, monitor in ipairs(inventory) do
		local type_matches = not path.connectorType
			or monitor.name:sub(1, #path.connectorType + 1) == path.connectorType .. "-"
		if
			type_matches
			and (selector and matches(monitor, selector) or not selector and monitor.name == path.connector)
		then
			table.insert(candidates, monitor.name)
		end
	end
	-- A hint cannot override a wrong identity or ambiguous physical matches.
	return #candidates == 1 and candidates[1] or nil, #candidates
end

local function overlapping_selectors(left, right)
	if not left or not right then
		return false
	end
	if left:sub(1, 5) == "desc:" and right:sub(1, 5) == "desc:" then
		left = left:sub(6):match("^%s*(.-)%s*$")
		right = right:sub(6):match("^%s*(.-)%s*$")
		return left:sub(1, #right) == right or right:sub(1, #left) == left
	end
	return left == right
end

resolve_profile = function(inventory)
	local outputs, blocked, claims, names, bootstrap = {}, {}, {}, {}, {}
	for role, record in pairs(roles) do
		outputs[role] = {}
		table.insert(names, role)
		for input, path in pairs(record.inputs or { local_output = record }) do
			local output, count = resolve(record, path, inventory)
			if count > 1 then
				blocked[role] = true
			end
			if not output and not record.inputs and count == 0 then
				output = record.selector or record.connector
				bootstrap[role] = true
			end
			if output then
				outputs[role][input] = output
				local preceding = claims[output]
				if preceding and (preceding.role ~= role or preceding.input ~= input) then
					blocked[role], blocked[preceding.role] = true, true
				else
					claims[output] = { role = role, input = input }
				end
			end
		end
	end
	-- Persistent rules for absent panels must not overlap another physical role.
	for index, role in ipairs(names) do
		for peer = index + 1, #names do
			local other = names[peer]
			if #inventory == 0 or bootstrap[role] or bootstrap[other] then
				if overlapping_selectors(roles[role].selector, roles[other].selector) then
					blocked[role], blocked[other] = true, true
				end
			end
		end
	end
	return outputs, blocked
end

local function rule(record, path, output, enabled)
	local value = { output = output, disabled = not enabled }
	for _, field in ipairs(layout_fields) do
		if path[field] ~= nil then
			value[field] = path[field]
		elseif record[field] ~= nil then
			value[field] = record[field]
		end
	end
	for _, extras in ipairs({ record.hyprland or {}, path.hyprland or {} }) do
		for key, field in pairs(extras) do
			if owned_fields[key] then
				error("MonitorProfile: compositor extras cannot override " .. key)
			end
			value[key] = field
		end
	end
	return value
end

local function apply_profile()
	local inventory = hl.get_monitors({ all = true })
	local state = runtime_state()
	local resolved, blocked = resolve_profile(inventory)
	for role, record in pairs(roles) do
		if blocked[role] then
			if role == "primary" then
				result.main = nil
			elseif role == "secondary" then
				result.secondary = nil
			end
		else
			local owned = role_state(state, role)
			local external = owned and state[role .. "_external"] == "true"
			local enabled = record.enabled ~= false
			if owned and state[role .. "_enabled"] ~= nil then
				enabled = state[role .. "_enabled"] ~= "false"
			end
			enabled = enabled and not external
			local output
			if record.inputs then
				local selected = owned and state[role .. "_input"] or record.defaultInput
				if not record.inputs[selected] then
					selected = record.defaultInput
				end
				output = resolved[role][selected]
				-- Only an explicit external choice may retire paths without a local target.
				if output or external then
					for input, path in pairs(record.inputs) do
						local connector = resolved[role][input]
						if connector then
							hl.monitor(rule(record, path, connector, enabled and input == selected))
						end
					end
				end
			else
				output = resolved[role].local_output
				if output then
					hl.monitor(rule(record, record, output, enabled))
				end
			end
			if role == "primary" then
				result.main = output or record.selector
			elseif role == "secondary" then
				result.secondary = output or record.selector
			end
			for _, device in ipairs(record.devices or {}) do
				local binding = {}
				for key, value in pairs(device) do
					binding[key] = value
				end
				binding.output = output or record.selector
				if binding.output then
					hl.device(binding)
				end
			end
		end
	end
end

apply_profile()
-- Initial configuration can precede monitor creation. Resolve once at startup;
-- hotplug and runtime input/power policy remain owned by the display backend.
hl.on("hyprland.start", apply_profile)
-- These callbacks update future workspace bindings only. They never reconcile
-- monitor power, layout or physical input selection against backend operations.
hl.on("monitor.added", refresh_bindings)
hl.on("monitor.removed", refresh_bindings)
hl.on("monitor.layout_changed", refresh_bindings)

return result
