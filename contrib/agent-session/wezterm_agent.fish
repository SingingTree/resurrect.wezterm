# Clear WezTerm's `agent_session` user var whenever the shell prompts. An agent sets it while it
# runs (see ~/.local/bin/wezterm-agent-session); once it exits, by quitting or crashing, the
# prompt comes back and the pane should restore as a plain shell, not relaunch the agent.
status is-interactive; or return
type -q wezterm-agent-session; or return

function __wezterm_agent_clear --on-event fish_prompt
    wezterm-agent-session clear
end
