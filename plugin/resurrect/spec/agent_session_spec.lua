local search_paths = {
  "./plugin/?.lua",
  "./plugin/?/init.lua",
  "./plugin/?/?.lua",
  "../../plugin/?.lua",
  "../../plugin/?/init.lua",
  "../../plugin/?/?.lua",
}
package.path = table.concat(search_paths, ";") .. ";" .. package.path

-- Records what restore types into the pane; quoting mirrors wezterm.shell_join_args closely
-- enough to show whether an argument would have needed quoting.
local sent
local wezterm_stub = {
  target_triple = "x86_64-unknown-linux-gnu",
  emit = function() end,
  shell_join_args = function(args)
    local out = {}
    for _, a in ipairs(args) do
      if a:match("^[%w%._%-/=:]+$") then
        out[#out + 1] = a
      else
        out[#out + 1] = "'" .. a:gsub("'", "'\\''") .. "'"
      end
    end
    return table.concat(out, " ")
  end,
}
package.preload["wezterm"] = function()
  return wezterm_stub
end

local agent_session = require("resurrect.agent_session")
local tab_state = require("resurrect.tab_state")

local CLAUDE_ID = "0b4a9c2e-5d1f-4e7a-9c3b-8f2d6e1a7b40"
local PI_PATH = "/home/user/.pi/agent/sessions/--home-user-project--/"
  .. "2026-01-02T03-04-05-678Z_0f1e2d3c-4b5a-7968-8a7b-6c5d4e3f2a1b.jsonl"

-- Enables both kinds for the duration of a block; the module default is all off.
local function with_all_enabled()
  before_each(function()
    agent_session.set_enabled({ claude = true, pi = true })
  end)
  after_each(function()
    agent_session.set_enabled({})
  end)
end

local function fake_pane()
  sent = {}
  return {
    send_text = function(_, text)
      sent[#sent + 1] = { "send_text", text }
    end,
    inject_output = function(_, text)
      sent[#sent + 1] = { "inject_output", text }
    end,
  }
end

describe("agent_session.parse", function()
  with_all_enabled()

  it("accepts a Claude session id", function()
    assert.same({ kind = "claude", id = CLAUDE_ID }, agent_session.parse("claude|" .. CLAUDE_ID))
  end)

  it("accepts a pi session file", function()
    assert.same({ kind = "pi", id = PI_PATH }, agent_session.parse("pi|" .. PI_PATH))
  end)

  it("treats the cleared value and missing var as no session", function()
    assert.is_nil(agent_session.parse(""))
    assert.is_nil(agent_session.parse(nil))
  end)

  local hostile = {
    "claude|" .. CLAUDE_ID .. "; rm -rf ~",
    "claude|" .. CLAUDE_ID .. "\nrm -rf ~",
    "claude|$(touch /tmp/pwned)",
    "claude|" .. CLAUDE_ID:upper():gsub("%x", "g", 1),
    "claude|--dangerously-skip-permissions",
    "pi|/home/user/x.jsonl; rm -rf ~",
    "pi|/home/user/$(id).jsonl",
    "pi|/home/user/`id`.jsonl",
    "pi|/home/user/a b.jsonl",
    "pi|relative/path.jsonl",
    "pi|--extension=/tmp/evil.ts",
    "pi|/home/user/x.jsonl\n",
    "pi|/home/user/x.json",
    "bash|" .. CLAUDE_ID,
    "Claude|" .. CLAUDE_ID,
    "claude" .. CLAUDE_ID,
    "pi|/" .. string.rep("a", 600) .. ".jsonl",
  }
  for _, raw in ipairs(hostile) do
    it("rejects " .. string.format("%q", raw):sub(1, 60), function()
      assert.is_nil(agent_session.parse(raw))
    end)
  end
end)

describe("agent_session.resume_argv", function()
  with_all_enabled()

  it("builds the resume command for each kind", function()
    assert.same({ "claude", "--resume", CLAUDE_ID }, agent_session.resume_argv({ kind = "claude", id = CLAUDE_ID }))
    assert.same({ "pi", "--session", PI_PATH }, agent_session.resume_argv({ kind = "pi", id = PI_PATH }))
  end)

  it("revalidates saved state rather than trusting the file", function()
    assert.is_nil(agent_session.resume_argv({ kind = "claude", id = "x; rm -rf ~" }))
    assert.is_nil(agent_session.resume_argv({ kind = "sh", id = CLAUDE_ID }))
    assert.is_nil(agent_session.resume_argv({ kind = "claude" }))
    assert.is_nil(agent_session.resume_argv("claude|" .. CLAUDE_ID))
    assert.is_nil(agent_session.resume_argv(nil))
  end)
end)

describe("tab_state.default_on_pane_restore", function()
  with_all_enabled()

  it("resumes the agent session instead of restoring scrollback", function()
    local pane = fake_pane()
    tab_state.default_on_pane_restore({
      pane = pane,
      text = "old output",
      alt_screen_active = true,
      process = { name = "wslhost.exe", argv = { "", "--vm-id", "{x}" } },
      agent_session = { kind = "claude", id = CLAUDE_ID },
    })
    assert.same({ { "send_text", "claude --resume " .. CLAUDE_ID .. "\r" } }, sent)
  end)

  it("resumes a pi session by file", function()
    local pane = fake_pane()
    tab_state.default_on_pane_restore({ pane = pane, agent_session = { kind = "pi", id = PI_PATH } })
    assert.same({ { "send_text", "pi --session " .. PI_PATH .. "\r" } }, sent)
  end)

  it("types nothing for a tampered saved session", function()
    local pane = fake_pane()
    tab_state.default_on_pane_restore({ pane = pane, agent_session = { kind = "claude", id = "$(id)" } })
    assert.same({}, sent)
  end)

  it("does not type the WSL bridge argv into the shell", function()
    for _, name in ipairs({ "wslhost.exe", "wsl.exe", "WSL.EXE" }) do
      local pane = fake_pane()
      tab_state.default_on_pane_restore({
        pane = pane,
        alt_screen_active = true,
        process = { name = name, argv = { "", "--distro-id", "{fd2b}" } },
      })
      assert.same({}, sent)
    end
  end)

  it("still relaunches an ordinary full-screen program", function()
    local pane = fake_pane()
    tab_state.default_on_pane_restore({
      pane = pane,
      alt_screen_active = true,
      process = { name = "nvim", argv = { "nvim", "notes.md" } },
    })
    assert.same({ { "send_text", "nvim notes.md\r\n" } }, sent)
  end)

  it("restores scrollback for a plain shell pane", function()
    local pane = fake_pane()
    tab_state.default_on_pane_restore({ pane = pane, text = "hello  \n" })
    assert.same({ { "inject_output", "hello" } }, sent)
  end)
end)

describe("agent_session enablement", function()
  after_each(function()
    agent_session.set_enabled({})
  end)

  it("is off for every kind in a freshly loaded module", function()
    package.loaded["resurrect.agent_session"] = nil
    local fresh = require("resurrect.agent_session")
    package.loaded["resurrect.agent_session"] = agent_session
    assert.is_false(fresh.is_enabled("claude"))
    assert.is_false(fresh.is_enabled("pi"))
    assert.is_nil(fresh.parse("claude|" .. CLAUDE_ID))
    assert.is_nil(fresh.resume_argv({ kind = "pi", id = PI_PATH }))
  end)

  it("enables kinds independently", function()
    agent_session.set_enabled({ claude = true })
    assert.same({ kind = "claude", id = CLAUDE_ID }, agent_session.parse("claude|" .. CLAUDE_ID))
    assert.is_nil(agent_session.parse("pi|" .. PI_PATH))
    assert.is_nil(agent_session.resume_argv({ kind = "pi", id = PI_PATH }))
  end)

  it("replaces rather than merges, and treats false as off", function()
    agent_session.set_enabled({ claude = true, pi = true })
    agent_session.set_enabled({ pi = true, claude = false })
    assert.is_false(agent_session.is_enabled("claude"))
    assert.is_true(agent_session.is_enabled("pi"))
    agent_session.set_enabled({ pi = "yes" })
    assert.is_false(agent_session.is_enabled("pi"))
  end)

  it("does not resume a saved session once its kind is disabled", function()
    agent_session.set_enabled({ pi = true })
    local pane = fake_pane()
    tab_state.default_on_pane_restore({
      pane = pane,
      text = "old output",
      agent_session = { kind = "claude", id = CLAUDE_ID },
    })
    assert.same({ { "inject_output", "old output" } }, sent)
  end)

  it("rejects unknown kinds and non-tables without changing the current choice", function()
    agent_session.set_enabled({ claude = true })
    assert.has_error(function()
      agent_session.set_enabled({ cluade = true })
    end, "resurrect.agent_session.set_enabled: unknown agent 'cluade' (known: claude, pi)")
    assert.has_error(function()
      agent_session.set_enabled(true)
    end)
    assert.is_true(agent_session.is_enabled("claude"))
  end)
end)
