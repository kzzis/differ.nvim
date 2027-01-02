local config = require("differ.config")
local references = require("differ.ai.references")
local edits = require("differ.review.edits")
local syntax = require("differ.ui.syntax")

local M = {}

M.ns = vim.api.nvim_create_namespace("differ-chat")

local SPINNER = { "⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏" }

--- Highlight groups (linked to your colorscheme; override them freely).
function M.setup_highlights()
  local links = {
    DifferUserBand = "CursorLine",
    DifferAIBand = "CursorLine",
    DifferUserTitle = "Function",
    DifferAITitle = "DiagnosticOk",
    DifferMeta = "Comment",
    DifferRef = "Underlined",
    DifferKey = "Special",
    DifferError = "DiagnosticError",
    DifferBusy = "DiagnosticWarn",
    DifferCode = "ColorColumn",
    DifferSnippet = "ColorColumn",
    DifferSnippetHit = "DiffChange",
    DifferDir = "Comment",
    DifferToolTitle = "Title",
    DifferToolFile = "String",
    DifferTableHead = "Title",
    DifferComment = "Normal",
    DifferCommentTitle = "DiagnosticWarn",
    DifferCommentLine = "CursorLine",
    DifferExplain = "DiagnosticHint",
    DifferExplainTitle = "DiagnosticInfo",
    DifferTour = "DiagnosticHint",
    DifferTourTitle = "DiagnosticInfo",
    DifferTourLine = "CursorLine",
    DifferEditTitle = "Title",
    DifferEditAdd = "DiffAdd",
    DifferEditDel = "DiffDelete",
    DifferEditApplied = "DiagnosticOk",
    DifferEditPending = "DiagnosticWarn",
  }
  for group, link in pairs(links) do
    vim.api.nvim_set_hl(0, group, { link = link, default = true })
  end
end

local hl_done = false
function M.setup_highlights_once()
  if not hl_done then
    hl_done = true
    M.setup_highlights()
  end
end

---@param s string
local function split(s)
  return vim.split(s, "\n", { plain = true })
end

---@param s string
local function dw(s)
  return vim.fn.strdisplaywidth(s)
end

-- Markdown tables ---------------------------------------------------------------

