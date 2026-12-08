local function is_windows()
  return package.config:sub(1, 1) == "\\"
end

-- Minimal wezterm stub.
local wezterm_stub = {
  target_triple = is_windows() and "x86_64-pc-windows-msvc" or "x86_64-unknown-linux-gnu",
  emit = function() end,
  log_warn = function() end,
  mux = {
    set_active_workspace = function() end,
  },
}
_G.wezterm = wezterm_stub
package.preload["wezterm"] = function()
  return wezterm_stub
end

-- Stub file_io and capture the path passed to load_json so we can assert
-- on what get_file_path (a local function) actually produced.
local last_load_path
local fake_files = {}
local restored
package.preload["resurrect.workspace_state"] = function()
  return {
    restore_workspace = function()
      restored = last_load_path
    end,
  }
end
package.preload["resurrect.tab_state"] = function()
  return { default_on_pane_restore = function() end }
end
package.preload["resurrect.file_io"] = function()
  return {
    load_json = function(path)
      last_load_path = path
      return {}
    end,
    write_state = function() end,
    write_file = function() end,
    read_file = function(path)
      if fake_files[path] == nil then
        return false, "Could not open file: " .. path
      end
      return true, fake_files[path]
    end,
  }
end

local search_paths = {
  -- repo root
  "./plugin/?.lua",
  "./plugin/?/init.lua",
  "./plugin/?/?.lua",
  -- when cwd is plugin/resurrect
  "../../plugin/?.lua",
  "../../plugin/?/init.lua",
  "../../plugin/?/?.lua",
}

package.path = table.concat(search_paths, ";") .. ";" .. package.path

local state_manager = require("resurrect.state_manager")

local sep = is_windows() and "\\" or "/"
local base = is_windows()
  and ((os.getenv("TEMP") or os.getenv("TMP") or "C:\\Temp") .. "\\resurrect_sm_test")
  or "/tmp/resurrect_sm_test"

-- get_file_path is a local function and cannot be called directly.
-- These tests exercise it via load_state(), which passes its return value
-- straight to file_io.load_json() with no intervening transformation.
describe("state_manager path construction (via load_state)", function()
  before_each(function()
    last_load_path = nil
    state_manager.save_state_dir = base
  end)

  it("separates save_state_dir and type with a path separator", function()
    state_manager.load_state("myworkspace", "workspace")
    assert.equals(base .. sep .. "workspace" .. sep .. "myworkspace.json", last_load_path)
  end)

  it("replaces path separator characters in file names with +", function()
    state_manager.load_state("foo" .. sep .. "bar", "workspace")
    assert.equals(base .. sep .. "workspace" .. sep .. "foo+bar.json", last_load_path)
  end)

  it("replaces reserved characters : [ ] ? / in file names with +", function()
    state_manager.load_state("name:with[reserved]chars?and/slashes", "window")
    assert.equals(
      base .. sep .. "window" .. sep .. "name+with+reserved+chars+and+slashes.json",
      last_load_path
    )
  end)
end)

describe("save_state_dir trailing separators", function()
  local real_remove = os.remove

  after_each(function()
    os.remove = real_remove
    state_manager.save_state_dir = base
  end)

  for label, suffix in pairs({ none = "", one = sep, several = sep .. sep }) do
    it("joins with exactly one separator when the directory ends with " .. label, function()
      state_manager.save_state_dir = base .. suffix
      state_manager.load_state("proj", "workspace")
      assert.equals(base .. sep .. "workspace" .. sep .. "proj.json", last_load_path)

      local removed = {}
      os.remove = function(path)
        removed[#removed + 1] = path
        return true
      end
      state_manager.delete_state("workspace" .. sep .. "proj.json")
      assert.same({ last_load_path, last_load_path .. ".bak" }, removed)
    end)
  end
end)

describe("resurrect_on_gui_startup", function()
  local current = base .. sep .. "current_state"
  local default_json = base .. sep .. "workspace" .. sep .. "default.json"

  before_each(function()
    fake_files = {}
    restored = nil
    last_load_path = nil
    state_manager.save_state_dir = base
  end)

  it("restores the workspace named in current_state, with LF or CRLF", function()
    for _, content in ipairs({ "default\nworkspace", "default\r\nworkspace" }) do
      restored = nil
      fake_files[current] = content
      assert.is_true((state_manager.resurrect_on_gui_startup()))
      assert.equals(default_json, restored)
    end
  end)

  it("falls back to current_state.bak when current_state was zero-filled by a crash", function()
    fake_files[current] = string.rep("\0", 18)
    fake_files[current .. ".bak"] = "default\r\nworkspace"
    assert.is_true((state_manager.resurrect_on_gui_startup()))
    assert.equals(default_json, restored)
  end)

  it("fails visibly, without restoring, when neither copy is readable", function()
    fake_files[current] = string.rep("\0", 18)
    local ok, err = state_manager.resurrect_on_gui_startup()
    assert.is_false(ok)
    assert.matches("No readable current_state", err)
    assert.is_nil(restored)
  end)
end)
