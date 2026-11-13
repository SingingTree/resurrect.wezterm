-- Coding-agent sessions (Claude Code, pi) that a pane was running, so a restore can resume the
-- same conversation in the same pane.
--
-- The agent publishes the WezTerm user var `agent_session` as "kind|id" by writing an OSC 1337
-- sequence to its terminal. Any program that writes to the terminal can set that var, including
-- `cat` of an untrusted file, and the restore types the resulting command into a shell. So the
-- id is checked against a strict per-kind pattern before it is saved and again before it is
-- typed, and the command is built from fixed argv with only the id substituted.
--
-- Off by default: resuming means typing a command into a fresh shell at startup, which a user
-- should opt into per agent with set_enabled.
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

---@type table<string, boolean>
local enabled = {}

---Choose which agents are saved and resumed, e.g. `{ claude = true, pi = true }`. Replaces any
---earlier choice; kinds left out are disabled. Unknown kinds raise an error, so a misspelt name
---cannot silently leave restore off.
---@param kinds table<string, boolean>
function pub.set_enabled(kinds)
	if type(kinds) ~= "table" then
		error("resurrect.agent_session.set_enabled: expected a table like { claude = true, pi = true }")
	end
	local next_enabled = {}
	for kind, on in pairs(kinds) do
		if not KINDS[kind] then
			local known = {}
			for k in pairs(KINDS) do
				known[#known + 1] = k
			end
			table.sort(known)
			error(
				"resurrect.agent_session.set_enabled: unknown agent '"
					.. tostring(kind)
					.. "' (known: "
					.. table.concat(known, ", ")
					.. ")"
			)
		end
		next_enabled[kind] = on == true
	end
	enabled = next_enabled
end

---@param kind string
---@return boolean
function pub.is_enabled(kind)
	return enabled[kind] == true
end

---Parse and validate a published value. Returns nil for anything that is not a known kind with
---a well-formed id, including the empty string an agent publishes when it exits, and for
---kinds that are not enabled. Gating here covers both directions: a disabled agent's id is
---never saved, and a saved id is never resumed after its agent is disabled.
---@param raw string?
---@return {kind: string, id: string}?
function pub.parse(raw)
	if type(raw) ~= "string" or #raw > 512 then
		return nil
	end
	local kind, id = raw:match("^(%l+)|(.+)$")
	local spec = kind and KINDS[kind]
	if not spec or not enabled[kind] or not spec.valid(id) then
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
