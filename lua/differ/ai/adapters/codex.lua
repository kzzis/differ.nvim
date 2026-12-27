--- Codex CLI adapter (`codex exec --json`). All provider specifics live here.
---
--- Read-only comes from Codex's own sandbox: every call runs with `--sandbox read-only` and never
--- asks for approval, so the model can run commands that read (rg, cat, sed -n, git log, ...) but
--- cannot write anything. As a second line, the request is aborted when Codex reports a file change
--- or an MCP tool call.
local stream = require("differ.ai.stream")
local instructions = require("differ.ai.instructions")

local M = {}

M.INSTRUCTIONS = instructions.text(
  "You run in a read-only sandbox: you may run commands that only read (rg, grep, cat, sed -n, ls, git diff/log/show), but you cannot modify anything, and must not try."
)

local schema_path ---@type string?

--- The answer's JSON schema in a file (`--output-schema` takes a path), written once per Neovim.
---@return string
function M.schema_file()
  if schema_path and vim.uv.fs_stat(schema_path) then
    return schema_path
  end
  schema_path = vim.fn.tempname() .. "-differ-schema.json"
  vim.fn.writefile({ vim.json.encode(instructions.schema(true)) }, schema_path)
  return schema_path
end

---@class DifferCodexArgs
---@field cmd string
---@field thread_id string? continue this thread (`exec resume`)
---@field schema_file string
---@field model string?
---@field extra_args string[]?

