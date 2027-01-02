local compat = require("differ.compat")
local syntax = require("differ.ui.syntax")

local M = {}

M.ns = vim.api.nvim_create_namespace("differ-diff")

-- extmark priorities: line background < syntax < gutter < word diff
local P_LINE, P_SYNTAX, P_GUTTER, P_WORD = 10, 100, 150, 200

---@class DifferMark
---@field [1] integer 1-based buffer line
---@field [2] integer start col (bytes)
---@field [3] integer end col (bytes)
---@field [4] string highlight group
---@field [5] integer priority

---@class DifferRendered
---@field lines string[]
---@field hl { [1]: integer, [2]: string }[] 1-based line, highlight group (whole line)
---@field marks DifferMark[] character-level highlights
---@field map table<integer, { kind: string, hunk: integer?, line: DifferDiffLine?, hunk_data: DifferHunk? }>
---@field hunks integer[] 1-based buffer lines of hunk headers
---@field code_col integer byte offset where the code starts on a diff line
---@field gutter_end integer byte offset where the sign column starts

--- Pure: build the unified-diff buffer content for one file.
---@param file DifferChange?
---@return DifferRendered
function M.render(file)
  local r = { lines = {}, hl = {}, marks = {}, map = {}, hunks = {}, code_col = 0, gutter_end = 0 }
  local function push(text, group, entry)
    r.lines[#r.lines + 1] = text
    if group then
      r.hl[#r.hl + 1] = { #r.lines, group }
    end
    r.map[#r.lines] = entry or { kind = "note" }
  end

  if not file then
    push("No changes", "Comment")
    return r
  end

  local name = file.old_path and (file.old_path .. " → " .. file.path) or file.path
  local suffix = file.binary and "" or string.format("  +%d -%d", file.added, file.deleted)
  push(
    string.format("%s  (%s%s)%s", name, file.status, file.untracked and ", untracked" or "", suffix),
    "Title",
    { kind = "file" }
  )
  push("")

  if file.binary then
    push("Binary file: no text diff", "Comment")
    return r
  end
  if #file.hunks == 0 then
    push("(no content changes)", "Comment")
    return r
  end

  local maxn = 0
  for _, h in ipairs(file.hunks) do
    maxn = math.max(maxn, h.old_start + h.old_count, h.new_start + h.new_count)
  end
  local w = math.max(3, #tostring(maxn))
  local gutter_fmt = "%" .. w .. "s %" .. w .. "s │"
  r.gutter_end = #string.format(gutter_fmt, "", "")
  r.code_col = r.gutter_end + 2 -- sign + space

  for hi, h in ipairs(file.hunks) do
    r.hunks[#r.hunks + 1] = #r.lines + 1
    local header = string.format("@@ -%d,%d +%d,%d @@", h.old_start, h.old_count, h.new_start, h.new_count)
    if h.header ~= "" then
      header = header .. " " .. h.header
    end
    push(header, "Special", { kind = "hunk", hunk = hi, hunk_data = h })
    for _, l in ipairs(h.lines) do
      local sign = l.type == "add" and "+" or (l.type == "del" and "-" or " ")
      local group = l.type == "add" and "DiffAdd" or (l.type == "del" and "DiffDelete" or nil)
      push(
        string.format(gutter_fmt, l.old or "", l.new or "") .. sign .. " " .. l.text,
        group,
        { kind = "line", hunk = hi, line = l }
      )
    end
  end
  return r
end

-- Word-level diff ------------------------------------------------------------

---@param s string
---@return { text: string, s: integer, e: integer }[] tokens with 0-based [s, e) byte offsets
local function tokenize(s)
  local tokens, pos = {}, 1
  while pos <= #s do
    local m = s:match("^%w+", pos)
      or s:match("^%s+", pos)
      or s:match("^[%z\1-\127\194-\244][\128-\191]*", pos)
      or s:sub(pos, pos)
    tokens[#tokens + 1] = { text = m, s = pos - 1, e = pos - 1 + #m }
    pos = pos + #m
  end
  return tokens
end

--- Changed byte ranges of two lines: { {s, e}... } for a and for b.
---@return { [1]: integer, [2]: integer }[]?, { [1]: integer, [2]: integer }[]?
function M.word_ranges(a, b)
  local ta, tb = tokenize(a), tokenize(b)
  if #ta == 0 or #tb == 0 then
    return nil
  end
  local function joined(t)
    local parts = {}
    for i, tok in ipairs(t) do
      parts[i] = tok.text
    end
    return table.concat(parts, "\n") .. "\n"
  end
  local ok, idx = pcall(compat.diff, joined(ta), joined(tb), { result_type = "indices", algorithm = "myers" })
  if not ok or not idx then
    return nil
  end
  local ra, rb = {}, {}
  local words_a, words_b, changed_a, changed_b = 0, 0, 0, 0
  for _, t in ipairs(ta) do
    words_a = words_a + (t.text:match("^%s") and 0 or 1)
  end
  for _, t in ipairs(tb) do
    words_b = words_b + (t.text:match("^%s") and 0 or 1)
  end
  --- Record changed tokens [start, start+count) and count the non-space ones.
  local function add(ranges, toks, start, count)
    if count == 0 then
      return 0
    end
    local s, e = toks[start].s, toks[start + count - 1].e
    local last = ranges[#ranges]
    if last and last[2] == s then
      last[2] = e
    else
      ranges[#ranges + 1] = { s, e }
    end
    local n = 0
    for i = start, start + count - 1 do
      n = n + (toks[i].text:match("^%s") and 0 or 1)
    end
    return n
  end
  for _, h in ipairs(idx) do
    changed_a = changed_a + add(ra, ta, h[1], h[2])
    changed_b = changed_b + add(rb, tb, h[3], h[4])
  end
  -- Lines that share (almost) nothing are better shown as wholly changed.
  local sim_a = words_a > 0 and 1 - changed_a / words_a or 0
  local sim_b = words_b > 0 and 1 - changed_b / words_b or 0
  if (sim_a + sim_b) / 2 < 0.4 then
    return nil
  end
  return ra, rb
end

--- Add DiffText marks for the changed words of paired deleted/added lines.
---@param r DifferRendered
function M.word_marks(r)
  local lnum = 1
  local n = #r.lines
  while lnum <= n do
    local e = r.map[lnum]
    if e.kind == "line" and e.line.type == "del" then
      local dels, adds = {}, {}
      while lnum <= n and r.map[lnum].kind == "line" and r.map[lnum].line.type == "del" do
        dels[#dels + 1] = lnum
        lnum = lnum + 1
      end
      while lnum <= n and r.map[lnum].kind == "line" and r.map[lnum].line.type == "add" do
        adds[#adds + 1] = lnum
        lnum = lnum + 1
      end
      for i = 1, math.min(#dels, #adds) do
        local ra, rb = M.word_ranges(r.map[dels[i]].line.text, r.map[adds[i]].line.text)
        if ra and rb then
          for _, x in ipairs(ra) do
            r.marks[#r.marks + 1] = { dels[i], r.code_col + x[1], r.code_col + x[2], "DiffText", P_WORD }
          end
          for _, x in ipairs(rb) do
            r.marks[#r.marks + 1] = { adds[i], r.code_col + x[1], r.code_col + x[2], "DiffText", P_WORD }
          end
        end
      end
    else
      lnum = lnum + 1
    end
  end
end

-- Syntax highlighting (treesitter) -------------------------------------------

--- Buffer line of a source line in the rendered diff, or nil when that line is not part of the diff.
--- side "old": a removed line with that old number; otherwise an added or context line with that new number.
---@param r DifferRendered
---@param line integer
---@param side string?
---@return integer?
function M.row_for(r, line, side)
  for lnum, e in ipairs(r.lines) do
    local entry = r.map[lnum]
    if entry and entry.kind == "line" then
      local l = entry.line
      if side == "old" then
        if l.type == "del" and l.old == line then
          return lnum
        end
      elseif l.type ~= "del" and l.new == line then
        return lnum
      end
    end
  end
end

--- Add syntax highlight marks for every hunk of the rendered file.
---@param r DifferRendered
---@param path string used to detect the language
function M.syntax_marks(r, path)
  local lang = syntax.lang_for(path)
  if not lang then
    return
  end

  ---@param include fun(t: string): boolean  line types that belong to this side
  ---@param apply fun(t: string): boolean    line types that receive highlights
  local function side(lnums, include, apply)
    local texts, targets = {}, {}
    for _, lnum in ipairs(lnums) do
      local l = r.map[lnum].line
      if include(l.type) then
        texts[#texts + 1] = l.text
        targets[#texts] = apply(l.type) and lnum or false
      end
    end
    if #texts == 0 then
      return
    end
    for _, m in ipairs(syntax.marks(texts, lang)) do
      local lnum = targets[m[1] + 1]
      if lnum then
        r.marks[#r.marks + 1] = { lnum, r.code_col + m[2], r.code_col + m[3], m[4], P_SYNTAX }
      end
    end
  end

  local by_hunk = {}
  for lnum, e in pairs(r.map) do
    if e.kind == "line" then
      by_hunk[e.hunk] = by_hunk[e.hunk] or {}
      table.insert(by_hunk[e.hunk], lnum)
    end
  end
  for _, lnums in pairs(by_hunk) do
    table.sort(lnums)
    -- new side: context + added lines; old side: context + deleted lines (highlight only the deleted ones)
    side(lnums, function(t)
      return t ~= "del"
    end, function()
      return true
    end)
    side(lnums, function(t)
      return t ~= "add"
    end, function(t)
      return t == "del"
    end)
  end
end

--- Write a rendered diff into a buffer (extmarks for highlighting).
---@param buf integer
---@param r DifferRendered
function M.apply(buf, r)
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, r.lines)
  vim.bo[buf].modifiable = false
  vim.api.nvim_buf_clear_namespace(buf, M.ns, 0, -1)
  for _, h in ipairs(r.hl) do
    vim.api.nvim_buf_set_extmark(buf, M.ns, h[1] - 1, 0, { line_hl_group = h[2], priority = P_LINE })
  end
  for lnum, e in pairs(r.map) do
    if e.kind == "line" then
      vim.api.nvim_buf_set_extmark(
        buf,
        M.ns,
        lnum - 1,
        0,
        { end_col = r.gutter_end, hl_group = "LineNr", priority = P_GUTTER }
      )
    end
  end
  local max = #r.lines
  for _, m in ipairs(r.marks) do
    if m[1] <= max and m[3] <= #r.lines[m[1]] then
      vim.api.nvim_buf_set_extmark(buf, M.ns, m[1] - 1, m[2], { end_col = m[3], hl_group = m[4], priority = m[5] })
    end
  end
end

--- Target line of a hunk header, searching from `lnum` in direction `dir`.
---@param hunks integer[]
---@param lnum integer
---@param dir 1|-1
---@return integer?
function M.find_hunk(hunks, lnum, dir)
  if dir == 1 then
    for _, h in ipairs(hunks) do
      if h > lnum then
        return h
      end
    end
  else
    for i = #hunks, 1, -1 do
      if hunks[i] < lnum then
        return hunks[i]
      end
    end
  end
end

--- Source location for a buffer line: { line = n } in the new file, or { deleted = true }.
---@param r DifferRendered
---@param lnum integer
---@return { line: integer?, deleted: boolean? }? deleted lines carry their line number in the old file
function M.source_at(r, lnum)
  local e = r.map[lnum]
  if not e then
    return nil
  end
  if e.kind == "hunk" then
    return { line = math.max(e.hunk_data.new_start, 1) }
  elseif e.kind == "line" then
    if e.line.type == "del" then
      return { deleted = true, line = e.line.old }
    end
    return { line = e.line.new }
  elseif e.kind == "file" then
    return { line = 1 }
  end
end

return M
