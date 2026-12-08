# Agent session reporters

These tell WezTerm which Claude Code or pi session a pane is running, so resurrect can resume it
in the same pane. The plugin only reads what they publish: without them,
`resurrect.agent_session.set_enabled` has no effect.

They are written for Linux, including WSL under WezTerm on Windows. The Claude script relies on
`/proc`, so it does not work on macOS.

## Install

Run from this directory, skipping the agents and shells you do not use.

1. The script, which needs `bash` and `jq`. Both the Claude hook and the shell prompt use it:

   ```sh
   install -Dm755 wezterm-agent-session ~/.local/bin/wezterm-agent-session
   ```

2. Claude Code: merge this into `~/.claude/settings.json`.

   ```json
   {
     "hooks": {
       "SessionStart": [
         {
           "hooks": [
             {
               "type": "command",
               "command": "\"$HOME/.local/bin/wezterm-agent-session\" claude"
             }
           ]
         }
       ]
     }
   }
   ```

3. pi:

   ```sh
   install -Dm644 wezterm-session.ts ~/.pi/agent/extensions/wezterm-session.ts
   ```

4. Your shell, so that a pane whose agent has exited restores as a plain shell. `~/.local/bin`
   must be on `PATH`. For fish:

   ```sh
   install -Dm644 wezterm_agent.fish ~/.config/fish/conf.d/wezterm_agent.fish
   ```

   For bash, add this to the end of `~/.bashrc`:

   ```bash
   PROMPT_COMMAND="wezterm-agent-session clear${PROMPT_COMMAND:+; $PROMPT_COMMAND}"
   ```

   For any other shell, run `wezterm-agent-session clear` before each prompt.

5. Enable the agents in your WezTerm config:

   ```lua
   resurrect.agent_session.set_enabled({ claude = true, pi = true })
   ```

Agents that are already running report their session once they are restarted.

## Check that it works

Start an agent, wait for a save, and look for `agent_session` in the saved workspace JSON.

## How it works

Each reporter sets the WezTerm user var `agent_session` to `claude|<session id>` or
`pi|<session file>` with an OSC 1337 escape sequence. Any program that prints to the terminal can
set that variable, so the plugin accepts only a UUID for Claude and a plain absolute `.jsonl` path
for pi, and checks it both when saving and before typing the resume command. A pi session whose
path contains spaces or other special characters is therefore not restored.
