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

local CLAUDE_ID = "1a684751-e775-41ac-9b56-d944a27ab184"
local PI_PATH = "/home/b/.pi/agent/sessions/--mnt-c-projects-homelab--/"
  .. "2026-09-03T01-49-16-797Z_01a064f4-c07d-79d7-8a3b-aecf723d1212.jsonl"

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
    "pi|/home/b/x.jsonl; rm -rf ~",
    "pi|/home/b/$(id).jsonl",
    "pi|/home/b/`id`.jsonl",
    "pi|/home/b/a b.jsonl",
    "pi|relative/path.jsonl",
    "pi|--extension=/tmp/evil.ts",
    "pi|/home/b/x.jsonl\n",
    "pi|/home/b/x.json",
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
