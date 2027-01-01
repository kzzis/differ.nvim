--- Read-only tools for API providers, run by differ itself on the user's machine.
--- An API model cannot see the repository; it asks for files through these tools. Every path the
--- model sends is untrusted: it must resolve (symlinks included) to a file inside the repository,
--- outside `.git`, and not matching `ai.exclude`. Nothing here writes anything.
local navigation = require("differ.navigation")
local prompt = require("differ.ai.prompt")
local git = require("differ.git")
local history = require("differ.git.history")

local M = {}

local MAX_READ_LINES = 400
local MAX_CHARS = 40000
local MAX_MATCHES = 200
local MAX_FILES = 500

--- The tools, described independently of any API format.
M.DEFS = {
  {
    name = "read_file",
    description = "Read a text file of the repository. Lines come numbered. At most "
      .. MAX_READ_LINES
      .. " lines per call: use start_line / end_line for longer files.",
    schema = {
      type = "object",
      properties = {
        path = { type = "string", description = "Path relative to the repository root" },
        start_line = { type = "integer", description = "First line (1-based, default 1)" },
        end_line = { type = "integer", description = "Last line (inclusive)" },
      },
      required = { "path" },
    },
  },
  {
    name = "search",
    description = "Search the repository's files (tracked and untracked, not ignored) for an extended regular expression. Returns path:line:text for each match.",
    schema = {
      type = "object",
      properties = {
        pattern = { type = "string", description = "Extended regular expression (POSIX ERE)" },
        path = {
          type = "string",
          description = "Only search below this directory or in this file (relative to the root)",
        },
      },
      required = { "pattern" },
    },
  },
  {
    name = "list_files",
    description = "List the repository's files (tracked and untracked, not ignored), optionally only those matching a glob such as src/**/*.lua.",
    schema = {
      type = "object",
      properties = {
        glob = { type = "string", description = "Glob relative to the repository root" },
      },
    },
  },
}

