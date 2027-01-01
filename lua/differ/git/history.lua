--- Read-only questions about the git history, answered for the AI (see ai/history_server.lua).
--- Every argument comes from the AI and is untrusted: revisions are resolved to a commit id first, paths
--- must stay inside the repository, and files matching `ai.exclude` are never shown.
local git = require("differ.git")
local prompt = require("differ.ai.prompt")

local M = {}

local MAX_CHARS = 40000
local MAX_BODY = 600 -- of a commit message in the log; git_show has all of it
local MAX_FILES = 300 -- files of one commit whose diff is shown
local TIMEOUT_MS = 60000

---@class DifferHistoryContext
---@field root string
---@field exclude string[]

-- Errors meant for the AI are thrown as tables, so that bugs stay distinguishable.
local function refuse(msg)
  error({ message = msg }, 0)
end

---@param ctx DifferHistoryContext
---@param args string[]
---@return string stdout
local function run(ctx, args)
  local res = git.run(args, {
    cwd = ctx.root,
    timeout = TIMEOUT_MS,
    env = { GIT_LITERAL_PATHSPECS = "1", GIT_TERMINAL_PROMPT = "0" },
  })
  if res.code == 124 then
    refuse("git took too long; narrow the request (path, since, limit)")
  elseif res.code ~= 0 then
    refuse(vim.trim(res.stderr or "") ~= "" and vim.trim(res.stderr) or "git failed")
  end
  return res.stdout or ""
end

---@param text string
local function cap(text)
  if #text <= MAX_CHARS then
    return text
  end
  return text:sub(1, MAX_CHARS) .. "\n[truncated: narrow the request, for example with `path` or a line range]"
end

---@param name string
---@param value any
---@return string?
local function str(name, value)
  if value == nil or value == "" then
    return nil
  end
  if type(value) ~= "string" or value:find("%z") then
    refuse(name .. " must be a string")
  end
  return value
end

---@param name string
---@param value any
---@return integer?
local function int(name, value, min)
  if value == nil then
    return nil
  end
  if type(value) ~= "number" or value % 1 ~= 0 or value < min or value > 1e9 then
    refuse(name .. " must be an integer of at least " .. min)
  end
  return math.floor(value)
end

--- `first,last` for git's -L, or nil when no line was given.
local function line_range(a)
  local first, last = int("line_start", a.line_start, 1), int("line_end", a.line_end, 1)
  if not first then
    if last then
      refuse("line_end needs line_start")
    end
    return nil
  end
  last = last or first
  if last < first then
    refuse("line_end is before line_start")
  end
  return first, last
end