--- Build argv. The read-only flags are part of EVERY call, resumed ones included; they come before
--- the `resume` subcommand, as options of `exec`. The prompt is read from stdin (`-`).
---@param o DifferCodexArgs
---@return string[]
function M.build_args(o)
  local args = {
    o.cmd,
    "exec",
    "--json",
    "--sandbox",
    "read-only",
    "-c",
    'approval_policy="never"',
    "--output-schema",
    o.schema_file,
  }
  if o.model then
    vim.list_extend(args, { "--model", o.model })
  end
  vim.list_extend(args, o.extra_args or {})
  if o.thread_id then
    vim.list_extend(args, { "resume", o.thread_id })
  end
  args[#args + 1] = "-"
  return args
end

--- argv for the interactive TUI (`:DifferTerminal`), read-only like the chat.
--- With `write = true` (:DifferSubmit -> Codex) the session may edit files, but only after asking:
--- the sandbox stays read-only and every write needs an approval (`on-request`).
--- `resume = true` continues the most recent interactive Codex session of this directory.
---@param o { cmd: string, thread_id: string?, model: string?, extra_args: string[]?, write: boolean?, prompt: string?, resume: boolean? }
---@return string[]
function M.build_interactive_args(o)
  local args = { o.cmd, "--sandbox", "read-only", "--ask-for-approval", o.write and "on-request" or "never" }
  if o.model then
    vim.list_extend(args, { "--model", o.model })
  end
  vim.list_extend(args, o.extra_args or {})
  if o.write then
    if o.resume then
      vim.list_extend(args, { "resume", "--last" })
    end
    if o.prompt then
      args[#args + 1] = o.prompt
    end
  elseif o.thread_id then
    vim.list_extend(args, { "resume", o.thread_id })
  end
  return args
end

--- Split a command line into words (quotes and backslashes as in sh; good enough for display).
---@param s string
---@return string[]
function M.words(s)
  local out, cur, i, q, has = {}, {}, 1, nil, false
  while i <= #s do
    local c = s:sub(i, i)
    if q then
      if c == q then
        q = nil
      elseif c == "\\" and q == '"' and i < #s then
        i = i + 1
        cur[#cur + 1] = s:sub(i, i)
      else
        cur[#cur + 1] = c
      end
    elseif c == "'" or c == '"' then
      q, has = c, true
    elseif c == "\\" and i < #s then
      i = i + 1
      cur[#cur + 1], has = s:sub(i, i), true
    elseif c:match("%s") then
      if #cur > 0 or has then
        out[#out + 1] = table.concat(cur)
      end
      cur, has = {}, false
    else
      cur[#cur + 1] = c
    end
    i = i + 1
  end
  if #cur > 0 or has then
    out[#out + 1] = table.concat(cur)
  end
  return out
end

local READERS = { cat = true, sed = true, head = true, tail = true, nl = true, bat = true, less = true, wc = true }
local SEARCHERS = { rg = true, grep = true, ag = true, ack = true }
local LISTERS = { ls = true, find = true, fd = true, tree = true }

--- What a command Codex ran means for the chat: a file read, a search, a listing, or a command.
---@param command string as Codex reports it, e.g. `bash -lc 'rg -n foo src'`
---@return DifferTool
function M.describe_command(command)
  local w = M.words(command)
  -- unwrap `bash -lc '<script>'` (any shell, -c or -lc)
  if #w >= 3 and (w[1]:match("sh$")) and w[2]:match("^%-l?c$") then
    w = M.words(w[3])
  end
  local first = w[1] and vim.fs.basename(w[1]) or ""
  local args = {}
  local i = 2
  if first == "git" and (w[2] == "grep" or w[2] == "ls-files") then
    first, i = w[2] == "grep" and "grep" or "ls", 3
  end
  local cut = false
  for k = i, #w do
    if w[k] == "|" or w[k] == "&&" or w[k] == ";" or w[k] == "||" then
      cut = true
      break
    end
    if not w[k]:match("^%-") then
      args[#args + 1] = w[k]
    end
  end
  if READERS[first] and #args > 0 then
    local path = args[#args]
    if first == "sed" and #args == 1 then
      path = nil
    end
    if path and not path:match("^%d+,?%d*p$") then
      return { name = "Read", path = path }
    end
  elseif SEARCHERS[first] then
    if vim.tbl_contains(w, "--files") then
      return { name = "Glob", path = args[1] }
    end
    return { name = "Grep", pattern = args[1], path = args[2] }
  elseif LISTERS[first] then
    return { name = "Glob", path = args[1] }
  end
  return { name = "Run", pattern = cut and command or table.concat(w, " ") }
end

---@param tool DifferTool
local function status_text(tool)
  if tool.name == "Read" then
    return "Reading " .. vim.fs.basename(tool.path)
  elseif tool.name == "Grep" then
    return "Searching" .. (tool.pattern and (": " .. tool.pattern) or "")
  elseif tool.name == "Glob" then
    return "Listing files"
  end
  return "Running a command"
end

--- Decode the final agent message (JSON when the schema is honoured, plain text otherwise).
---@param text string
---@return DifferResponse
function M.parse_message(text)
  local ok, decoded = pcall(vim.json.decode, text or "", { luanil = { object = true, array = true } })
  if ok and type(decoded) == "table" and type(decoded.message) == "string" then
    return { message = decoded.message, references = decoded.references or {}, edits = decoded.edits }
  end
  return { message = tostring(text or ""), references = {} }
end

---@class DifferCodexAdapter : DifferAdapter
local Adapter = {}
Adapter.__index = Adapter

M.name = "Codex"

---@param opts { cmd: string?, model: string?, extra_args: string[]?, timeout_ms: integer? }?
function M.new(opts)
  opts = opts or {}
  return setmetatable({
    name = M.name,
    cmd = opts.cmd or "codex",
    model = opts.model,
    extra_args = opts.extra_args or {},
    timeout_ms = opts.timeout_ms or 300000,
    thread_id = nil, -- set from `thread.started`; later questions resume it
  }, Adapter)
end

function Adapter:reset()
  self.thread_id = nil
end

--- Command to continue this conversation in the real Codex UI.
---@param opts { write: boolean?, prompt: string?, session_id: string?, resume: boolean? }?
---@return string[] argv
---@return boolean linked
function Adapter:terminal_command(opts)
  if opts and opts.write then
    return M.build_interactive_args({
      cmd = self.cmd,
      model = self.model,
      extra_args = self.extra_args,
      write = true,
      prompt = opts.prompt,
      resume = opts.resume,
    }), opts.resume == true
  end
  return M.build_interactive_args({
    cmd = self.cmd,
    thread_id = self.thread_id,
    model = self.model,
    extra_args = self.extra_args,
  }), self.thread_id ~= nil
end

---@param request DifferRequest
---@param cb DifferCallbacks
---@return DifferHandle
function Adapter:send(request, cb)
  local finished, proc = false, nil

  local function fail(msg)
    if not finished then
      finished = true
      cb.on_error(msg)
    end
  end

  if vim.fn.executable(self.cmd) ~= 1 then
    vim.schedule(function()
      fail(("`%s` was not found. Install the Codex CLI and log in (`codex login`), or set ai.codex.cmd."):format(self.cmd))
    end)
    return { cancel = function() finished = true end }
  end

  local resume = self.thread_id
  local args = M.build_args({
    cmd = self.cmd,
    thread_id = resume,
    schema_file = M.schema_file(),
    model = self.model,
    extra_args = self.extra_args,
  })
  -- A new thread starts with the instructions; a resumed one already has them.
  local input = resume and request.prompt or ("<differ-instructions>\n" .. M.INSTRUCTIONS .. "\n</differ-instructions>\n\n" .. request.prompt)

  local last_message ---@type string?
  local stderr = {}

  local function refuse(what)
    if proc then
      proc:kill(15)
    end
    self:reset()
    fail("Refusing to continue: Codex tried to " .. what .. ". Read-only mode cannot be guaranteed.")
  end

  local function on_event(ev)
    if finished then
      return
    end
    local item = ev.item
    if ev.type == "thread.started" then
      self.thread_id = ev.thread_id or self.thread_id
    elseif (ev.type == "item.started" or ev.type == "item.updated" or ev.type == "item.completed") and type(item) == "table" then
      if item.type == "file_change" then
        return refuse("change files")
      elseif item.type == "mcp_tool_call" then
        return refuse("call an MCP tool (" .. tostring(item.server) .. ")")
      elseif item.type == "command_execution" and ev.type == "item.started" and type(item.command) == "string" then
        local tool = M.describe_command(item.command)
        tool.id = item.id
        if cb.on_status then
          cb.on_status(status_text(tool))
        end
        if cb.on_tool then
          cb.on_tool(tool)
        end
      elseif item.type == "agent_message" and ev.type == "item.completed" and type(item.text) == "string" then
        last_message = item.text
      end
    elseif ev.type == "turn.completed" then
      local resp = M.parse_message(last_message or "")
      resp.session_id = self.thread_id
      finished = true
      cb.on_complete(resp)
    elseif ev.type == "turn.failed" then
      fail(type(ev.error) == "table" and ev.error.message or "codex failed")
    elseif ev.type == "error" then
      fail(type(ev.message) == "string" and ev.message or "codex failed")
    end
  end

  local splitter = stream.new_splitter(function(ev)
    vim.schedule(function()
      on_event(ev)
    end)
  end)

  local ok, err = pcall(function()
    proc = vim.system(args, {
      text = true,
      cwd = request.cwd,
      stdin = input,
      timeout = self.timeout_ms,
      stdout = function(_, data)
        if data then
          splitter.feed(data)
        end
      end,
      stderr = function(_, data)
        if data then
          stderr[#stderr + 1] = data
        end
      end,
    }, function(res)
      splitter.finish()
      vim.schedule(function()
        if finished then
          return
        end
        local detail = vim.trim(table.concat(stderr))
        if res.code == 124 then
          fail("codex timed out")
        elseif res.code == 0 and last_message then
          on_event({ type = "turn.completed" })
        else
          if resume then
            self:reset() -- the thread may be gone: the next question starts a new one
          end
          fail(("codex exited with code %d%s"):format(res.code, detail ~= "" and (": " .. detail) or ""))
        end
      end)
    end)
  end)
  if not ok then
    vim.schedule(function()
      fail("could not start codex: " .. tostring(err))
    end)
    return { cancel = function() finished = true end }
  end

  return {
    cancel = function()
      if finished then
        return
      end
      finished = true
      self:reset()
      proc:kill(15)
    end,
  }
end

return M
