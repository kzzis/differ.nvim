--- Changes proposed by the AI. The AI itself stays read-only: it only describes an edit
--- (replace `old_string` with `new_string` in `file`), and differ writes it when the user applies it.
--- Everything in a proposal is untrusted and checked again right before writing.
local navigation = require("differ.navigation")
local prompt = require("differ.ai.prompt")

local M = {}

---@class DifferEdit
---@field file string path relative to the repository root, as the AI wrote it
---@field old string text to replace ("" = create a new file)
---@field new string replacement
---@field description string?
---@field state "pending"|"applied"|"rejected"|"failed"
---@field error string? why applying failed
---@field line integer? where the change starts in the file (known once found or applied)
---@field undo { abs: string, rel: string, before: string?, after: string }? what applying wrote (before = nil: it created the file)

--- Proposals from a response, keeping only well-formed ones.
---@param list any
---@return DifferEdit[]
function M.normalize(list)
  local out = {}
  if type(list) ~= "table" then
    return out
  end
  for _, e in ipairs(list) do
    if
      type(e) == "table"
      and type(e.file) == "string"
      and e.file ~= ""
      and type(e.old_string) == "string"
      and type(e.new_string) == "string"
      and e.old_string ~= e.new_string
    then
      out[#out + 1] = {
        file = e.file,
        old = e.old_string,
        new = e.new_string,
        description = type(e.description) == "string" and e.description or nil,
        state = "pending",
      }
    end
  end
  return out
end

--- Plain (not pattern) occurrences of `needle` in `hay`: the count and the first position.
---@return integer count
---@return integer? first byte position of the first match
local function occurrences(hay, needle)
  local n, first, init = 0, nil, 1
  while true do
    local s, e = hay:find(needle, init, true)
    if not s then
      return n, first
    end
    n, first, init = n + 1, first or s, e + 1
  end
end

---@param content string
---@param pos integer byte position
local function line_at(content, pos)
  local _, newlines = content:sub(1, pos - 1):gsub("\n", "")
  return newlines + 1
end

---@param path string
---@return string?
local function read(path)
  local f = io.open(path, "rb")
  if not f then
    return nil
  end
  local s = f:read("*a")
  f:close()
  return s
end

---@param path string
---@param content string
---@return boolean ok
local function write(path, content)
  local f = io.open(path, "wb")
  if not f then
    return false
  end
  local ok = f:write(content) ~= nil
  f:close()
  return ok
end

---@param a string
---@param b string
local function same_path(a, b)
  local function norm(p)
    p = navigation.realpath(p) or vim.fs.normalize(p)
    return vim.fn.has("win32") == 1 and p:lower() or p
  end
  return norm(a) == norm(b)
end

--- The loaded buffer showing a file, if any.
---@param abs string
---@return integer?
local function buffer_of(abs)
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(b) and vim.bo[b].buftype == "" then
      local name = vim.api.nvim_buf_get_name(b)
      if name ~= "" and same_path(name, abs) then
        return b
      end
    end
  end
end

--- Read a buffer that has no unsaved changes again from disk.
---@param buf integer?
local function reload(buf)
  if buf and vim.api.nvim_buf_is_valid(buf) then
    pcall(vim.api.nvim_buf_call, buf, function()
      vim.cmd("silent! edit")
    end)
  end
end

--- A relative path that may name a file to create: no absolute paths, drive letters, `..`,
--- backslashes or NUL.
---@param rel string
local function safe_new_rel(rel)
  return navigation.safe_rel(rel) and not rel:find("\\", 1, true) and not rel:match("^%a:")
end

---@param rel string
local function in_git_dir(rel)
  return rel == ".git" or rel:sub(1, 5) == ".git/"
end

