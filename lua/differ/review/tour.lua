--- Code tours: an answer given as ordered steps through the code. Each step is shown in the code
--- itself: the lines are marked and the explanation sits under them as virtual lines, so files
--- are never changed.
local config = require("differ.config")
local explain = require("differ.review.explain")

local M = {}

M.ns = vim.api.nvim_create_namespace("differ-tour")

M.DEFAULT_QUESTION = "この処理の流れを、順番にコードをたどりながら説明して"

--- Added to the prompt of a tour.
M.INSTRUCTIONS = table.concat({
  "Answer as a guided tour: put the steps in `tour`, in the order the code runs (or the order that is easiest to follow).",
  "The editor jumps to each step and shows its `text` right under the lines, so each step explains exactly the lines it points at,",
  "says what happens there and what leads to the next step, in at most 5 short lines of plain text without headings.",
  "Read the files first and follow calls into other files. `file` is relative to the repository root, `line` is the current 1-based line,",
  "and `end_line` ends a short range (at most about 15 lines). Point only at code that exists now. Use 3 to 12 steps.",
  "`message` is a summary of the whole flow in 1 to 3 sentences; leave `references` and `edits` empty.",
}, " ")

--- Added to the prompt of an ordinary question (review.auto_tour): the AI decides.
M.AUTO = table.concat({
  "If this question asks for the flow or order of the code (in what order something runs, what happens when ..., how a process works from start to end),",
  "answer it in `message` as usual and also give a guided tour in `tour`: 3 to 12 steps in the order the code runs.",
  "The editor jumps to each step and shows its `text` right under the lines: at most 5 short lines of plain text about exactly those lines.",
  "`file` is relative to the repository root, `line` is the current 1-based line, `end_line` ends a short range. Read the files first and point only at code that exists now.",
  "Code sent with the question may just be where the cursor was: if the question is about something else, search the repository for it.",
  "For any other question, and whenever you propose edits, leave `tour` empty.",
}, " ")

local MAX_STEPS = 30
local MAX_BELOW = 15 -- the explanation stays near the first line of a long range

---@class DifferTourStep
---@field file string
---@field line integer
---@field end_line integer?
---@field text string

--- Usable steps of an answer (untrusted: paths are resolved when a step is shown).
---@param raw any
---@return DifferTourStep[]
function M.normalize(raw)
  local out = {}
  for _, s in ipairs(type(raw) == "table" and raw or {}) do
    local line = type(s) == "table" and tonumber(s.line)
    if line and line >= 1 and type(s.file) == "string" and s.file ~= "" and #out < MAX_STEPS then
      local last = tonumber(s.end_line)
      out[#out + 1] = {
        file = s.file,
        line = math.floor(line),
        end_line = last and last > line and math.floor(last) or nil,
        text = type(s.text) == "string" and vim.trim(s.text) or "",
      }
    end
  end
  return out
end

--- Virtual lines of a step.
---@param step DifferTourStep
---@param i integer
---@param n integer
---@param width integer
---@param hint string
---@return table[]
function M.virt_lines(step, i, n, width, hint)
  local lines = { { { ("  ╭─ %s %d/%d"):format(config.options.ui.icons.tour, i, n), "DifferTourTitle" } } }
  for _, l in ipairs(explain.wrap(step.text, width - 6)) do
    lines[#lines + 1] = { { "  │ ", "DifferMeta" }, { l, "DifferTour" } }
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

--- Mark the lines of a step and show its explanation under them.
---@param win integer
---@param step DifferTourStep
---@param i integer
---@param n integer
---@param hint string
function M.draw(win, step, i, n, hint)
  local buf = vim.api.nvim_win_get_buf(win)
  local count = vim.api.nvim_buf_line_count(buf)
  local first = math.min(step.line, count)
  local last = math.min(math.max(step.end_line or first, first), count)
  M.clear(buf)
  for l = first, last do
    vim.api.nvim_buf_set_extmark(buf, M.ns, l - 1, 0, { line_hl_group = "DifferTourLine", priority = 40 })
  end
  local width = vim.api.nvim_win_get_width(win) - vim.fn.getwininfo(win)[1].textoff
  local at = math.min(last, first + MAX_BELOW - 1)
  vim.api.nvim_buf_set_extmark(
    buf,
    M.ns,
    at - 1,
    0,
    { virt_lines = M.virt_lines(step, i, n, math.min(width, 100), hint) }
  )
  vim.api.nvim_win_call(win, function()
    vim.fn.winrestview({ topline = math.max(1, first - 5) }) -- some lines above, room for the text below
  end)
end

return M