--- The tools a request offers: the ones above, and with `with_history` those that read the git history.
---@param with_history boolean?
function M.defs(with_history)
  local out = vim.list_extend({}, M.DEFS)
  for _, t in ipairs(with_history and history.tools or {}) do
    out[#out + 1] = { name = t.name, description = t.description, schema = t.inputSchema }
  end
  return out
end

--- How a tool call is shown in the chat (the same names as Claude Code's tools).
---@param name string
---@param input table
---@return DifferTool
function M.describe(name, input)
  input = type(input) == "table" and input or {}
  local function str(v)
    return type(v) == "string" and v or nil
  end
  if name == "read_file" then
    return { name = "Read", path = str(input.path) }
  elseif name == "search" then
    return { name = "Grep", pattern = str(input.pattern), path = str(input.path) }
  elseif name == "list_files" then
    return { name = "Glob", pattern = str(input.glob) }
  elseif history.is_tool(name) then
    return history.describe(name, input)
  end
  return { name = tostring(name) }
end

---@param rel string
local function refused(rel, exclude)
  return rel == ".git" or vim.startswith(rel, ".git/") or prompt.is_excluded(rel, exclude)
end

local function cap(text)
  if #text > MAX_CHARS then
    return text:sub(1, MAX_CHARS) .. "\n[truncated]"
  end
  return text
end

--- Run a tool. `cb(text, is_error)` is called once, on the main loop.
---@param name string
---@param input table
---@param ctx { root: string, exclude: string[], history: boolean? }
---@param cb fun(text: string, is_error: boolean?)
function M.run(name, input, ctx, cb)
  input = type(input) == "table" and input or {}
  local function done(text, err)
    vim.schedule(function()
      cb(text, err == true)
    end)
  end

  if name == "read_file" then
    local r, err = navigation.resolve(ctx.root, input.path)
    if not r then
      return done(
        ("Cannot read %s: %s"):format(
          tostring(input.path),
          err == "outside" and "outside the repository" or "no such file"
        ),
        true
      )
    end
    if refused(r.rel, ctx.exclude) then
      return done(r.rel .. " is excluded from the AI context", true)
    end
    local ok, lines = pcall(vim.fn.readfile, r.abs)
    if not ok then
      return done("Cannot read " .. r.rel, true)
    end
    local first = math.max(1, math.floor(tonumber(input.start_line) or 1))
    local last =
      math.min(#lines, math.floor(tonumber(input.end_line) or (first + MAX_READ_LINES - 1)), first + MAX_READ_LINES - 1)
    if #lines == 0 then
      return done(r.rel .. " is empty")
    end
    if first > #lines then
      return done(("%s has only %d lines"):format(r.rel, #lines), true)
    end
    local out = {}
    for l = first, last do
      if lines[l]:find("\0", 1, true) then
        return done(r.rel .. " is a binary file", true)
      end
      out[#out + 1] = ("%d\t%s"):format(l, lines[l])
    end
    local tail = last < #lines and ("\n[lines %d-%d of %d; ask for more with start_line]"):format(first, last, #lines)
      or ""
    return done(cap(table.concat(out, "\n")) .. tail)
  end

  if name == "search" then
    if type(input.pattern) ~= "string" or input.pattern == "" then
      return done("search needs a pattern", true)
    end
    local args = { "grep", "-n", "-I", "-E", "--untracked", "--no-color", "-e", input.pattern }
    if type(input.path) == "string" and input.path ~= "" and input.path ~= "." then
      local r, err = navigation.resolve(ctx.root, input.path)
      if not r and err == "not_found" then
        -- a directory: resolve() only accepts files, so check it the same way here
        local real_root = navigation.realpath(ctx.root)
        local real = navigation.realpath(real_root .. "/" .. input.path)
        if real and real_root and navigation.within(real_root, real) then
          r = { abs = real, rel = real == real_root and "." or real:sub(#real_root + 2) }
        end
      end
      if not r then
        return done("Cannot search " .. tostring(input.path) .. ": outside the repository or missing", true)
      end
      vim.list_extend(args, { "--", r.rel })
    end
    git.run(args, { cwd = ctx.root }, function(res)
      if res.code ~= 0 and res.code ~= 1 then
        return cb("search failed: " .. vim.trim(res.stderr or ""), true)
      end
      local out, n = {}, 0
      for line in (res.stdout or ""):gmatch("[^\n]+") do
        local path = line:match("^(.-):%d+:")
        if path and not refused(path, ctx.exclude) then
          n = n + 1
          if n <= MAX_MATCHES then
            out[#out + 1] = #line > 300 and (line:sub(1, 300) .. "…") or line
          end
        end
      end
      if n == 0 then
        return cb("No matches")
      end
      if n > MAX_MATCHES then
        out[#out + 1] = ("[%d more matches; narrow the pattern or the path]"):format(n - MAX_MATCHES)
      end
      cb(cap(table.concat(out, "\n")), false)
    end)
    return
  end

  if name == "list_files" then
    local lpeg
    if type(input.glob) == "string" and input.glob ~= "" then
      local ok, l = pcall(vim.glob.to_lpeg, input.glob)
      if not ok then
        return done("Invalid glob: " .. input.glob, true)
      end
      lpeg = l
    end
    git.run({ "ls-files", "-z", "--cached", "--others", "--exclude-standard" }, { cwd = ctx.root }, function(res)
      if res.code ~= 0 then
        return cb("list_files failed: " .. vim.trim(res.stderr or ""), true)
      end
      local out, n, seen = {}, 0, {}
      for path in (res.stdout or ""):gmatch("[^%z]+") do
        if not seen[path] and not refused(path, ctx.exclude) and (not lpeg or lpeg:match(path)) then
          seen[path] = true
          n = n + 1
          if n <= MAX_FILES then
            out[#out + 1] = path
          end
        end
      end
      if n == 0 then
        return cb("No files")
      end
      if n > MAX_FILES then
        out[#out + 1] = ("[%d more files; use a narrower glob]"):format(n - MAX_FILES)
      end
      cb(table.concat(out, "\n"), false)
    end)
    return
  end

  if ctx.history and history.is_tool(name) then
    return history.call_async(ctx, name, input, function(text, ok)
      cb(text, not ok)
    end)
  end

  done("Unknown tool: " .. tostring(name), true)
end

return M
