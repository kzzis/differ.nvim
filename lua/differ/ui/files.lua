local M = {}

M.ns = vim.api.nvim_create_namespace("differ-files")

local STATUS_HL = { A = "Added", M = "Changed", D = "Removed", R = "Changed", ["??"] = "DiagnosticInfo" }

---@class DifferFilesMark
---@field [1] integer 0-based line
---@field [2] integer start col
---@field [3] integer end col
---@field [4] string group

---@class DifferFilesVirt
---@field [1] integer 0-based line
---@field [2] string text shown at the right edge
---@field [3] string group

--- File icon from nvim-web-devicons or mini.icons when one of them is installed.
---@param name string file name
---@return string? icon
---@return string? highlight group
function M.default_icon(name)
  local ok, devicons = pcall(require, "nvim-web-devicons")
  if ok then
    local icon, hl = devicons.get_icon(name, vim.fn.fnamemodify(name, ":e"), { default = true })
    return icon, hl
  end
  local ok_mini, mini = pcall(require, "mini.icons")
  if ok_mini then
    local icon, hl = mini.get("file", name)
    return icon, hl
  end
end

local function dw(s)
  return vim.fn.strdisplaywidth(s)
end

--- Shorten `s` to at most `max` display columns, ending with "…".
---@param s string
---@param max integer
function M.truncate(s, max)
  if dw(s) <= max then
    return s
  end
  if max <= 1 then
    return max == 1 and "…" or ""
  end
  local out, width = {}, 0
  for i = 0, vim.fn.strchars(s) - 1 do
    local ch = vim.fn.strcharpart(s, i, 1)
    local w = dw(ch)
    if width + w > max - 1 then
      break
    end
    out[#out + 1] = ch
    width = width + w
  end
  return table.concat(out) .. "…"
end

--- Directory icon from mini.icons when it is installed (nvim-web-devicons has none).
---@param name string directory name
---@return string? icon
---@return string? highlight group
function M.default_dir_icon(name)
  local ok_mini, mini = pcall(require, "mini.icons")
  if ok_mini then
    local icon, hl = mini.get("directory", name)
    return icon, hl
  end
end

---@class DifferFilesOpts
---@field width integer window width
---@field view "list"|"tree"? layout of the list (default "list")
---@field icon fun(name: string): string?, string? icon provider (default: M.default_icon)
---@field dir_icon fun(name: string): string?, string? directory icon provider for the tree (default: M.default_dir_icon)

--- Where each file ended up on screen.
---@class DifferFilesMap
---@field rows table<integer, integer> 1-based buffer line -> file index (directory and title lines are absent)
---@field lines table<integer, integer> file index -> 1-based buffer line
---@field order integer[] file indexes in display order (what ]f / [f follow)

--- One file row: `<indent><icon> <name>[ <dir/>][ ← old]`, fitted to the width.
---@param f DifferChange
---@param row integer 0-based line
---@param indent string leading spaces (tree view)
---@param with_dir boolean show the directory after the name (list view)
---@return string line
---@return DifferFilesMark[] marks
---@return DifferFilesVirt virt
local function file_row(f, row, indent, with_dir, width, icon_of)
  local name = vim.fs.basename(f.path)
  local dir = ""
  if with_dir then
    dir = vim.fs.dirname(f.path)
    dir = (dir == "." or dir == "") and "" or (dir .. "/")
  end
  local status = f.untracked and "??" or f.status
  local marks = {}

  local icon, icon_hl = icon_of(name)
  local prefix = indent .. (icon and (icon .. " ") or "")
  -- room for the name and directory: window width minus the status column and a gap
  local avail = width - dw(status) - 2
  local extra = ""
  if f.old_path and vim.fs.basename(f.old_path) ~= name then
    extra = "← " .. vim.fs.basename(f.old_path)
  end

  local text_name = name
  if dw(prefix) + dw(text_name) > avail then
    text_name, dir, extra = M.truncate(name, math.max(avail - dw(prefix), 1)), "", ""
  end
  local rest = avail - dw(prefix) - dw(text_name)
  local tail = ""
  if dir ~= "" and rest >= 5 then
    tail = " " .. M.truncate(dir, rest - 1)
    rest = rest - dw(tail)
  end
  if extra ~= "" and rest >= dw(extra) + 1 then
    tail = tail .. " " .. extra
  end

  local line = prefix .. text_name .. tail
  if icon and icon_hl then
    marks[#marks + 1] = { row, #indent, #indent + #icon, icon_hl }
  end
  if tail ~= "" then
    marks[#marks + 1] = { row, #prefix + #text_name, #line, "DifferDir" }
  end
  return line, marks, { row, status, STATUS_HL[status] or "Normal" }
end

---@class DifferFilesNode
---@field dirs table<string, DifferFilesNode>
---@field files integer[] file indexes directly in this directory

--- Directory tree of the changed files.
---@param files DifferChange[]
---@return DifferFilesNode
local function build_tree(files)
  local root = { dirs = {}, files = {} }
  for i, f in ipairs(files) do
    local node = root
    local parts = vim.split(f.path, "/", { plain = true })
    for k = 1, #parts - 1 do
      local part = parts[k]
      node.dirs[part] = node.dirs[part] or { dirs = {}, files = {} }
      node = node.dirs[part]
    end
    node.files[#node.files + 1] = i
  end
  return root
end

---@param node DifferFilesNode
local function dir_names(node)
  local names = vim.tbl_keys(node.dirs)
  table.sort(names)
  return names
end

--- Lines of the file list. Line 1 = title, line 2 = blank, then the entries.
---
--- "list": one row per file, `<icon> <name> <dir/>`, in the order of `files`.
--- "tree": directories first, then the files of each directory, indented by depth. A directory
--- whose only content is one subdirectory is shown on one line with it (`src/app/`).
---
--- The status (`??`, `M`, ...) is returned separately and shown right-aligned as virtual text.
--- Long names and directories are shortened to fit the width.
---@param files DifferChange[]
---@param opts DifferFilesOpts?
---@return string[] lines
---@return DifferFilesMark[] marks
---@return DifferFilesVirt[] virts
---@return DifferFilesMap map
function M.render(files, opts)
  opts = opts or {}
  local width = opts.width or 40
  local icon_of = opts.icon or M.default_icon
  local lines = { string.format("Changes (%d)", #files), "" }
  local marks = { { 0, 0, #lines[1], "Title" } }
  local virts = {}
  local map = { rows = {}, lines = {}, order = {} }

  local function add_file(i, indent, with_dir)
    local row = #lines
    local line, m, v = file_row(files[i], row, indent, with_dir, width, icon_of)
    lines[#lines + 1] = line
    vim.list_extend(marks, m)
    virts[#virts + 1] = v
    map.rows[row + 1], map.lines[i] = i, row + 1
    map.order[#map.order + 1] = i
  end

  if opts.view ~= "tree" then
    for i in ipairs(files) do
      add_file(i, "", true)
    end
    return lines, marks, virts, map
  end

  local dir_icon_of = opts.dir_icon or M.default_dir_icon
  ---@param node DifferFilesNode
  ---@param depth integer
  local function walk(node, depth)
    local indent = string.rep("  ", depth)
    for _, name in ipairs(dir_names(node)) do
      local child, label = node.dirs[name], name
      -- fold chains of single subdirectories into one line
      while #child.files == 0 and vim.tbl_count(child.dirs) == 1 do
        local only = next(child.dirs)
        label, child = label .. "/" .. only, child.dirs[only]
      end
      local row = #lines
      local icon, icon_hl = dir_icon_of(label)
      local prefix = indent .. (icon and (icon .. " ") or "")
      local text = M.truncate(label .. "/", math.max(width - 1 - dw(prefix), 1))
      lines[#lines + 1] = prefix .. text
      if icon and icon_hl then
        marks[#marks + 1] = { row, #indent, #indent + #icon, icon_hl }
      end
      marks[#marks + 1] = { row, #prefix, #prefix + #text, "DifferDir" }
      walk(child, depth + 1)
    end
    for _, i in ipairs(node.files) do
      add_file(i, indent, false)
    end
  end
  walk(build_tree(files), 0)
  return lines, marks, virts, map
end

--- Index of the file shown on a buffer line, or nil for the title and directory lines.
---@param map DifferFilesMap
---@param lnum integer 1-based
---@return integer?
function M.index_at(map, lnum)
  return map and map.rows[lnum]
end

--- Buffer line (1-based) of a file, or nil when it is not shown.
---@param map DifferFilesMap
---@param idx integer
---@return integer?
function M.line_of(map, idx)
  return map and map.lines[idx]
end

---@param buf integer
---@param lines string[]
---@param marks DifferFilesMark[]
---@param virts DifferFilesVirt[]?
function M.apply(buf, lines, marks, virts)
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  vim.api.nvim_buf_clear_namespace(buf, M.ns, 0, -1)
  for _, m in ipairs(marks) do
    vim.api.nvim_buf_set_extmark(buf, M.ns, m[1], m[2], { end_col = m[3], hl_group = m[4] })
  end
  for _, v in ipairs(virts or {}) do
    vim.api.nvim_buf_set_extmark(buf, M.ns, v[1], 0, { virt_text = { { v[2], v[3] } }, virt_text_pos = "right_align" })
  end
end

return M