---@param line string
---@return string[]
local function table_cells(line)
  local t = vim.trim(line):gsub("^|", ""):gsub("|$", "")
  local out = {}
  for cell in (t .. "|"):gmatch("(.-)|") do
    out[#out + 1] = vim.trim(cell):gsub("%*%*", ""):gsub("`", "")
  end
  return out
end

---@param line string
local function is_table_sep(line)
  return line:match("^%s*|") ~= nil and not line:find("[^%s|:%-]") and line:find("%-") ~= nil
end

---@param head string[]
---@param body string[][]
---@param width integer pane width in columns
---@return string[]? lines
---@return { [1]: integer, [2]: integer, [3]: string }[]? marks per line: { s, e, group } flattened with line index in [4]
local function box_table(head, body, width)
  local n = #head
  local w = {}
  for c = 1, n do
    w[c] = dw(head[c])
  end
  for _, row in ipairs(body) do
    for c = 1, n do
      w[c] = math.max(w[c], dw(row[c] or ""))
    end
  end
  local total = 1
  for c = 1, n do
    total = total + w[c] + 3
  end
  if total > width then
    return nil
  end
  local lines, marks = {}, {}
  local function border(l, m, r)
    local parts = {}
    for c = 1, n do
      parts[c] = string.rep("─", w[c] + 2)
    end
    local line = l .. table.concat(parts, m) .. r
    lines[#lines + 1] = line
    marks[#lines] = { { 0, #line, "DifferMeta" } }
  end
  local function row(cells, group)
    local line, ms = "│", { { 0, #"│", "DifferMeta" } }
    for c = 1, n do
      local text = cells[c] or ""
      line = line .. " "
      local s0 = #line
      line = line .. text
      if group and text ~= "" then
        ms[#ms + 1] = { s0, #line, group }
      end
      line = line .. string.rep(" ", w[c] - dw(text)) .. " "
      ms[#ms + 1] = { #line, #line + #"│", "DifferMeta" }
      line = line .. "│"
    end
    lines[#lines + 1] = line
    marks[#lines] = ms
  end
  border("┌", "┬", "┐")
  row(head, "DifferTableHead")
  border("├", "┼", "┤")
  for _, r in ipairs(body) do
    row(r)
  end
  border("└", "┴", "┘")
  return lines, marks
end

---@param path string
---@param root string?
local function relative(path, root)
  if root then
    for _, base in ipairs({ root, vim.uv.fs_realpath(root) }) do
      if base and path:sub(1, #base + 1) == base .. "/" then
        return path:sub(#base + 2)
      end
    end
  end
  return path
end

local TOOL_TITLE = {
  Read = "Read",
  Grep = "Search",
  Glob = "Find",
  Run = "Run",
  git_log = "History",
  git_show = "Commit",
  git_blame = "Blame",
  git_file = "Old version",
}

---@class DifferChatRender
---@field lines string[]
---@field marks { [1]: integer, [2]: integer, [3]: integer, [4]: string }[] 0-based row, start col, end col, group
---@field bands { [1]: integer, [2]: string }[] 0-based row, group for the whole line
---@field refmap table<integer, DifferReference> 1-based line -> reference
---@field bars { [1]: integer, [2]: string }[] 0-based row, group: the coloured bar left of each message
---@field turns integer[] 1-based lines where a turn (question + answer) starts
---@field links DifferChatLink[] clickable code locations
---@field editmap table<integer, { entry: integer, edit: integer }> 1-based line -> proposed edit shown there

---@class DifferChatLink
---@field row integer 0-based line
---@field s integer start byte
---@field e integer end byte (exclusive)
---@field ref { file: string, line: integer, end_line: integer?, side: string? }
---@field sig string? signature of the changes when the answer was written
---@field tour { entry: DifferEntry, step: integer }? a step of a guided tour

--- Pure: conversation -> buffer content.
---@param conv { entries: DifferEntry[], root: string? }
---@param keys table<string, string|false>?
---@param opts { width: integer? }? width: columns available for text (tables that do not fit become lists)
---@return DifferChatRender
function M.render(conv, keys, opts)
  keys = keys or {}
  local icons = config.options.ui.icons
  local width = (opts and opts.width) or 80
  local r = { lines = {}, marks = {}, bands = {}, refmap = {}, bars = {}, turns = {}, links = {}, editmap = {} }
  local function push(text)
    r.lines[#r.lines + 1] = text
    return #r.lines - 1
  end
  local function mark(row, s, e, group)
    r.marks[#r.marks + 1] = { row, s, e, group }
  end

  if #conv.entries == 0 then
    push("")
    local title = conv.beside_code and "Ask about the code" or "Ask about the change"
    mark(push("  " .. title), 2, 2 + #title, "DifferAITitle")
    push("")
    local rows = {
      { keys.ask, "ask about the hunk under the cursor" },
      { keys.ask and ("v " .. keys.ask), "ask about the selected lines" },
      { keys.ask and ("list " .. keys.ask), "ask about a whole file (file list)" },
      { keys.cancel, "cancel a running answer" },
      { keys.next_turn and (keys.next_turn .. " " .. (keys.prev_turn or "")), "jump between turns" },
      { keys.open_ref, "show the code of a reference" },
      { "za", "fold / unfold a turn" },
    }
    if conv.beside_code then
      rows = {
        { keys.input_submit, "send the question" },
        { keys.ask, "ask a follow-up (in this pane)" },
        { keys.cancel, "cancel a running answer" },
        { keys.open_ref, "open the code of a reference" },
        { keys.close, "hide this pane (the chat is kept)" },
        { ":Differ", "review all changes" },
      }
    end
    for _, row in ipairs(rows) do
      if row[1] then
        local key = string.format("  %-9s", row[1])
        if #row[1] > 8 then
          key = "  " .. row[1] .. " "
        end
        local n = push(key .. row[2])
        mark(n, 2, 2 + #row[1], "DifferKey")
        mark(n, #key, #key + #row[2], "DifferMeta")
      end
    end
    return r
  end

  for ei, e in ipairs(conv.entries) do
    if e.role == "user" then
      local head = icons.user
      local row = push(head .. (e.label and ("  " .. e.label) or ""))
      r.turns[#r.turns + 1] = row + 1
      mark(row, 0, #head, "DifferUserTitle")
      if e.label then
        mark(row, #head + 2, #head + 2 + #e.label, "DifferMeta")
      end
      for _, l in ipairs(split(e.text)) do
        push(l)
      end
      for bar = row, #r.lines - 1 do
        r.bars[#r.bars + 1] = { bar, "DifferUserTitle" }
      end
      push("")
    else
      local row = push(icons.ai)
      mark(row, 0, #icons.ai, "DifferAITitle")
      if e.tools and #e.tools > 0 then
        local groups, order = {}, {}
        for _, t in ipairs(e.tools) do
          if not groups[t.name] then
            groups[t.name] = {}
            order[#order + 1] = t.name
          end
          table.insert(groups[t.name], t)
        end
        for _, name in ipairs(order) do
          local list = groups[name]
          local title = TOOL_TITLE[name] or name
          local head = "• " .. title .. " (" .. #list .. ")"
          local hrow = push(head)
          mark(hrow, 0, #"•", "DifferToolTitle")
          mark(hrow, #"• ", #"• " + #title, "DifferToolTitle")
          mark(hrow, #"• " + #title, #head, "DifferMeta")
          for i, t in ipairs(list) do
            local prefix = i == #list and "  └─ " or "  ├─ "
            local path = t.path and relative(t.path, conv.root) or nil
            local body, file_from
            if name == "Read" and path then
              body = path
              file_from = (path:match("^.*/()") or 1) - 1
            elseif t.pattern then
              body = t.pattern .. (path and (" in " .. path) or "")
              file_from = 0
            else
              body = path or name
              file_from = 0
            end
            local text = prefix .. body
            local row2 = push(text)
            mark(row2, 0, #prefix, "DifferMeta")
            if name == "Read" and path then
              mark(row2, #prefix, #prefix + file_from, "DifferMeta")
              mark(row2, #prefix + file_from, #text, "DifferToolFile")
              r.links[#r.links + 1] = { row = row2, s = 0, e = #text, ref = { file = path, line = 1 }, sig = nil }
            elseif t.pattern then
              mark(row2, #prefix, #prefix + #t.pattern, "DifferToolFile")
              mark(row2, #prefix + #t.pattern, #text, "DifferMeta")
            else
              mark(row2, #prefix, #text, "DifferMeta")
            end
          end
        end
        push("")
      end
      if e.text ~= "" then
        local in_code = false
        local src = split((e.text:gsub("\n+$", "")))
        local i = 1
        while i <= #src do
          local l = src[i]
          if l:match("^%s*```") then
            -- fence lines are dimmed; everything between them gets a code background
            local n = push(l)
            in_code = not in_code
            mark(n, 0, #l, "DifferMeta")
            r.bands[#r.bands + 1] = { n, "DifferCode" }
          elseif in_code then
            local n = push(l)
            r.bands[#r.bands + 1] = { n, "DifferCode" }
          elseif l:match("^%s*|") and src[i + 1] and is_table_sep(src[i + 1]) then
            local j = i + 2
            local body = {}
            while src[j] and src[j]:match("^%s*|") do
              body[#body + 1] = table_cells(src[j])
              j = j + 1
            end
            local head = table_cells(l)
            local tl, tm = box_table(head, body, width)
            if tl then
              for k, line in ipairs(tl) do
                local n = push(line)
                for _, m in ipairs(tm[k]) do
                  mark(n, m[1], m[2], m[3])
                end
              end
            else
              -- too wide for the pane: one list item per row
              for _, row in ipairs(body) do
                local first = row[1] or ""
                local rest = {}
                for c = 2, #row do
                  rest[#rest + 1] = row[c]
                end
                local text = "• " .. first .. (#rest > 0 and (" — " .. table.concat(rest, " — ")) or "")
                local n = push(text)
                mark(n, 0, #"•", "DifferMeta")
                mark(n, #"• ", #"• " + #first, "DifferToolTitle")
              end
            end
            i = j - 1
          else
            local n = push(l)
            for _, tok in ipairs(references.extract(l, { bare = true })) do
              mark(n, tok.s, tok.e, "DifferRef")
              r.links[#r.links + 1] = {
                row = n,
                s = tok.s,
                e = tok.e,
                ref = { file = tok.file, line = tok.line or 1, end_line = tok.end_line },
                sig = e.sig,
              }
            end
          end
          i = i + 1
        end
      elseif not e.done then
        mark(push("…"), 0, 3, "DifferMeta")
      end
      if e.tour then
        push("")
        local title = icons.tour .. " Tour"
        local head = title .. (keys.open_ref and ("  " .. keys.open_ref .. " go to the step") or "")
        local hrow = push(head)
        mark(hrow, 0, #title, "DifferToolTitle")
        mark(hrow, #title, #head, "DifferMeta")
        for k, step in ipairs(e.tour) do
          local prefix = (e.tour_at == k and "▶ " or "  ") .. k .. ". "
          local loc = step.file .. ":" .. step.line .. (step.end_line and ("-" .. step.end_line) or "")
          local rows = { prefix .. loc }
          for _, l in ipairs(split(step.text)) do
            rows[#rows + 1] = "     " .. l
          end
          for n, text in ipairs(rows) do
            local row2 = push(text)
            if n == 1 then
              mark(row2, 0, #prefix, e.tour_at == k and "DifferBusy" or "DifferMeta")
              mark(row2, #prefix, #text, "DifferRef")
            end
            r.links[#r.links + 1] = {
              row = row2,
              s = 0,
              e = #text,
              sig = e.sig,
              ref = { file = step.file, line = step.line, end_line = step.end_line },
              tour = { entry = e, step = k },
            }
          end
        end
      end
      if e.edits and #e.edits > 0 then
        push("")
        local title = "Proposed changes"
        local hint = {}
        for _, k in ipairs({
          { keys.open_ref, "show in code" },
          { keys.apply_edit, "apply" },
          { keys.reject_edit, "reject" },
          { keys.apply_all_edits, "apply all" },
          { keys.undo_edit, "undo" },
        }) do
          if k[1] then
            hint[#hint + 1] = k[1] .. " " .. k[2]
          end
        end
        local head = title .. (#hint > 0 and ("  " .. table.concat(hint, " · ")) or "")
        local hrow = push(head)
        mark(hrow, 0, #title, "DifferEditTitle")
        mark(hrow, #title, #head, "DifferMeta")
        for k, ed in ipairs(e.edits) do
          local first = #r.lines + 1
          local loc = ed.file .. (ed.line and (":" .. ed.line) or "")
          if ed.old == "" then
            loc = loc .. " (new file)"
          end
          local prefix = "✎ "
          local state = ed.state == "applied" and "✓ applied"
            or ed.state == "rejected" and "rejected"
            or ed.state == "failed" and "⚠ failed"
            or "pending"
          local text = prefix .. loc .. "  " .. state
          local row2 = push(text)
          mark(row2, 0, #prefix, "DifferEditTitle")
          mark(row2, #prefix, #prefix + #loc, "DifferRef")
          mark(
            row2,
            #prefix + #loc + 2,
            #text,
            ed.state == "applied" and "DifferEditApplied"
              or ed.state == "failed" and "DifferError"
              or ed.state == "pending" and "DifferEditPending"
              or "DifferMeta"
          )
          if ed.old ~= "" or ed.state == "applied" then
            r.links[#r.links + 1] =
              { row = row2, s = 0, e = #text, ref = { file = ed.file, line = ed.line or 1 }, sig = nil }
          end
          if ed.description and ed.description ~= "" then
            local d = "  " .. ed.description:gsub("%s*\n%s*", " ")
            mark(push(d), 0, #d, "DifferMeta")
          end
          if ed.error then
            local msg = "  ⚠ " .. ed.error:gsub("%s*\n%s*", " ")
            mark(push(msg), 0, #msg, "DifferError")
          end
          if ed.state ~= "rejected" then
            for _, pl in ipairs(edits.preview(ed)) do
              local n = push("  " .. pl[1])
              if pl[2] == "more" then
                mark(n, 0, #pl[1] + 2, "DifferMeta")
              else
                r.bands[#r.bands + 1] = { n, pl[2] == "add" and "DifferEditAdd" or "DifferEditDel" }
              end
            end
          end
          for line = first, #r.lines do
            r.editmap[line] = { entry = ei, edit = k }
          end
        end
      end
      if e.references and #e.references > 0 then
        push("")
        mark(push("References"), 0, 10, "DifferMeta")
        for idx, ref in ipairs(e.references) do
          local loc = ref.file .. ":" .. ref.line .. (ref.end_line and ("-" .. ref.end_line) or "")
          local prefix = "  ↪ "
          local text = prefix .. loc
          local n = #r.lines
          if ref.description and ref.description ~= "" then
            text = text .. "  " .. ref.description
          end
          local row2 = push(text)
          mark(row2, #prefix, #prefix + #loc, "DifferRef")
          if #text > #prefix + #loc then
            mark(row2, #prefix + #loc, #text, "DifferMeta")
          end
          r.refmap[n + 1] = ref
          r.links[#r.links + 1] = { row = row2, s = 0, e = #text, ref = ref, sig = e.sig }
          local sn = e.snips and e.snips[idx]
          if sn then
            local width = #tostring(sn.first + #sn.text - 1)
            local fmt = "    %" .. width .. "d │ "
            local rows = {}
            local gutter
            for k, code in ipairs(sn.text) do
              local num = sn.first + k - 1
              gutter = string.format(fmt, num)
              local srow = push(gutter .. code)
              rows[k] = srow
              local hit = num >= sn.hit_from and num <= sn.hit_to
              r.bands[#r.bands + 1] = { srow, hit and "DifferSnippetHit" or "DifferSnippet" }
              mark(srow, 0, #gutter, "LineNr")
              r.links[#r.links + 1] = { row = srow, s = 0, e = #gutter + #code, ref = ref, sig = e.sig }
              r.refmap[srow + 1] = ref
            end
            if sn.lang and gutter then
              for _, m in ipairs(syntax.marks(sn.text, sn.lang)) do
                if rows[m[1] + 1] then
                  mark(rows[m[1] + 1], #gutter + m[2], #gutter + m[3], m[4])
                end
              end
            end
          end
        end
      end
      if e.error then
        push("")
        local msg = "⚠ " .. e.error:gsub("%s*\n%s*", " ")
        mark(push(msg), 0, #msg, "DifferError")
      elseif e.cancelled then
        push("")
        mark(push("(cancelled)"), 0, 11, "DifferMeta")
      end
      for bar = row, #r.lines - 1 do
        r.bars[#r.bars + 1] = { bar, "DifferAITitle" }
      end
      push("")
    end
  end
  return r
end

--- Text for the chat window's winbar (statusline syntax).
---@param conv { entries: DifferEntry[], busy: boolean, status: string? }
---@param keys table<string, string|false>?
---@param frame integer? spinner frame
function M.winbar(conv, keys, frame)
  keys = keys or {}
  local function esc(s)
    return (s:gsub("%%", "%%%%"))
  end
  local left = ""
  local right = ""
  local last = conv.entries[#conv.entries]
  if conv.busy then
    left = " %#DifferBusy#" .. SPINNER[((frame or 0) % #SPINNER) + 1] .. " " .. esc(conv.status or "Working") .. "%*"
    right = keys.cancel and (esc(keys.cancel) .. " cancel") or ""
  else
    if last and last.error then
      left = " %#DifferError#⚠ failed%*"
    elseif last and last.cancelled then
      left = " %#DifferMeta#cancelled%*"
    end
    right = keys.ask and (esc(keys.ask) .. " ask") or ""
  end
  return left .. "%=%#DifferMeta#" .. right .. " %*"
end

-- Folding: every turn (question + answer) is one fold --------------------------

---@type table<integer, table<integer, boolean>> buffer -> set of turn start lines
M._turns = {}

---@type table<integer, DifferChatLink[]> buffer -> clickable code locations
M._links = {}

---@type table<integer, table<integer, { entry: integer, edit: integer }>> buffer -> proposed edit per line
M._edits = {}

--- The proposed edit shown at a line of the chat buffer.
---@param buf integer
---@param lnum integer 1-based
---@return { entry: integer, edit: integer }?
function M.edit_at(buf, lnum)
  return (M._edits[buf] or {})[lnum]
end

--- The code location at a position of the chat buffer: the token under the cursor, or the only
--- location on that line.
---@param buf integer
---@param lnum integer 1-based
---@param col integer 0-based byte column
---@return DifferChatLink?
function M.link_at(buf, lnum, col)
  local on_row = {}
  for _, l in ipairs(M._links[buf] or {}) do
    if l.row == lnum - 1 then
      if col >= l.s and col < l.e then
        return l
      end
      on_row[#on_row + 1] = l
    end
  end
  return #on_row == 1 and on_row[1] or nil
end

--- Fold level of a line: a turn start opens a level-1 fold that lasts until the next turn.
---@param buf integer
---@param lnum integer
---@return string
function M.fold_level(buf, lnum)
  local set = M._turns[buf]
  if not set then
    return "0"
  end
  return set[lnum] and ">1" or "="
end

function M.foldexpr()
  return M.fold_level(vim.api.nvim_get_current_buf(), vim.v.lnum)
end

--- Closed-fold line: header, first line of the question and the size of the turn.
---@param start integer
---@param stop integer
---@param get fun(lnum: integer): string
function M.fold_text(start, stop, get)
  local head = get(start)
  local question = vim.trim(get(start + 1) or "")
  if #question > 60 then
    question = vim.fn.strcharpart(question, 0, 60) .. "…"
  end
  return string.format("▸ %s  %s  (%d lines)", head, question, stop - start + 1)
end

function M.foldtext()
  return M.fold_text(vim.v.foldstart, vim.v.foldend, function(l)
    return vim.fn.getline(l)
  end)
end

--- Line of the next/previous turn start relative to `lnum`.
---@param turns integer[]
---@param lnum integer
---@param dir 1|-1
---@return integer?
function M.find_turn(turns, lnum, dir)
  if dir == 1 then
    for _, t in ipairs(turns) do
      if t > lnum then
        return t
      end
    end
  else
    for i = #turns, 1, -1 do
      if turns[i] < lnum then
        return turns[i]
      end
    end
  end
end

--- Whether any line holds CJK text (U+3000-U+9FFF: punctuation, kana, ideographs), which has no
--- spaces between words.
---@param lines string[]
---@return boolean
function M.has_cjk(lines)
  for _, l in ipairs(lines) do
    if l:find("[\227-\233][\128-\191][\128-\191]") then
      return true
    end
  end
  return false
end

--- Groups of the bands that hold code exactly as it is in a file (proposed changes, snippets): the
--- Markdown highlighting must not touch them, or it would hide the backticks and asterisks of the code.
M.VERBATIM = { DifferEditAdd = true, DifferEditDel = true, DifferSnippet = true, DifferSnippetHit = true }

--- Keep the verbatim rows out of the Markdown parse: the parser reads only the other rows.
---@param buf integer
---@param bands { [1]: integer, [2]: string }[]
---@param count integer number of lines in the buffer
function M.exclude_verbatim(buf, bands, count)
  local ok, parser = pcall(vim.treesitter.get_parser, buf, "markdown", { error = false })
  if not ok or not parser then
    return
  end
  local skip = {}
  for _, b in ipairs(bands) do
    if M.VERBATIM[b[2]] then
      skip[b[1]] = true
    end
  end
  local ranges, start = {}, nil
  for row = 0, count - 1 do
    if skip[row] then
      if start then
        ranges[#ranges + 1] = { start, 0, row, 0 }
        start = nil
      end
    elseif not start then
      start = row
    end
  end
  if start then
    ranges[#ranges + 1] = { start, 0, count, 0 }
  end
  if #ranges == 0 then
    ranges[1] = { 0, 0, 0, 0 }
  end
  -- set_included_regions is how Neovim's own injections limit a parser to parts of a buffer; it is marked
  -- private in the annotations, but it is the way to keep rows out of the parse
  ---@diagnostic disable-next-line: invisible
  pcall(parser.set_included_regions, parser, { ranges })
end

--- Write the conversation into the chat buffer. Follows the end of the text when the cursor
--- is already there or a new message was added; otherwise leaves the view alone.
---@param buf integer
---@param win integer?
---@param conv DifferConversation
---@param keys table<string, string|false>?
---@return table<integer, DifferReference> refmap
function M.apply(buf, win, conv, keys)
  M.setup_highlights_once()
  local valid = win and vim.api.nvim_win_is_valid(win)
  -- text width: window width minus the sign column (the coloured bar)
  local width = valid and (vim.api.nvim_win_get_width(win) - 3) or nil
  local r = M.render(conv, keys, { width = width })
  local follow = false
  if valid then
    local prev = vim.b[buf].differ_entries or 0
    follow = #conv.entries ~= prev or vim.api.nvim_win_get_cursor(win)[1] >= vim.api.nvim_buf_line_count(buf)
  end
  vim.b[buf].differ_entries = #conv.entries

  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, r.lines)
  vim.bo[buf].modifiable = false
  vim.api.nvim_buf_clear_namespace(buf, M.ns, 0, -1)
  for _, b in ipairs(r.bands) do
    vim.api.nvim_buf_set_extmark(buf, M.ns, b[1], 0, { line_hl_group = b[2], priority = 10 })
  end
  M.exclude_verbatim(buf, r.bands, #r.lines)
  for _, b in ipairs(r.bars) do
    vim.api.nvim_buf_set_extmark(buf, M.ns, b[1], 0, { sign_text = "▎", sign_hl_group = b[2], priority = 10 })
  end
  local set = {}
  for _, t in ipairs(r.turns) do
    set[t] = true
  end
  M._turns[buf] = set
  M._links[buf] = r.links
  M._edits[buf] = r.editmap
  vim.b[buf].differ_turns = r.turns
  for _, m in ipairs(r.marks) do
    vim.api.nvim_buf_set_extmark(buf, M.ns, m[1], m[2], { end_col = m[3], hl_group = m[4], priority = 200 })
  end
  if valid then
    vim.wo[win].winbar = M.winbar(conv, keys)
    -- 'linebreak' only breaks at ASCII characters: Japanese or Chinese text would be cut at the few
    -- spaces and dots it contains, so wrap such a conversation at the window edge instead
    vim.wo[win].linebreak = not M.has_cjk(r.lines)
    if follow and #conv.entries > 0 then
      pcall(vim.api.nvim_win_set_cursor, win, { #r.lines, 0 })
    end
  end
  return r.refmap
end

return M
