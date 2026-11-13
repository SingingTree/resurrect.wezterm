-- Coding-agent sessions (Claude Code, pi) that a pane was running, so a restore can resume the
-- same conversation in the same pane.
--
-- The agent publishes the WezTerm user var `agent_session` as "kind|id" by writing an OSC 1337
-- sequence to its terminal. Any program that writes to the terminal can set that var, including
-- `cat` of an untrusted file, and the restore types the resulting command into a shell. So the
-- id is checked against a strict per-kind pattern before it is saved and again before it is
-- typed, and the command is built from fixed argv with only the id substituted.
local pub = {}

pub.USER_VAR = "agent_session"

local HEX8 = string.rep("%x", 8)
local HEX4 = string.rep("%x", 4)
local HEX12 = string.rep("%x", 12)
local UUID = "^" .. HEX8 .. "%-" .. HEX4 .. "%-" .. HEX4 .. "%-" .. HEX4 .. "%-" .. HEX12 .. "$"

-- Absolute path to a .jsonl file using only characters that need no shell quoting.
local function is_pi_session_path(id)
	return id:match("^/[%w%._%-/]+%.jsonl$") ~= nil and not id:find("//", 1, true)
end

local KINDS = {
	claude = {
		valid = function(id)
			return id:match(UUID) ~= nil
		end,
		argv = function(id)
			return { "claude", "--resume", id }
		end,
	},
	pi = {
		valid = is_pi_session_path,
		argv = function(id)
			return { "pi", "--session", id }
		end,
	},
}

---Parse and validate a published value. Returns nil for anything that is not a known kind with
---a well-formed id, including the empty string an agent publishes when it exits.
---@param raw string?
---@return {kind: string, id: string}?
function pub.parse(raw)
	if type(raw) ~= "string" or #raw > 512 then
		return nil
	end
	local kind, id = raw:match("^(%l+)|(.+)$")
	local spec = kind and KINDS[kind]
	if not spec or not spec.valid(id) then
		return nil
	end
	return { kind = kind, id = id }
end

---The argv that resumes a saved session, or nil if the saved record is not valid. Saved state
---is revalidated because the state file may predate validation or have been edited.
---@param session {kind: string, id: string}?
---@return string[]?
function pub.resume_argv(session)
	if type(session) ~= "table" or type(session.kind) ~= "string" or type(session.id) ~= "string" then
		return nil
	end
	local parsed = pub.parse(session.kind .. "|" .. session.id)
	if not parsed then
		return nil
	end
	return KINDS[parsed.kind].argv(parsed.id)
end

return pub
