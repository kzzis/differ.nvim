--- Inline "why was it implemented this way" notes under a hunk of the diff.
--- Notes are virtual lines only: the source, the git index and the diff text are never touched.
--- A note belongs to the CONTENT of a hunk (its key), so it can never end up on other lines after
--- the changes are reloaded: when the hunk changes, its note is dropped.
local config = require("differ.config")

local M = {}

M.ns = vim.api.nvim_create_namespace("differ-explain")

M.DEFAULT_QUESTION = "なぜこの実装にした？変更の狙いとトレードオフを短く説明して"

M.INSTRUCTIONS = table.concat({
  "Answer for a short note shown under the hunk: at most 6 short lines of plain text, no headings and no tables.",
  "Explain the intent and the trade-offs of the code in question. Base it on the diff (and on the repository files when needed).",
  "If the intent cannot be confirmed from the code or comments, say explicitly that this is an inference from the diff.",
  "Do not mention line numbers.",
}, " ")

---@class DifferNote
---@field state "pending"|"done"|"error"
---@field text string?
---@field question string?
---@field hunk string? key of its hunk (the note's own key for a whole-hunk note)
---@field first integer? first line of the selection in hunk.lines (selection notes only)
---@field last integer?

--- Identity of a hunk: its file and its lines (not its position).
---@param path string
---@param hunk DifferHunk
---@return string
function M.hunk_key(path, hunk)
  local parts = { path }
  for _, l in ipairs(hunk.lines) do
    parts[#parts + 1] = l.type .. ":" .. l.text
  end
  return vim.fn.sha256(table.concat(parts, "\1"))
end

--- Key of a note about some lines of a hunk.
---@param base string hunk key
---@param first integer
---@param last integer
---@return string
function M.range_key(base, first, last)
  return base .. "@" .. first .. "-" .. last
end

---@param files DifferChange[]
---@return table<string, boolean> set of the keys of every hunk of every file
function M.current_keys(files)
  local set = {}
  for _, f in ipairs(files) do
    for _, h in ipairs(f.hunks) do
      set[M.hunk_key(f.path, h)] = true
    end
  end
  return set
end

--- Remove notes whose hunk no longer exists.
---@param notes table<string, DifferNote>
---@param files DifferChange[]
---@return string[] removed keys
function M.prune(notes, files)
  local keep, removed = M.current_keys(files), {}
  for key, note in pairs(notes) do
    if not keep[note.hunk or key] then
      removed[#removed + 1] = key
    end
  end
  for _, key in ipairs(removed) do
    notes[key] = nil
  end
  return removed
end

--- Wrap text to display width `width` (breaks at spaces when possible, otherwise between characters).
---@param text string
---@param width integer
---@return string[]
function M.wrap(text, width)
  width = math.max(width, 4)
  local out = {}
  for _, para in ipairs(vim.split(text, "\n", { plain = true })) do
    para = vim.trim(para)
    if para == "" then
      out[#out + 1] = ""
    else
      local line, w = "", 0
      for i = 0, vim.fn.strchars(para) - 1 do
        local ch = vim.fn.strcharpart(para, i, 1)
        local cw = vim.fn.strdisplaywidth(ch)
        if w + cw > width then
          local cut = ch ~= " " and line:match("^.*()%s%S+$") or nil
          if ch ~= " " and line:match("%s$") then
            out[#out + 1] = vim.trim(line)
            line, w = "", 0
          elseif cut and cut > 1 then
            out[#out + 1] = vim.trim(line:sub(1, cut - 1))
            line = line:sub(cut + 1)
            w = vim.fn.strdisplaywidth(line)
          else
            out[#out + 1] = line
            line, w = "", 0
          end
        end
        if not (line == "" and ch == " ") then
          line = line .. ch
          w = w + cw
        end
      end
      if line ~= "" then
        out[#out + 1] = line
      end
    end
  end
  return out
end

--- Virtual lines of a note.
---@param note DifferNote
---@param width integer
---@return table[] virt_lines
function M.virt_lines(note, width)
  local title = config.options.ui.icons.note .. (note.first and " Why these lines" or " Why this change")
  local body, group = {}, "DifferExplain"
  if note.state == "pending" then
    title = title .. "  …thinking"
  elseif note.state == "error" then
    group = "DifferError"
    body = M.wrap("⚠ " .. (note.text or "failed"), width)
  else
    local text = vim.trim(note.text or "")
    body = M.wrap(text ~= "" and text or "(the AI returned an empty answer)", width)
  end
  local lines = { { { "  ╭─ " .. title, "DifferExplainTitle" } } }
  for _, l in ipairs(body) do
    lines[#lines + 1] = { { "  │ ", "DifferMeta" }, { l, group } }
  end
  lines[#lines + 1] = { { "  ╰─", "DifferMeta" } }
  return lines
end

--- Draw the notes of the displayed file (under their hunk header). Clears the previous ones.
---@param buf integer diff buffer
---@param r DifferRendered
---@param file DifferChange?
---@param state { notes: table<string, DifferNote>, visible: boolean }
---@param width integer text width available for a note
function M.apply(buf, r, file, state, width)
  vim.api.nvim_buf_clear_namespace(buf, M.ns, 0, -1)
  if not file or not state.visible then
    return
  end
  local index = {}
  for hi, h in ipairs(file.hunks) do
    index[M.hunk_key(file.path, h)] = hi
  end
  for key, note in pairs(state.notes) do
    local hi = index[note.hunk or key]
    local header = hi and r.hunks[hi]
    if header then
      -- a whole-hunk note sits under the hunk header; a note about some lines under the last of them
      local row = header + (note.last or 0)
      pcall(vim.api.nvim_buf_set_extmark, buf, M.ns, row - 1, 0, { virt_lines = M.virt_lines(note, width) })
    end
  end
end

return M
