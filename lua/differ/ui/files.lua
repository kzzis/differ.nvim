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

---@class DifferFilesOpts
---@field width integer window width
---@field icon fun(name: string): string?, string? icon provider (default: M.default_icon)

--- Lines of the file list. Line 1 = title, line 2 = blank, entry i is on line i + 2.
--- Each entry: `<icon> <name> <dir/>`; the status (`??`, `M`, ...) is returned separately and
--- shown right-aligned as virtual text. Long directories are shortened to fit the width.
---@param files DifferChange[]
---@param opts DifferFilesOpts?
---@return string[] lines
---@return DifferFilesMark[] marks
---@return DifferFilesVirt[] virts
function M.render(files, opts)
  opts = opts or {}
  local width = opts.width or 40
  local icon_of = opts.icon or M.default_icon
  local lines = { string.format("Changes (%d)", #files), "" }
  local marks = { { 0, 0, #lines[1], "Title" } }
  local virts = {}

  for _, f in ipairs(files) do
    local name = vim.fs.basename(f.path)
    local dir = vim.fs.dirname(f.path)
    dir = (dir == "." or dir == "") and "" or (dir .. "/")
    local status = f.untracked and "??" or f.status
    local row = #lines

    local icon, icon_hl = icon_of(name)
    local prefix = icon and (icon .. " ") or ""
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
    lines[#lines + 1] = line
    if icon and icon_hl then
      marks[#marks + 1] = { row, 0, #icon, icon_hl }
    end
    if tail ~= "" then
      marks[#marks + 1] = { row, #prefix + #text_name, #line, "DifferDir" }
    end
    virts[#virts + 1] = { row, status, STATUS_HL[status] or "Normal" }
  end
  return lines, marks, virts
end

--- Index of the file shown on a buffer line, or nil for the title lines.
---@param lnum integer 1-based
---@param count integer number of files
function M.index_at(lnum, count)
  local i = lnum - 2
  if i >= 1 and i <= count then
    return i
  end
end

---@param idx integer
function M.line_of(idx)
  return idx + 2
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
