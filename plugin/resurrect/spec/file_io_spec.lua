local function is_windows()
  return package.config:sub(1, 1) == "\\"
end

-- Minimal wezterm stub. json_parse accepts only an object literal, which is
-- enough to tell a real save from the empty or zero-filled file a crash leaves.
local warnings = {}
local wezterm_stub = {
  target_triple = is_windows() and "x86_64-pc-windows-msvc" or "x86_64-unknown-linux-gnu",
  emit = function() end,
  log_warn = function(msg)
    table.insert(warnings, msg)
  end,
  log_error = function() end,
  json_encode = function(t)
    return '{"v":"' .. t.v .. '"}'
  end,
  json_parse = function(s)
    local v = s:match('^{"v":"([^"]*)"}$')
    if not v then
      error("invalid json")
    end
    return { v = v }
  end,
}
_G.wezterm = wezterm_stub
package.preload["wezterm"] = function()
  return wezterm_stub
end

package.path = table.concat({
  "./plugin/?.lua",
  "./plugin/?/init.lua",
  "../../plugin/?.lua",
  "../../plugin/?/init.lua",
}, ";") .. ";" .. package.path

local file_io = require("resurrect.file_io")

local sep = is_windows() and "\\" or "/"
local base = is_windows()
  and ((os.getenv("TEMP") or os.getenv("TMP") or "C:\\Temp") .. "\\resurrect_fio_test")
  or "/tmp/resurrect_fio_test"
local path = base .. sep .. "default.json"

local function read(p)
  local f = io.open(p, "rb")
  if not f then
    return nil
  end
  local s = f:read("*a")
  f:close()
  return s
end

local function write_raw(p, s)
  local f = assert(io.open(p, "wb"))
  f:write(s)
  f:close()
end

local function clean()
  for _, suffix in ipairs({ "", ".bak", ".tmp" }) do
    os.remove(path .. suffix)
  end
end

describe("file_io crash resilience", function()
  setup(function()
    os.execute((is_windows() and 'mkdir "' or 'mkdir -p "') .. base .. '"')
  end)

  before_each(function()
    clean()
    warnings = {}
  end)

  after_each(clean)

  it("keeps the previous save as .bak and leaves no temp file", function()
    file_io.write_state(path, { v = "one" }, "workspace")
    file_io.write_state(path, { v = "two" }, "workspace")
    assert.equals('{"v":"two"}', read(path))
    assert.equals('{"v":"one"}', read(path .. ".bak"))
    assert.is_nil(read(path .. ".tmp"))
  end)

  it("works on the first save, when there is nothing to back up", function()
    local ok = file_io.write_file_with_backup(path, "x")
    assert.is_true(ok)
    assert.equals("x", read(path))
    assert.is_nil(read(path .. ".bak"))
  end)

  it("loads the file itself when it is intact, without warning", function()
    file_io.write_state(path, { v = "one" }, "workspace")
    file_io.write_state(path, { v = "two" }, "workspace")
    assert.same({ v = "two" }, file_io.load_json(path))
    assert.equals(0, #warnings)
  end)

  it("falls back to .bak when the file was zero-filled by a crash", function()
    file_io.write_state(path, { v = "one" }, "workspace")
    file_io.write_state(path, { v = "two" }, "workspace")
    write_raw(path, string.rep("\0", 11))
    assert.same({ v = "one" }, file_io.load_json(path))
    assert.equals(1, #warnings)
  end)

  it("falls back to .bak when a crash landed between the two renames", function()
    file_io.write_state(path, { v = "one" }, "workspace")
    file_io.write_state(path, { v = "two" }, "workspace")
    os.remove(path)
    assert.same({ v = "one" }, file_io.load_json(path))
  end)

  it("returns nil, not an error, when neither copy is readable", function()
    write_raw(path, "")
    assert.is_nil(file_io.load_json(path))
    assert.is_nil(file_io.load_json(base .. sep .. "never_saved.json"))
  end)
end)
