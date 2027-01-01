--- Resolve and validate file references coming from the AI (or the diff) before opening them.
--- Anything the AI says is untrusted: it must stay inside the repository, symlinks included.
local git = require("differ.git")

local M = {}

---@class DifferResolved
---@field abs string real path of the file
---@field rel string path relative to the repository root

--- True when `path` is `root` or lies below it (both must be real paths).
---@param root string
---@param path string
function M.within(root, path)
  return path == root or path:sub(1, #root + 1) == root .. "/"
end

--- Real path with forward slashes (Windows returns backslashes).
---@param path string
---@return string?
function M.realpath(path)
  local real = vim.uv.fs_realpath(path)
  return real and vim.fs.normalize(real) or nil
end

--- True for an absolute path: /x, C:/x or C:\x.
---@param path string
local function is_absolute(path)
  return path:sub(1, 1) == "/" or path:match("^%a:[/\\]") ~= nil
end

--- Resolve a reference path against the repository root.
---@param root string repository root
---@param file string path from the reference (relative to the root, or absolute)
---@return DifferResolved?
---@return "outside"|"not_found"|"invalid"? err
function M.resolve(root, file)
  if type(file) ~= "string" or file == "" or file:find("\0", 1, true) then
    return nil, "invalid"
  end
  local real_root = M.realpath(root)
  if not real_root then
    return nil, "invalid"
  end
  local candidate = is_absolute(file) and file or (real_root .. "/" .. file)
  local real = M.realpath(vim.fs.normalize(candidate))
  if not real then
    -- A path that only looks like it escapes (../..) is still refused, whether it exists or not.
    local norm = vim.fs.normalize(candidate)
    if not M.within(real_root, norm) and file:find("..", 1, true) then
      return nil, "outside"
    end
    return nil, "not_found"
  end
  if not M.within(real_root, real) then
    return nil, "outside"
  end
  local stat = vim.uv.fs_stat(real)
  if not stat or stat.type ~= "file" then
    return nil, "not_found"
  end
  return { abs = real, rel = real:sub(#real_root + 2) }
end

--- Tracked and untracked (non-ignored) files whose path ends with `name`.
---@param root string
---@param name string a file name or a trailing part of a path
---@return string[]
function M.find_candidates(root, name)
  local res = git.run({ "ls-files", "-z", "--cached", "--others", "--exclude-standard" }, { cwd = root })
  if res.code ~= 0 then
    return {}
  end
  local out = {}
  for _, f in ipairs(vim.split(res.stdout, "\0", { plain = true, trimempty = true })) do
    if f == name or f:sub(-#name - 1) == "/" .. name then
      out[#out + 1] = f
    end
  end
  return out
end

---@param n integer
---@param line_count integer
function M.clamp_line(n, line_count)
  return math.max(1, math.min(n or 1, math.max(line_count, 1)))
end

--- Lines of a file around a reference, for showing the code in the chat.
--- A single line shows two lines of context on each side; a range shows its first `max_lines` lines.
---@param lines string[] whole file
---@param line integer 1-based
---@param end_line integer?
---@param max_lines integer?
---@return { first: integer, text: string[], hit_from: integer, hit_to: integer }?
function M.snippet(lines, line, end_line, max_lines)
  local n = #lines
  if n == 0 or line > n then
    return nil
  end
  max_lines = max_lines or 12
  local hit_from = M.clamp_line(line, n)
  local hit_to = M.clamp_line(end_line or line, n)
  hit_to = math.min(hit_to, hit_from + max_lines - 1)
  local first, last = hit_from, hit_to
  if hit_from == hit_to then
    first, last = math.max(1, hit_from - 2), math.min(n, hit_from + 2)
  end
  local text = {}
  for i = first, last do
    text[#text + 1] = (lines[i]:gsub("\t", "  "))
  end
  return { first = first, text = text, hit_from = hit_from, hit_to = hit_to }
end

--- A relative path that is safe to hand to `git show <base>:<path>`.
---@param rel string
function M.safe_rel(rel)
  return type(rel) == "string"
    and rel ~= ""
    and rel:sub(1, 1) ~= "/"
    and not rel:find("..", 1, true)
    and not rel:find("\0", 1, true)
end

--- Content of a file at the diff base (the "old" side).
---@param root string
---@param base string
---@param rel string
---@return string[]?
---@return string? err
function M.old_version(root, base, rel)
  local res = git.run({ "show", base .. ":" .. rel }, { cwd = root })
  if res.code ~= 0 then
    return nil, "no previous version of " .. rel
  end
  local lines = vim.split(res.stdout, "\n", { plain = true })
  if lines[#lines] == "" then
    lines[#lines] = nil
  end
  return lines
end

return M