---@return string? path relative to the root
local function rel_path(ctx, value)
  local path = str("path", value)
  if not path then
    return nil
  end
  path = path:gsub("\\", "/")
  local root = vim.fs.normalize(ctx.root)
  if path:sub(1, #root + 1) == root .. "/" then
    path = path:sub(#root + 2)
  end
  if path:sub(1, 1) == "/" or path:match("^%a:/") then
    refuse("path is outside the repository")
  end
  -- "./secrets//x" must be recognised as "secrets/x" by the exclusion patterns
  local parts = {}
  for part in path:gmatch("[^/]+") do
    if part == ".." then
      refuse("path must not contain ..")
    elseif part ~= "." then
      parts[#parts + 1] = part
    end
  end
  if #parts == 0 then
    return nil -- the repository itself
  end
  path = table.concat(parts, "/")
  if prompt.is_excluded(path, ctx.exclude) then
    refuse(path .. " is excluded from AI context (ai.exclude)")
  end
  return path
end

--- Resolve a revision to a full commit id, so that nothing the AI wrote reaches git as an option,
--- a range or a `rev:path`.
---@return string?
local function commit_id(ctx, name, value)
  local rev = str(name, value)
  if not rev then
    return nil
  end
  if not rev:match("^[%w_][%w%._/%-~%^]*$") or rev:find("..", 1, true) then
    refuse("not a commit: " .. rev)
  end
  local res = git.run({ "rev-parse", "--verify", "--quiet", rev .. "^{commit}" }, { cwd = ctx.root })
  local sha = vim.trim(res.stdout or "")
  if res.code ~= 0 or not sha:match("^%x+$") then
    refuse("unknown commit: " .. rev)
  end
  return sha
end

---@param args table
---@param name string
local function required(args, name)
  if args[name] == nil or args[name] == "" then
    refuse(name .. " is required")
  end
end

---@param list string[]
---@param max integer
local function join(list, max)
  local text = table.concat(vim.list_slice(list, 1, max), ", ")
  return #list > max and string.format("%s (+%d more)", text, #list - max) or text
end

---@param ctx DifferHistoryContext
function M.git_log(ctx, a)
  local path = rel_path(ctx, a.path)
  local first, last = line_range(a)
  local text = str("text", a.text)
  local limit = math.min(int("limit", a.limit, 1) or 20, 100)
  local args = {
    "-c",
    "log.showSignature=false",
    "log",
    "--no-color",
    "--no-ext-diff",
    "--no-textconv",
    "--date=short",
    "--format=%x1e%h%x1f%ad%x1f%an%x1f%s%x1f%b%x1f",
    "-n",
    tostring(limit),
    "--skip=" .. (int("skip", a.skip, 0) or 0),
  }
  for _, name in ipairs({ "author", "since", "until" }) do
    local v = str(name, a[name])
    if v then
      args[#args + 1] = "--" .. name .. "=" .. v
    end
  end
  local message = str("message", a.message)
  if message then
    vim.list_extend(args, { "--fixed-strings", "--regexp-ignore-case", "--grep=" .. message })
  end
  if first then
    if not path then
      refuse("line_start needs path")
    elseif text then
      refuse("text cannot be combined with lines")
    end
    vim.list_extend(args, { "-s", string.format("-L%d,%d:%s", first, last, path) })
  else
    args[#args + 1] = "--name-only"
    if text then
      args[#args + 1] = "-S" .. text
    end
    if path then
      args[#args + 1] = "--follow"
    end
  end
  args[#args + 1] = commit_id(ctx, "commit", a.commit) or "HEAD"
  args[#args + 1] = "--"
  if path and not first then
    args[#args + 1] = path
  end

  local out = {}
  for record in run(ctx, args):gmatch("\30([^\30]*)") do
    local f = vim.split(record, "\31", { plain = true })
    local files, hidden = {}, 0
    for name in (f[6] or ""):gmatch("[^\n]+") do
      name = name:gsub('^"(.*)"$', "%1") -- git quotes unusual names
      if prompt.is_excluded(name, ctx.exclude) then
        hidden = hidden + 1
      else
        files[#files + 1] = name
      end
    end
    -- a text found only in excluded files must not be confirmed
    if not (text and #files == 0) then
      out[#out + 1] = string.format("%s %s %s: %s", f[1], f[2], f[3], f[4])
      local body = vim.trim(f[5] or "")
      if body ~= "" then
        if #body > MAX_BODY then
          body = body:sub(1, MAX_BODY) .. "…"
        end
        out[#out + 1] = "    " .. body:gsub("\n", "\n    ")
      end
      if #files > 0 then
        out[#out + 1] = "    files: " .. join(files, 15)
      end
      if hidden > 0 and not text then
        out[#out + 1] = string.format("    (%d excluded files)", hidden)
      end
    end
  end
  return #out > 0 and cap(table.concat(out, "\n")) or "No commits found."
end

---@param ctx DifferHistoryContext
function M.git_show(ctx, a)
  required(a, "commit")
  local sha = commit_id(ctx, "commit", a.commit)
  local path = rel_path(ctx, a.path)
  -- Merges are compared with their first parent. Without rename detection an excluded file cannot
  -- show up under a new name's diff, and every file is checked by its own path.
  local base = {
    "-c",
    "log.showSignature=false",
    "show",
    "-m",
    "--first-parent",
    "--no-renames",
    "--no-color",
    "--no-ext-diff",
    "--no-textconv",
  }
  local function show(...)
    return run(ctx, vim.list_extend(vim.deepcopy(base), { ... }))
  end
  local head = show("-s", "--date=iso", "--format=commit %H%nparents %P%nauthor %an%ndate %ad%n%n%B", sha)
  local names = path and show("--format=", "--name-only", "-z", sha, "--", path)
    or show("--format=", "--name-only", "-z", sha)
  local files, hidden = {}, 0
  for name in names:gmatch("[^%z]+") do
    if prompt.is_excluded(name, ctx.exclude) then
      hidden = hidden + 1
    else
      files[#files + 1] = name
    end
  end
  local out = { vim.trim(head), "" }
  if hidden > 0 then
    out[#out + 1] = string.format("(%d files are excluded from AI context)", hidden)
  end
  if #files == 0 then
    out[#out + 1] = path and ("No changes to show in " .. path) or "No changes to show."
    return cap(table.concat(out, "\n"))
  end
  out[#out + 1] = string.format("%d files: %s", #files, join(files, 100))
  if #files > MAX_FILES then
    out[#out + 1] = string.format("(diff of the first %d files only)", MAX_FILES)
  end
  local args = { "--format=", "-p", sha, "--" }
  vim.list_extend(args, files, 1, math.min(#files, MAX_FILES))
  out[#out + 1] = ""
  out[#out + 1] = show(unpack(args))
  return cap(table.concat(out, "\n"))
end

---@param ctx DifferHistoryContext
function M.git_blame(ctx, a)
  required(a, "path")
  local path = rel_path(ctx, a.path)
  local first, last = line_range(a)
  local args = { "-c", "blame.showEmail=false", "blame", "--date=short" }
  if first then
    args[#args + 1] = string.format("-L%d,%d", first, last)
  end
  args[#args + 1] = commit_id(ctx, "commit", a.commit)
  vim.list_extend(args, { "--", path or "." })
  return cap(run(ctx, args))
end

---@param ctx DifferHistoryContext
function M.git_file(ctx, a)
  required(a, "commit")
  required(a, "path")
  local sha, path = commit_id(ctx, "commit", a.commit), rel_path(ctx, a.path)
  local first, last = line_range(a)
  local text = run(ctx, { "cat-file", "blob", sha .. ":" .. (path or "") })
  if text:find("%z") then
    refuse(path .. " is binary")
  end
  local lines = vim.split(text:gsub("\n$", ""), "\n", { plain = true })
  local out = {}
  for i = first or 1, math.min(last or #lines, #lines) do
    out[#out + 1] = i .. ": " .. lines[i]
  end
  return #out > 0 and cap(table.concat(out, "\n")) or string.format("%s has only %d lines", path, #lines)
end

local function text_arg(description)
  return { type = "string", description = description }
end
local function int_arg(description)
  return { type = "integer", description = description }
end

local PATH = "path relative to the repository root"

--- Tool definitions (MCP). The name is also the function above that answers it.
M.tools = {
  {
    name = "git_log",
    description = "List commits, newest first: id, date, author, message and changed files. "
      .. "With path: only commits that changed it (renames of a file are followed). "
      .. "With path and lines: the commits that changed those lines, numbered as in `commit` (default HEAD), not as in uncommitted files.",
    inputSchema = {
      type = "object",
      properties = {
        path = text_arg(PATH .. " (file or directory)"),
        line_start = int_arg("first line (needs path)"),
        line_end = int_arg("last line"),
        text = text_arg("only commits that added or removed this exact text in a file"),
        message = text_arg("only commits whose message contains this text"),
        author = text_arg("only commits by this author"),
        since = text_arg("only commits after this date, e.g. 2026-01-31"),
        ["until"] = text_arg("only commits before this date"),
        commit = text_arg("start from this commit, branch or tag (default HEAD)"),
        limit = int_arg("number of commits (default 20, at most 100)"),
        skip = int_arg("commits to skip, to page through a long history"),
      },
    },
  },
  {
    name = "git_show",
    description = "Show one commit: full message and diff (a merge is compared with its first parent).",
    inputSchema = {
      type = "object",
      properties = { commit = text_arg("commit id, branch or tag"), path = text_arg("only this file or directory") },
      required = { "commit" },
    },
  },
  {
    name = "git_blame",
    description = "Show which commit last changed each line of a file. Without commit: the current file, uncommitted lines included.",
    inputSchema = {
      type = "object",
      properties = {
        path = text_arg(PATH),
        line_start = int_arg("first line"),
        line_end = int_arg("last line"),
        commit = text_arg("blame the file as of this commit"),
      },
      required = { "path" },
    },
  },
  {
    name = "git_file",
    description = "Read a file as it was in a commit, with line numbers.",
    inputSchema = {
      type = "object",
      properties = {
        commit = text_arg("commit id, branch or tag"),
        path = text_arg(PATH .. ", as it was named in that commit"),
        line_start = int_arg("first line"),
        line_end = int_arg("last line"),
      },
      required = { "commit", "path" },
    },
  },
}
for _, tool in ipairs(M.tools) do
  tool.annotations = { readOnlyHint = true }
end

--- Run a tool.
---@param ctx DifferHistoryContext
---@param name string
---@param args table?
---@return string text
---@return boolean ok
function M.call(ctx, name, args)
  if not M.is_tool(name) then
    return "Unknown tool: " .. tostring(name), false
  end
  local ok, res = pcall(M[name], ctx, type(args) == "table" and args or {})
  if not ok then
    return type(res) == "table" and res.message or ("internal error: " .. tostring(res)), false
  end
  -- old files may use another encoding, and a cut can split a character: JSON needs valid UTF-8
  return vim.fn.iconv(res, "utf-8", "utf-8"), true
end

---@param name string
---@return boolean
function M.is_tool(name)
  return vim.iter(M.tools):any(function(tool)
    return tool.name == name
  end)
end

--- How a tool call is shown in the chat.
---@param name string
---@param input table
---@return DifferTool
function M.describe(name, input)
  local function text(key)
    return type(input[key]) == "string" and input[key] ~= "" and input[key] or nil
  end
  local lines
  if type(input.line_start) == "number" then
    lines = string.format("L%d", input.line_start)
    if type(input.line_end) == "number" and input.line_end > input.line_start then
      lines = lines .. string.format("-%d", input.line_end)
    end
  end
  local what = {}
  for _, v in ipairs({ text("text") or "", text("message") or "", text("commit") or "", lines or "" }) do
    if v ~= "" then
      what[#what + 1] = v
    end
  end
  local pattern = #what > 0 and table.concat(what, " ") or nil
  if not pattern and not text("path") then
    pattern = "commits"
  end
  return { name = name, path = text("path"), pattern = pattern }
end

--- argv of the MCP server that answers the tools in its own process (ai/history_server.lua).
---@param ctx DifferHistoryContext
---@return string[]
function M.server_command(ctx)
  local script = vim.api.nvim_get_runtime_file("lua/differ/ai/history_server.lua", false)[1]
  local exclude = #ctx.exclude > 0 and vim.json.encode(ctx.exclude) or "[]"
  return { vim.v.progpath, "-u", "NONE", "-i", "NONE", "-n", "-l", vim.fn.fnamemodify(script, ":p"), ctx.root, exclude }
end

--- Run a tool without blocking the editor: a slow `git log` runs in a process of its own.
---@param ctx DifferHistoryContext
---@param name string
---@param args table?
---@param cb fun(text: string, ok: boolean) called once, on the main loop
function M.call_async(ctx, name, args, cb)
  local input = vim.json.encode({
    jsonrpc = "2.0",
    id = 1,
    method = "tools/call",
    params = { name = name, arguments = args or vim.empty_dict() },
  }) .. "\n"
  local done = vim.schedule_wrap(function(res)
    local ok, msg = pcall(vim.json.decode, res.stdout or "", { luanil = { object = true, array = true } })
    local result = ok and type(msg) == "table" and msg.result
    if res.code == 0 and result then
      return cb(result.content[1].text, not result.isError)
    end
    local err = vim.trim(res.stderr or "")
    cb("Reading the git history failed" .. (err ~= "" and (": " .. err) or ""), false)
  end)
  local ok, err =
    pcall(vim.system, M.server_command(ctx), { text = true, stdin = input, timeout = 2 * TIMEOUT_MS }, done)
  if not ok then
    done({ code = 1, stderr = tostring(err) })
  end
end

return M
