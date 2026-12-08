import { writeFileSync } from "node:fs";
import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

// Publishes the current session file to WezTerm as the user var `agent_session` ("pi|<path>"),
// so the resurrect plugin can resume this session in the same pane after a reboot. Runs on every
// session_start, which covers startup, /new, resume and fork, so the var always names the
// session on screen. The fish prompt clears it once pi exits.

export default function (pi: ExtensionAPI) {
  pi.on("session_start", async (_event, ctx) => {
    // Skip print/json/rpc runs and pi launched by another agent's tool: neither owns the
    // terminal, and the agent that does must keep its own session in the var.
    if (!process.stdin.isTTY || !process.stdout.isTTY) return;
    const file = ctx.sessionManager.getSessionFile();
    if (!file) return; // --no-session: nothing to resume.
    const value = Buffer.from(`pi|${file}`).toString("base64");
    try {
      // /dev/tty rather than stdout, so the write bypasses pi's TUI renderer entirely.
      writeFileSync("/dev/tty", `\x1b]1337;SetUserVar=agent_session=${value}\x07`);
    } catch {
      // No controlling terminal; nothing to publish to.
    }
  });
}
