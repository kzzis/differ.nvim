--- Proposed changes shown in the code itself, before (and after) they are applied: the lines to
--- replace are marked, and the new text sits under them as virtual lines. Nothing in the file
--- changes until the user applies the proposal.
local config = require("differ.config")

local M = {}

M.ns = vim.api.nvim_create_namespace("differ-preview")

local MAX_LINES = 40 -- of the new text shown under the lines

---@param text string
---@return string[]
local function split(text)
  if text == "" then
    return {}
  end
  return vim.split((text:gsub("\r\n", "\n"):gsub("\n$", "")), "\n", { plain = true })
end
M.split = split

--- State of a proposal as shown in its title.
---@param edit DifferEdit
local function state_text(edit)
  return edit.state == "applied" and "✓ applied"
    or edit.state == "rejected" and "rejected"
    or edit.state == "failed" and "⚠ failed"
    or (edit.old == "" and "new file" or "proposed")
end

--- Virtual lines of a proposal: title, the new text (while it is not applied), why it failed, keys.
---@param edit DifferEdit
---@param i integer
---@param n integer
---@param hint string
---@param found boolean whether the lines to replace were found in the file
---@return table[]
function M.virt_lines(edit, i, n, hint, found)
  local title = ("  ╭─ ✎ %d/%d  %s"):format(i, n, state_text(edit))
  local desc = edit.description and edit.description ~= "" and ("  " .. edit.description:gsub("%s*\n%s*", " ")) or ""
  local lines = { { { title, "DifferEditTitle" }, { desc, "DifferMeta" } } }
  if edit.state ~= "applied" and edit.state ~= "rejected" then
    local new = split(edit.new)
    if #new == 0 then
      lines[#lines + 1] = { { "  │ ", "DifferMeta" }, { "(these lines are removed)", "DifferMeta" } }
    end
    for k, l in ipairs(new) do
      if k > MAX_LINES then
        lines[#lines + 1] = { { ("  │ … %d more lines (see the chat)"):format(#new - MAX_LINES), "DifferMeta" } }
        break
      end
      lines[#lines + 1] = { { "  │ ", "DifferMeta" }, { "+ " .. l:gsub("\t", "    "), "DifferEditAdd" } }
    end
  end
  if edit.error then
    lines[#lines + 1] = { { "  │ ⚠ " .. edit.error:gsub("%s*\n%s*", " "), "DifferError" } }
  elseif not found and edit.state ~= "applied" and edit.state ~= "rejected" and edit.old ~= "" then
    lines[#lines + 1] = { { "  │ ⚠ the text to replace is not in this file as it is now", "DifferError" } }
  end
  lines[#lines + 1] = { { "  ╰─ " .. hint, "DifferMeta" } }
  return lines
end

---@param buf integer?
function M.clear(buf)
  if buf and vim.api.nvim_buf_is_valid(buf) then
    vim.api.nvim_buf_clear_namespace(buf, M.ns, 0, -1)
  end
end

--- Show a proposal in the window that holds its file.
---@param win integer
---@param edit DifferEdit
---@param line integer? where the lines to replace (applied: the new lines) start; nil: not found
---@param i integer
---@param n integer
---@param hint string
function M.draw(win, edit, line, i, n, hint)
  local buf = vim.api.nvim_win_get_buf(win)
  local count = vim.api.nvim_buf_line_count(buf)
  M.clear(buf)
  local first, last = 1, 1
  if line then
    local marked = edit.state == "applied" and split(edit.new) or split(edit.old)
    first = math.min(line, count)
    last = math.min(first + math.max(#marked, 1) - 1, count)
    if edit.state ~= "rejected" and #marked > 0 then
      local group = edit.state == "applied" and "DifferEditAdd" or "DifferEditDel"
      for l = first, last do
        vim.api.nvim_buf_set_extmark(buf, M.ns, l - 1, 0, { line_hl_group = group, priority = 40 })
      end
    end
  end
  local empty = count == 1 and vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] == ""
  vim.api.nvim_buf_set_extmark(buf, M.ns, last - 1, 0, {
    virt_lines = M.virt_lines(edit, i, n, hint, line ~= nil),
    virt_lines_above = empty, -- a new file: the text stands where it will be
  })
  vim.api.nvim_win_call(win, function()
    vim.fn.winrestview({ topline = math.max(1, first - 5) })
    pcall(vim.api.nvim_win_set_cursor, win, { first, 0 })
  end)
end

--- The keys shown under a proposal.
---@param edit DifferEdit
---@param i integer
---@param n integer
---@return string
function M.hint(edit, i, n)
  local keys = config.options.keys
  local parts = {}
  local function add(key, what)
    if key then
      parts[#parts + 1] = key .. " " .. what
    end
  end
  if edit.state == "applied" then
    add(keys.undo_edit, "undo")
  elseif edit.state ~= "rejected" then
    add(keys.apply_edit, "apply")
    add(keys.reject_edit, "reject")
  end
  if i < n then
    add(keys.tour_next, "next")
  end
  if i > 1 then
    add(keys.tour_prev, "back")
  end
  add(keys.tour_end, "close")
  return table.concat(parts, " · ")
end

return M
