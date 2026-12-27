--- Contract between the review UI and an AI provider. Only types live here.

---@class DifferRequest
---@field prompt string full text sent to the model
---@field question string the user's question (for display / mocks)
---@field meta table? free-form data (e.g. { path = "a.lua", line = 3 })
---@field cwd string? directory to run in (the repository root)

---@class DifferReference
---@field file string path relative to the repository root
---@field line integer 1-based
---@field end_line integer?
---@field side "old"|"new"?
---@field description string?

---@class DifferProposedEdit a change the AI proposes; differ applies it only when the user says so
---@field file string path relative to the repository root
---@field old_string string exact text to replace ("" = create a new file)
---@field new_string string replacement
---@field description string?

---@class DifferResponse
---@field message string Markdown answer
---@field references DifferReference[]
---@field edits DifferProposedEdit[]? proposed changes (untrusted: validated before they are applied)
---@field tour table[]? steps of a guided tour: { file, line, end_line?, text } (untrusted)
---@field session_id string?
---@field cost_usd number?

---@class DifferTool a tool call the AI made while answering
---@field id string?
---@field name string "Read" | "Grep" | "Glob" | "git_log" | "git_show" | "git_blame" | "git_file"
---@field path string? file or directory (as the AI wrote it)
---@field pattern string? search or glob pattern; for the git tools: the commit, lines or text asked for

---@class DifferCallbacks all callbacks run on the main loop
---@field on_tool fun(tool: DifferTool)? the AI looked at a file / searched
---@field on_status fun(text: string)? progress such as "Reading a.lua"
---@field on_chunk fun(text: string)? next piece of the answer text
---@field on_complete fun(response: DifferResponse)
---@field on_error fun(message: string)

---@class DifferHandle
---@field cancel fun()

---@class DifferAdapter
---@field name string? product name shown to the user ("Claude Code", "Codex")
---@field terminal_command (fun(self: DifferAdapter, opts: table?): string[], boolean)? argv of the provider's own UI, and whether it continues this conversation
---@field send fun(self: DifferAdapter, request: DifferRequest, cb: DifferCallbacks): DifferHandle
---@field reset fun(self: DifferAdapter) forget the conversation (next send starts a new one)

return {}