--- Find where a pending proposal applies in the current file, without changing anything.
---@param root string
---@param edit DifferEdit
---@return integer? line
function M.locate(root, edit)
  if edit.old == "" then
    return 1
  end
  local resolved = navigation.resolve(root, edit.file)
  local content = resolved and read(resolved.abs)
  if not content then
    return nil
  end
  local n, first = occurrences(content, edit.old)
  if n ~= 1 and content:find("\r\n", 1, true) then
    n, first = occurrences(content, (edit.old:gsub("\r?\n", "\r\n")))
  end
  return n == 1 and first and line_at(content, first) or nil
end

---@class DifferApplyOpts
---@field exclude string[]? files that are never touched (ai.exclude)

--- Write one proposal into the repository. Checks, in order: the path stays inside the repository
--- (symlinks included) and outside .git, the file is not excluded, its buffer has no unsaved changes,
--- and `old` occurs exactly once (an empty `old` creates a file that must not exist yet).
---@param root string repository root
---@param edit DifferEdit
---@param opts DifferApplyOpts?
---@return boolean ok
---@return string? err
---@return { rel: string, abs: string, line: integer }? where it was written
function M.apply(root, edit, opts)
  opts = opts or {}
  local real_root = navigation.realpath(root)
  if not real_root then
    return false, "the repository is not available"
  end

  local abs, rel, content, exists
  if edit.old == "" then
    rel = edit.file
    if not safe_new_rel(rel) then
      return false, "refused path: " .. tostring(edit.file)
    end
    abs = real_root .. "/" .. rel
    if vim.uv.fs_stat(abs) then
      return false, rel .. " already exists (an empty old text only creates new files)"
    end
    -- the nearest existing parent must be inside the repository (no symlinked directory out of it)
    local parent = vim.fs.dirname(abs)
    while parent and not vim.uv.fs_stat(parent) do
      local up = vim.fs.dirname(parent)
      if up == parent then
        break
      end
      parent = up
    end
    local real_parent = parent and navigation.realpath(parent)
    if not (real_parent and navigation.within(real_root, real_parent)) then
      return false, "refused path outside the repository: " .. rel
    end
    content, exists = "", false
  else
    local resolved, err = navigation.resolve(root, edit.file)
    if not resolved then
      return false, (err == "outside" and "refused path outside the repository: " or "file not found: ") .. edit.file
    end
    abs, rel, exists = resolved.abs, resolved.rel, true
  end
  if in_git_dir(rel) then
    return false, "refused: " .. rel .. " is inside .git"
  end
  if prompt.is_excluded(rel, opts.exclude) then
    return false, rel .. " is excluded (ai.exclude)"
  end
  local buf = buffer_of(abs)
  if buf and vim.bo[buf].modified then
    return false, rel .. " has unsaved changes in Neovim; save or discard them first"
  end

  local old, new = edit.old, edit.new
  local start, before
  if exists then
    content = read(abs)
    before = content
    if not content then
      return false, "cannot read " .. rel
    end
    local n, first = occurrences(content, old)
    if n ~= 1 and content:find("\r\n", 1, true) and not old:find("\r", 1, true) then
      -- the file uses CRLF line endings; the proposal was written with LF
      local o2 = old:gsub("\r?\n", "\r\n")
      local n2, first2 = occurrences(content, o2)
      if n2 == 1 then
        old, new, n, first = o2, (new:gsub("\r?\n", "\r\n")), n2, first2
      end
    end
    if n == 0 then
      return false, "the text to replace is no longer in " .. rel .. " (the file changed, or the proposal is wrong)"
    elseif n > 1 then
      return false, string.format("the text to replace occurs %d times in %s; ask for a more specific change", n, rel)
    end
    start = first
    content = content:sub(1, first - 1) .. new .. content:sub(first + #old)
  else
    vim.fn.mkdir(vim.fs.dirname(abs), "p")
    start, content = 1, new
  end

  if not write(abs, content) then
    return false, "cannot write " .. rel
  end
  reload(buf)
  edit.undo = { abs = abs, rel = rel, before = before, after = content }
  return true, nil, { rel = rel, abs = abs, line = line_at(content, start) }
end

--- Take an applied proposal back: the file gets the text it had before (a file the proposal created
--- is removed). Only while the file is exactly as applying left it, and its buffer has no unsaved
--- changes; otherwise nothing is touched.
---@param edit DifferEdit
---@return boolean ok
---@return string? err
function M.revert(edit)
  local u = edit.undo
  if not u then
    return false, "nothing to undo"
  end
  local buf = buffer_of(u.abs)
  if buf and vim.bo[buf].modified then
    return false, u.rel .. " has unsaved changes in Neovim; save or discard them first"
  end
  if read(u.abs) ~= u.after then
    return false, u.rel .. " changed after the change was applied; undo it in the file (or with git)"
  end
  if u.before == nil then
    if not os.remove(u.abs) then
      return false, "cannot remove " .. u.rel
    end
  elseif not write(u.abs, u.before) then
    return false, "cannot write " .. u.rel
  end
  reload(buf)
  edit.undo = nil
  return true
end

--- The file a proposal is about, checked like `apply` checks it (a new file: where it would be
--- created). For showing the proposal; `apply` checks everything again.
---@param root string
---@param edit DifferEdit
---@return { abs: string, rel: string }? target
---@return string? err
function M.target(root, edit)
  if edit.old == "" then
    local real_root = navigation.realpath(root)
    if not (real_root and safe_new_rel(edit.file)) or in_git_dir(edit.file) then
      return nil, "refused path: " .. tostring(edit.file)
    end
    local abs = real_root .. "/" .. edit.file
    local parent = vim.fs.dirname(abs)
    while parent and not vim.uv.fs_stat(parent) do
      local up = vim.fs.dirname(parent)
      if up == parent then
        break
      end
      parent = up
    end
    local real_parent = parent and navigation.realpath(parent)
    if not (real_parent and navigation.within(real_root, real_parent)) then
      return nil, "refused path outside the repository: " .. edit.file
    end
    return { abs = abs, rel = edit.file }
  end
  local resolved, err = navigation.resolve(root, edit.file)
  if not resolved then
    return nil, (err == "outside" and "refused path outside the repository: " or "file not found: ") .. edit.file
  end
  return { abs = resolved.abs, rel = resolved.rel }
end

--- Lines shown for a proposal in the chat: removed lines with "- ", added lines with "+ ".
---@param edit DifferEdit
---@param max integer? at most this many lines per side
---@return { [1]: string, [2]: "del"|"add"|"more" }[]
function M.preview(edit, max)
  max = max or 12
  local out = {}
  local function side(text, sign, kind)
    if text == "" then
      return
    end
    local lines = vim.split((text:gsub("\r\n", "\n"):gsub("\n$", "")), "\n", { plain = true })
    for i, l in ipairs(lines) do
      if i > max then
        out[#out + 1] = { string.format("  … %d more line%s", #lines - max, #lines - max == 1 and "" or "s"), "more" }
        break
      end
      out[#out + 1] = { sign .. (l:gsub("\t", "  ")), kind }
    end
  end
  side(edit.old, "- ", "del")
  side(edit.new, "+ ", "add")
  return out
end

--- What happened to the proposals since the AI last heard, for the next prompt.
---@param events { file: string, state: string, error: string? }[]
---@return string?
function M.report(events)
  if #events == 0 then
    return nil
  end
  local lines = { "Since your last answer, the user handled your proposed edits:" }
  for _, ev in ipairs(events) do
    local what = ev.state == "applied" and "applied"
      or ev.state == "rejected" and "rejected"
      or ev.state == "undone" and "applied, then undone (the file is as it was before)"
      or ("could not be applied (" .. (ev.error or "error") .. ")")
    lines[#lines + 1] = "- " .. ev.file .. ": " .. what
  end
  return table.concat(lines, "\n")
end

return M
