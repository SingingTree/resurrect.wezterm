local wezterm = require("wezterm") --[[@as Wezterm]] --- this type cast invokes the LSP module for Wezterm
local file_io = require("resurrect.file_io")
local utils = require("resurrect.utils")

local pub = {}

---Joins a relative path onto save_state_dir with exactly one separator. Users may set the
---directory with or without a trailing separator, so callers must not concatenate it directly.
---@param relative string
---@return string
local function in_save_dir(relative)
	local trailing = utils.is_windows and "[/\\]+$" or "/+$"
	local dir = pub.save_state_dir:gsub(trailing, "")
	return dir .. utils.separator .. relative
end

---@param file_name string
---@param type string
---@param opt_name string?
---@return string
local function get_file_path(file_name, type, opt_name)
	if opt_name then
		file_name = opt_name
	end
	local safe_name = file_name:gsub("[" .. utils.separator .. ":%[%]?/]", "+")
	return in_save_dir(type .. utils.separator .. safe_name .. ".json")
end

---save state to a file
---@param state workspace_state | window_state | tab_state
---@param opt_name? string
function pub.save_state(state, opt_name)
	if state.window_states then
		file_io.write_state(get_file_path(state.workspace, "workspace", opt_name), state, "workspace")
	elseif state.tabs then
		file_io.write_state(get_file_path(state.title, "window", opt_name), state, "window")
	elseif state.pane_tree then
		file_io.write_state(get_file_path(state.title, "tab", opt_name), state, "tab")
	end
end

---Reads a file with the state
---@param name string
---@param type string
---@return table
function pub.load_state(name, type)
	wezterm.emit("resurrect.state_manager.load_state.start", name, type)
	local json = file_io.load_json(get_file_path(name, type))
	if not json then
		wezterm.emit("resurrect.error", "Invalid json: " .. get_file_path(name, type))
		return {}
	end
	wezterm.emit("resurrect.state_manager.load_state.finished", name, type)
	return json
end

---Saves the stater after interval in seconds
---@param opts? { interval_seconds: integer?, save_workspaces: boolean?, save_windows: boolean?, save_tabs: boolean? }
function pub.periodic_save(opts)
	if opts == nil then
		opts = { save_workspaces = true }
	end
	if opts.interval_seconds == nil then
		opts.interval_seconds = 60 * 15
	end
	wezterm.time.call_after(opts.interval_seconds, function()
		wezterm.emit("resurrect.state_manager.periodic_save.start", opts)
		if opts.save_workspaces then
			pub.save_state(require("resurrect.workspace_state").get_workspace_state())
		end

		if opts.save_windows then
			for _, gui_win in ipairs(wezterm.gui.gui_windows()) do
				local mux_win = gui_win:mux_window()
				local title = mux_win:get_title()
				if title ~= "" and title ~= nil then
					pub.save_state(require("resurrect.window_state").get_window_state(mux_win))
				end
			end
		end

		if opts.save_tabs then
			for _, gui_win in ipairs(wezterm.gui.gui_windows()) do
				local mux_win = gui_win:mux_window()
				for _, mux_tab in ipairs(mux_win:tabs()) do
					local title = mux_tab:get_title()
					if title ~= "" and title ~= nil then
						pub.save_state(require("resurrect.tab_state").get_tab_state(mux_tab))
					end
				end
			end
		end

		wezterm.emit("resurrect.state_manager.periodic_save.finished", opts)
		pub.periodic_save(opts)
	end)
end

---Writes the current state name and type
---@param name string
---@param type string
---@return boolean
---@return string|nil
function pub.write_current_state(name, type)
	local file_path = in_save_dir("current_state")
	local suc, err = file_io.write_file_with_backup(file_path, string.format("%s\n%s", name, type))
	return suc, err
end

local current_state_types = { workspace = true, window = true, tab = true }

---Parses a current_state file, rejecting content a crash could leave behind
---(an empty file, or one zero-filled to its original length).
---@param file_path string
---@return string|nil name
---@return string|nil type
local function read_current_state(file_path)
	local suc, content = file_io.read_file(file_path)
	if not suc or not content then
		return nil, nil
	end
	local name, type = content:match("^([^\r\n]+)\r?\n([^\r\n]+)")
	if not name or not current_state_types[type] or name:find("\0", 1, true) then
		return nil, nil
	end
	return name, type
end

---callback for resurrecting workspaces on startup
---@return boolean
---@return string|nil
function pub.resurrect_on_gui_startup()
	local file_path = in_save_dir("current_state")
	local suc, err = pcall(function()
		local name, type = read_current_state(file_path)
		if not name then
			name, type = read_current_state(file_path .. ".bak")
			if name then
				wezterm.log_warn("resurrect: " .. file_path .. " is missing or corrupt; using its backup")
			end
		end
		if not name then
			error("No readable current_state at " .. file_path .. " or its backup")
		end
		if type == "workspace" then
			require("resurrect.workspace_state").restore_workspace(pub.load_state(name, type), {
				spawn_in_workspace = true,
				relative = true,
				restore_text = true,
				on_pane_restore = require("resurrect.tab_state").default_on_pane_restore,
			})
			wezterm.mux.set_active_workspace(name)
		end
	end)
	if not suc then
		wezterm.log_warn("resurrect: nothing restored on startup: " .. tostring(err))
	end
	return suc, err
end

---@param file_path string
function pub.delete_state(file_path)
	wezterm.emit("resurrect.state_manager.delete_state.start", file_path)
	local path = in_save_dir(file_path)
	local success = os.remove(path)
	-- Without this, loading the deleted state would fall back to its backup.
	os.remove(path .. ".bak")
	if not success then
		wezterm.emit("resurrect.error", "Failed to delete state: " .. path)
		wezterm.log_error("Failed to delete state: " .. path)
	end
	wezterm.emit("resurrect.state_manager.delete_state.finished", file_path)
end

--- Merges user-supplied options with default options
--- @param user_opts encryption_opts
function pub.set_encryption(user_opts)
	require("resurrect.file_io").set_encryption(user_opts)
end

---Changes the directory to save the state to
---@param directory string
function pub.change_state_save_dir(directory)
	local types = { "workspace", "window", "tab" }
	for _, type in ipairs(types) do
		utils.ensure_folder_exists(directory .. "/" .. type)
	end
	pub.save_state_dir = directory
end

function pub.set_max_nlines(max_nlines)
	require("resurrect.pane_tree").max_nlines = max_nlines
end

return pub
