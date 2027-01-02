local compat = require("differ.compat")
local config = require("differ.config")
local git = require("differ.git")
local layout = require("differ.ui.layout")
local files_ui = require("differ.ui.files")
local diff_ui = require("differ.ui.diff")
local chat_ui = require("differ.ui.chat")
local conversation = require("differ.review.conversation")
local context = require("differ.review.context")
local prompt = require("differ.ai.prompt")
local nav = require("differ.navigation")
local explain = require("differ.review.explain")
local tour = require("differ.review.tour")
local preview = require("differ.review.preview")
local comments = require("differ.review.comments")
local edits = require("differ.review.edits")
local syntax = require("differ.ui.syntax")

local M = {}

---@class DifferSession
---@field layout DifferLayout
---@field root string
---@field base string
---@field files DifferChange[]
---@field selected integer
---@field rendered DifferRendered
---@field refreshing boolean
---@field dirty boolean a refresh was requested while one was running
---@field sig string signature of the displayed changes
---@field watch { stop: fun() }?
---@field conv DifferConversation
---@field refmap table<integer, DifferReference> chat line -> reference
---@field term_log integer? buffer with the output of the last Claude Code view
---@field log_view { prev_width: integer, buf: integer }? set while the chat pane shows that output
---@field comments DifferComment[] review comments, in the order they were written
---@field comment_seq integer
---@field explain { notes: table<string, DifferNote>, visible: boolean, handles: table<string, DifferHandle>, adapter: DifferAdapter? }
---@field skip_release boolean? the next button release ends a double click
---@field chat_width integer? width the chat was rendered for
---@field files_width integer? width the file list was rendered for
---@field files_view "list"|"tree" layout of the file list
---@field zoom table<string, boolean>? panes shown before zooming in (set while one pane is shown full screen)
---@field side { win: integer? }? the chat is shown beside the code (or hidden there), not in the review tab; win: the code window
---@field tour { entry: DifferEntry, step: integer, buf: integer?, saved: table[]? }? the guided tour being shown
---@field diff_cursor integer[]? cursor of the diff pane when it was last hidden
---@field files_map DifferFilesMap? where each file is shown in the file list
---@field collapsed table<string, boolean> tree view: closed directories (shared with `closed_dirs[root]`)
---@field spinner uv.uv_timer_t?
---@field pending DifferContext? what the next question is about (set by `a`)
---@field view { wo: table, map_buf: integer?, map_lhs: string[]? }? set while the centre pane shows a source instead of the diff
---@field term { job: integer, buf: integer }? the real Claude Code UI, shown in the chat window

---@type DifferSession?
local S
local opening = false
local augroup = vim.api.nvim_create_augroup("differ", { clear = true })
-- the file list view chosen with `t`, kept for the next :Differ while Neovim runs
---@type "list"|"tree"?
local last_files_view
-- closed directories of the tree view per repository root, kept the same way
---@type table<string, table<string, boolean>>
local closed_dirs = {}

local follow_link -- defined with the references below
local reveal_pane -- defined with the pane layout below

--- Name of the AI tool's own UI, for messages ("Claude Code", "Codex").
local function product()
  local a = S and S.conv and S.conv.adapter
  return (a and a.name) or "Claude Code"
end

local function notify(msg, level)
  vim.notify("[differ] " .. msg, level or vim.log.levels.INFO)
end

---@return DifferSession?
function M.get()
  if S and S.layout.tab and not vim.api.nvim_tabpage_is_valid(S.layout.tab) then
    if S.side then -- the review tab was closed, the chat beside the code goes on
      M.back()
      S.layout.tab, S.layout.wins.files, S.layout.wins.diff, S.zoom = nil, nil, nil, nil
    else
      S = nil
    end
  end
  return S
end

local function win_ok(w)
  return w and vim.api.nvim_win_is_valid(w)
end

local function set_lines(buf, lines)
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
end

local function render_files()
  local win = S.layout.wins.files
  local width = win_ok(win) and vim.api.nvim_win_get_width(win) or config.options.ui.files_width
  S.files_width = width
  local lines, marks, virts, map =
    files_ui.render(S.files, { width = width, view = S.files_view, collapsed = S.collapsed })
  S.files_map = map
  files_ui.apply(S.layout.bufs.files, lines, marks, virts)
end

--- Open the closed directories that hide a file (tree view). Returns true when one was opened.
---@param idx integer
local function reveal(idx)
  local f = S.files[idx]
  if not (f and S.files_map and S.files_map.hidden and S.files_map.hidden[idx]) then
    return false
  end
  for path in pairs(S.collapsed) do
    if vim.startswith(f.path, path .. "/") then
      S.collapsed[path] = nil
    end
  end
  render_files()
  return true
end

--- Buffer line of a file in the file list (1 when it is not shown).
---@param idx integer
local function file_line(idx)
  return files_ui.line_of(S.files_map, idx) or 1
end

--- File shown on a line of the file list, or nil (title, directory).
---@param lnum integer
local function file_at(lnum)
  return files_ui.index_at(S.files_map, lnum)
end

local function render_diff()
  local file = S.files[S.selected]
  local r = diff_ui.render(file)
  local ui = config.options.ui
  if file then
    if ui.word_diff then
      pcall(diff_ui.word_marks, r)
    end
    if ui.syntax then
      pcall(diff_ui.syntax_marks, r, file.path)
    end
  end
  S.rendered = r
  diff_ui.apply(S.layout.bufs.diff, r)
  M.draw_notes()
end

local function stop_spinner(sess)
  if sess.spinner then
    sess.spinner:stop()
    sess.spinner:close()
    sess.spinner = nil
  end
end

local function render_chat()
  if not S then
    return
  end
  local sess = S
  local keys = config.options.keys
  sess.conv.beside_code = sess.side ~= nil
  sess.refmap = chat_ui.apply(sess.layout.bufs.chat, sess.layout.wins.chat, sess.conv, keys)
  -- animate the spinner in the winbar while the AI works
  if sess.conv.busy and not sess.spinner then
    local frame = 0
    sess.spinner = vim.uv.new_timer()
    sess.spinner:start(
      100,
      100,
      vim.schedule_wrap(function()
        frame = frame + 1
        local w = sess.layout.wins.chat
        if S == sess and win_ok(w) then
          vim.wo[w].winbar = chat_ui.winbar(sess.conv, keys, frame)
        end
      end)
    )
  elseif not sess.conv.busy then
    stop_spinner(sess)
  end
end

--- Cheap content signature, used to skip redraws when nothing changed.
---@param files DifferChange[]
local function signature(files)
  local parts = {}
  for _, f in ipairs(files) do
    parts[#parts + 1] = table.concat(
      { f.path, f.old_path or "", f.status, f.added, f.deleted, tostring(f.binary), tostring(f.staged) },
      "\1"
    )
    for _, h in ipairs(f.hunks) do
      parts[#parts + 1] = h.old_start .. "," .. h.new_start
      for _, l in ipairs(h.lines) do
        parts[#parts + 1] = l.type .. l.text
      end
    end
  end
  return vim.fn.sha256(table.concat(parts, "\n"))
end

--- Select a file by index and show its diff.
---@param idx integer
function M.select(idx)
  if not S or #S.files == 0 then
    return
  end
  M.back()
  S.selected = math.max(1, math.min(idx, #S.files))
  reveal(S.selected) -- e.g. a reference to a file inside a closed directory
  render_diff()
  if win_ok(S.layout.wins.files) then
    vim.api.nvim_win_set_cursor(S.layout.wins.files, { file_line(S.selected), 0 })
  end
  if win_ok(S.layout.wins.diff) then
    vim.api.nvim_win_set_cursor(S.layout.wins.diff, { 1, 0 })
  end
end

--- Move `dir` files forward or back, in the order the file list shows them.
--- Files inside closed directories are skipped.
---@param dir integer
function M.step_file(dir)
  if not S or #S.files == 0 then
    return
  end
  local order = S.files_map and S.files_map.order
  if not order then
    return M.select(S.selected + dir)
  end
  if #order == 0 then
    return
  end
  for pos, idx in ipairs(order) do
    if idx == S.selected then
      return M.select(order[math.max(1, math.min(pos + dir, #order))])
    end
  end
  -- the selected file is hidden in a closed directory: count from that directory's row
  local line = file_line(S.selected)
  local first
  if dir > 0 then
    for pos, idx in ipairs(order) do
      if file_line(idx) > line then
        first = pos
        break
      end
    end
    if first then
      M.select(order[math.min(first + dir - 1, #order)])
    end
  else
    for pos = #order, 1, -1 do
      if file_line(order[pos]) < line then
        first = pos
        break
      end
    end
    if first then
      M.select(order[math.max(first + dir + 1, 1)])
    end
  end
end

--- Open or close a directory of the tree view.
--- `target`: a directory path; nil uses the row under the cursor in the file list (a file row:
--- its directory, which is then closed).
---@param target string?
---@param open boolean? true opens, false closes, nil switches
function M.toggle_dir(target, open)
  if not S or not S.files_map then
    return
  end
  if S.files_view ~= "tree" then
    return notify(
      "Directories can be opened and closed in the tree view ("
        .. (config.options.keys.files_view or ":Differ files tree")
        .. ")"
    )
  end
  local win = S.layout.wins.files
  if not target then
    local lnum = win_ok(win) and vim.api.nvim_win_get_cursor(win)[1] or 0
    target = files_ui.dir_at(S.files_map, lnum)
    if not target then
      local idx = file_at(lnum)
      target = idx and S.files_map.parent[idx]
      if not target then
        return
      end
      open = false -- on a file: close the directory it is in
    end
  end
  if open == nil then
    open = S.collapsed[target] == true
  end
  S.collapsed[target] = (not open) or nil
  render_files()
  if win_ok(win) then
    local line = S.files_map.dir_lines[target]
    pcall(vim.api.nvim_win_set_cursor, win, { line or file_line(S.selected), 0 })
  end
end

--- Close every directory of the tree view (`open = false`, like zM), or open them all (`open = true`, like zR).
---@param open boolean
function M.toggle_all_dirs(open)
  if not S or not S.files_map then
    return
  end
  if S.files_view ~= "tree" then
    return notify(
      "Directories can be opened and closed in the tree view ("
        .. (config.options.keys.files_view or ":Differ files tree")
        .. ")"
    )
  end
  for k in pairs(S.collapsed) do
    S.collapsed[k] = nil
  end
  if not open then
    -- nested ones too, so that opening a directory shows its subdirectories closed (as zM does with folds)
    for _, path in ipairs(S.files_map.all_dirs) do
      S.collapsed[path] = true
    end
  end
  render_files()
  local win = S.layout.wins.files
  if win_ok(win) then
    pcall(vim.api.nvim_win_set_cursor, win, { file_line(S.selected), 0 })
  end
end

--- Switch the file list between the list and the tree view.
---@param view "list"|"tree"|nil nil toggles
function M.files_view(view)
  if not S then
    return
  end
  if view ~= nil and view ~= "list" and view ~= "tree" then
    return notify("Unknown view: " .. tostring(view) .. ' (use "list" or "tree")', vim.log.levels.WARN)
  end
  S.files_view = view or (S.files_view == "tree" and "list" or "tree")
  last_files_view = S.files_view
  render_files()
  if win_ok(S.layout.wins.files) and S.selected and #S.files > 0 then
    pcall(vim.api.nvim_win_set_cursor, S.layout.wins.files, { file_line(S.selected), 0 })
  end
end

---@param dir 1|-1
---@param count integer? like Vim's ]c, `3]c` moves three hunks
function M.step_hunk(dir, count)
  if not S then
    return
  end
  reveal_pane("diff")
  M.back()
  local win = S.layout.wins.diff
  local cur = vim.api.nvim_win_get_cursor(win)[1]
  local target
  for _ = 1, math.max(count or 1, 1) do
    local nxt = diff_ui.find_hunk(S.rendered.hunks, target or cur, dir)
    if not nxt then
      break
    end
    target = nxt
  end
  if not target then
    return notify(dir == 1 and "No next hunk" or "No previous hunk")
  end
  vim.api.nvim_set_current_win(win)
  vim.api.nvim_win_set_cursor(win, { target, 0 })
end

--- Open the source file for the diff line under the cursor, in a new tab page.
function M.open_source()
  if not S then
    return
  end
  local file = S.files[S.selected]
  local lnum = vim.api.nvim_win_get_cursor(S.layout.wins.diff)[1]
  local src = diff_ui.source_at(S.rendered, lnum)
  if not file or not src then
    return
  end
  if src.deleted then
    return M.show_old(file.old_path or file.path, src.line, nil)
  end
  if file.status == "D" then
    return notify("File was deleted", vim.log.levels.WARN)
  end
  vim.cmd.tabedit(vim.fn.fnameescape(S.root .. "/" .. file.path))
  local last = vim.api.nvim_buf_line_count(0)
  pcall(vim.api.nvim_win_set_cursor, 0, { math.max(1, math.min(src.line or 1, last)), 0 })
  vim.cmd("normal! zz")
end

local function on_files_open()
  local lnum = vim.api.nvim_win_get_cursor(0)[1]
  local dir = files_ui.dir_at(S.files_map, lnum)
  if dir then
    return M.toggle_dir(dir)
  end
  local idx = file_at(lnum)
  if idx then
    M.select(idx)
    reveal_pane("diff", true)
  end
end

---@param v table s.view
local function clear_view_maps(v)
  if v.map_buf and vim.api.nvim_buf_is_valid(v.map_buf) then
    for _, m in ipairs(v.map_lhs or {}) do
      pcall(vim.keymap.del, m[1], m[2], { buffer = v.map_buf })
    end
  end
  v.map_buf, v.map_lhs = nil, nil
end

--- Window options of the centre pane while it shows a source instead of the diff.
local function source_view_wo(win)
  local wo = vim.wo[win]
  wo.number, wo.signcolumn, wo.cursorlineopt, wo.wrap = true, "auto", "both", false
end

--- Show the running AI tool's own UI again in a chat pane that was just opened.
---@param s DifferSession
local function show_term(s)
  local buf, win = s.term and s.term.buf, s.layout.wins.chat
  if buf and vim.api.nvim_buf_is_valid(buf) and win_ok(win) then
    layout.close_input(s.layout)
    vim.api.nvim_win_set_buf(win, buf)
    vim.wo[win].winbar = ""
  end
end

--- Show the chat at the right edge of the current tab page, beside the code. The code windows stay
--- as they are; a review tab, if there is one, stays open without its chat.
local function dock_chat()
  local s = S
  if not s then
    return
  end
  local L, cur = s.layout, vim.api.nvim_get_current_win()
  if
    s.side
    and win_ok(L.wins.chat)
    and vim.api.nvim_win_get_tabpage(L.wins.chat) == vim.api.nvim_get_current_tabpage()
  then
    if not layout.pane_of(L, cur) then
      s.side.win = cur
    end
    return
  end
  M.terminal_log_close()
  layout.close_chat(L)
  s.zoom = nil
  s.side = { win = cur }
  layout.open_chat(L, config.options)
  show_term(s)
  render_chat()
  M.update_input_bar()
  M.update_bar()
end

--- Hide the chat shown beside the code. The conversation stays: asking again shows it.
local function hide_side()
  local s = S
  if not (s and s.side) then
    return
  end
  M.terminal_log_close()
  layout.close_chat(s.layout)
  if win_ok(s.side.win) and vim.api.nvim_win_get_tabpage(s.side.win) == vim.api.nvim_get_current_tabpage() then
    vim.api.nvim_set_current_win(s.side.win)
  end
end

--- From the chat beside the code to the review tab, opening it if there is none yet.
---@param s DifferSession
local function leave_side(s)
  M.terminal_log_close()
  layout.close_chat(s.layout)
  s.side = nil
  if s.layout.tab then
    return vim.api.nvim_set_current_tabpage(s.layout.tab)
  end
  layout.open_tab(s.layout, config.options)
  show_term(s)
  render_files()
  if s.selected and #s.files > 0 then
    pcall(vim.api.nvim_win_set_cursor, s.layout.wins.files, { file_line(s.selected), 0 })
  end
  M.draw_notes()
  render_chat()
  M.update_input_bar()
end

--- Show exactly these panes. What a closed pane showed comes back when it is shown again: the
--- diff (or the source shown in its place) at the same line, the chat, the file list.
---@param want table<string, boolean>
---@param focus ("files"|"diff"|"chat")? pane to put the cursor in
local function set_panes(want, focus)
  local s = S
  if not (s and next(want)) then
    return
  end
  if s.side then
    leave_side(s)
  end
  local L = s.layout
  local cur = vim.api.nvim_get_current_win()
  local cur_pane = layout.pane_of(L, cur)
  if not want.diff and win_ok(L.wins.diff) then
    local c = vim.api.nvim_win_get_cursor(L.wins.diff)
    if s.view then
      s.view.cursor = c
    else
      s.diff_cursor = c
    end
  end
  if not want.chat then
    M.terminal_log_close()
  end
  local opened = layout.apply(L, config.options, want)
  if opened.diff then
    local win = L.wins.diff
    if s.view and s.view.buf and vim.api.nvim_buf_is_valid(s.view.buf) then
      vim.api.nvim_win_set_buf(win, s.view.buf)
      source_view_wo(win)
      pcall(vim.api.nvim_win_set_cursor, win, s.view.cursor or { 1, 0 })
    else
      if s.view then
        clear_view_maps(s.view)
        s.view = nil
      end
      pcall(vim.api.nvim_win_set_cursor, win, s.diff_cursor or { 1, 0 })
    end
  end
  if opened.files then
    render_files()
    if S.selected and #S.files > 0 then
      pcall(vim.api.nvim_win_set_cursor, L.wins.files, { file_line(S.selected), 0 })
    end
  end
  if opened.chat then
    show_term(s)
    render_chat()
    M.update_input_bar()
  end
  M.update_bar()
  local target = focus and L.wins[focus]
  if not target and cur_pane and not win_ok(cur) then
    -- the window the cursor was in is gone: go to the pane that took its place
    target = L.wins.diff or L.wins.chat or L.wins.files
  end
  if win_ok(target) then
    vim.api.nvim_set_current_win(target)
  end
end
M._set_panes = set_panes

--- Bring a pane on screen. While zoomed, it takes the place of the pane shown full screen;
--- otherwise it is added to the panes on screen.
---@param name "files"|"diff"|"chat"
---@param focus boolean? also put the cursor there
function reveal_pane(name, focus)
  if not S then
    return
  end
  if S.side and vim.api.nvim_get_current_tabpage() ~= S.layout.tab then
    if name == "chat" then
      dock_chat()
      if focus then
        vim.api.nvim_set_current_win(S.layout.wins.chat)
      end
      return
    end
    local want = layout.visible(S.layout)
    want[name], want.chat = true, true
    return set_panes(want, focus and name or nil)
  end
  if layout.shown(S.layout, name) then
    if focus then
      vim.api.nvim_set_current_win(S.layout.wins[name])
    end
    return
  end
  local want
  if S.zoom then
    want = { [name] = true }
  else
    want = layout.visible(S.layout)
    want[name] = true
  end
  set_panes(want, focus and name or nil)
end

--- In the review tab: bring the chat back from beside the code.
local function reveal_chat_here()
  local want = layout.visible(S.layout)
  want.chat = true
  set_panes(want)
end

--- The pane the cursor is in (the question box counts as the chat; anything else: the diff).
local function current_pane()
  return (S and layout.pane_of(S.layout, vim.api.nvim_get_current_win())) or "diff"
end

--- Show only the pane the cursor is in, full screen; again: back to the panes shown before.
--- While zoomed, moving to another pane (next_pane / prev_pane, or anything that needs one, such as
--- asking a question or opening a reference) shows that pane full screen instead.
function M.zoom()
  if not S then
    return
  end
  local pane = current_pane()
  if S.zoom then
    local prev = S.zoom
    S.zoom = nil
    prev[pane] = true -- the pane you are in stays
    return set_panes(prev, pane)
  end
  local vis = layout.visible(S.layout)
  if vim.tbl_count(vis) == 1 then
    return set_panes({ files = true, diff = true, chat = true }, pane)
  end
  S.zoom = vis
  set_panes({ [pane] = true }, pane)
end

--- Show the given panes (names: files, diff, chat; empty: all three) and leave zoom.
---@param names string[]?
function M.panes(names)
  if not S then
    return
  end
  local want = {}
  for _, n in ipairs(names or {}) do
    if not vim.tbl_contains(layout.PANES, n) then
      return notify("Unknown pane: " .. n .. " (files, diff, chat)", vim.log.levels.WARN)
    end
    want[n] = true
  end
  if not next(want) then
    want = { files = true, diff = true, chat = true }
  end
  S.zoom = nil
  local pane = current_pane()
  set_panes(want, want[pane] and pane or nil)
end

--- Move the cursor to the next / previous pane on screen. While zoomed, show the next / previous
--- pane full screen instead.
---@param dir integer? 1 (default) or -1
function M.next_pane(dir)
  if not S then
    return
  end
  dir = dir or 1
  if S.zoom then
    local i = 1
    for k, name in ipairs(layout.PANES) do
      if name == current_pane() then
        i = k
      end
    end
    local name = layout.PANES[(i - 1 + dir) % #layout.PANES + 1]
    return set_panes({ [name] = true }, name)
  end
  local order = {}
  local here = vim.api.nvim_get_current_tabpage()
  local wins = S.layout.wins
  for _, w in ipairs({
    S.side and S.side.win or -1,
    wins.files or -1,
    wins.diff or -1,
    wins.chat or -1,
    wins.input or -1,
  }) do
    if win_ok(w) and vim.api.nvim_win_get_tabpage(w) == here then
      order[#order + 1] = w
    end
  end
  if #order == 0 then
    return
  end
  local cur = vim.api.nvim_get_current_win()
  for i, w in ipairs(order) do
    if w == cur then
      return vim.api.nvim_set_current_win(order[(i - 1 + dir) % #order + 1])
    end
  end
  vim.api.nvim_set_current_win(order[1])
end

--- Show or hide a pane (the last pane on screen stays). Leaves zoom.
---@param name "files"|"diff"|"chat"
local function toggle_pane(name)
  if not S then
    return
  end
  local want = layout.visible(S.layout)
  want[name] = not want[name] or nil
  if not next(want) then
    return notify("At least one pane stays on screen", vim.log.levels.WARN)
  end
  S.zoom = nil
  set_panes(want, want[name] and name or nil)
end

function M.toggle_chat()
  if S and S.side then
    local here = vim.api.nvim_get_current_tabpage()
    local chat = S.layout.wins.chat
    if here == S.layout.tab then
      return reveal_chat_here()
    elseif win_ok(chat) and vim.api.nvim_win_get_tabpage(chat) == here then
      return hide_side()
    end
    return dock_chat()
  end
  toggle_pane("chat")
end

function M.toggle_files()
  toggle_pane("files")
end

function M.toggle_diff()
  toggle_pane("diff")
end

-- The centre pane's top bar: what it shows on the left, clickable pane toggles on the right.
function M.update_bar()
  if not S or not win_ok(S.layout.wins.diff) then
    return
  end
  local function toggle(shown, label, fn)
    return "%@v:lua." .. fn .. "@%#" .. (shown and "DifferKey" or "DifferMeta") .. "#" .. label .. "%*%T"
  end
  local files = toggle(win_ok(S.layout.wins.files), " ◧ Files ", "differ_click_files")
  local chat = toggle(win_ok(S.layout.wins.chat), " Chat ◨ ", "differ_click_chat")
  local zoom = toggle(S.zoom ~= nil, S.zoom and " ⛶ Zoomed " or " ⛶ ", "differ_click_zoom")
  vim.wo[S.layout.wins.diff].winbar = (S.view and S.view.bar_left or "") .. "%=" .. files .. chat .. zoom
end

-- Statusline click handlers must be global functions.
_G.differ_click_files = function()
  vim.schedule(M.toggle_files)
end
_G.differ_click_chat = function()
  vim.schedule(M.toggle_chat)
end
_G.differ_click_zoom = function()
  vim.schedule(function()
    if S and win_ok(S.layout.wins.diff) then
      vim.api.nvim_set_current_win(S.layout.wins.diff)
      M.zoom()
    end
  end)
end

--- Position of the last mouse click as { win, line, col }, or nil.
---@return { win: integer, line: integer, col: integer }?
local function mouse()
  local m = vim.fn.getmousepos()
  if not m or m.winid == 0 or m.line == 0 then
    return nil
  end
  return { win = m.winid, line = m.line, col = math.max(m.column - 1, 0) }
end

--- Click in the file list: select that file (a double click also moves into the diff).
--- A click on a directory row of the tree view opens or closes it.
---@param double boolean?
function M.click_files(double)
  local m = S and mouse()
  if not (m and m.win == S.layout.wins.files) then
    return
  end
  if not double and S.skip_release then
    S.skip_release = nil -- the release that ends a double click
    return
  end
  S.skip_release = double or nil
  vim.api.nvim_set_current_win(m.win)
  local dir = files_ui.dir_at(S.files_map, m.line)
  if dir then
    -- the first click of a double click already switched it: the second one does nothing
    if not double then
      M.toggle_dir(dir)
    end
    return
  end
  local idx = file_at(m.line)
  if not idx then
    return
  end
  vim.api.nvim_win_set_cursor(m.win, { m.line, 0 })
  M.select(idx)
  if double and win_ok(S.layout.wins.diff) then
    vim.api.nvim_set_current_win(S.layout.wins.diff)
  end
end

--- Click in the chat: a code location opens in the centre pane; anywhere else works as usual.
function M.click_chat()
  local m = S and mouse()
  -- ending a drag selection is not a click
  if not (m and m.win == S.layout.wins.chat) or vim.fn.mode():match("^[vV\22]") then
    return
  end
  local link = chat_ui.link_at(S.layout.bufs.chat, m.line, m.col)
  if not link then
    return
  end
  vim.api.nvim_set_current_win(m.win)
  pcall(vim.api.nvim_win_set_cursor, m.win, { m.line, m.col })
  follow_link(link)
end

local function setup_keymaps()
  local keys = config.options.keys
  local function map(buf, name, fn, desc)
    local lhs = keys[name]
    if lhs then
      vim.keymap.set("n", lhs, fn, { buffer = buf, nowait = true, silent = true, desc = "differ: " .. desc })
    end
  end
  local panes = { S.layout.bufs.files, S.layout.bufs.diff, S.layout.bufs.chat }
  for _, buf in ipairs(panes) do
    map(buf, "close", function()
      if S and S.side and buf == S.layout.bufs.chat then
        return hide_side()
      end
      M.close()
    end, "close (the chat beside the code: hide it)")
    map(buf, "refresh", M.refresh, "refresh")
  end
  for _, buf in ipairs({ S.layout.bufs.files, S.layout.bufs.diff, S.layout.bufs.chat, S.layout.bufs.input }) do
    map(buf, "next_pane", function()
      M.next_pane(1)
    end, "next pane (zoomed: show it full screen)")
    map(buf, "prev_pane", function()
      M.next_pane(-1)
    end, "previous pane (zoomed: show it full screen)")
    map(buf, "zoom", M.zoom, "show this pane full screen / the panes shown before")
    map(buf, "toggle_chat", M.toggle_chat, "toggle chat")
    map(buf, "toggle_files", M.toggle_files, "toggle file list")
    map(buf, "toggle_diff", M.toggle_diff, "toggle diff")
  end
  local b = S.layout.bufs
  -- Mouse: act when the button is released, so that dragging to select text keeps working.
  local function click(buf, lhs, fn, desc)
    vim.keymap.set("n", lhs, fn, { buffer = buf, silent = true, desc = "differ: " .. desc })
  end
  click(b.files, "<LeftRelease>", function()
    M.click_files(false)
  end, "select file")
  click(b.files, "<2-LeftMouse>", function()
    M.click_files(true)
  end, "open file diff")
  click(b.chat, "<LeftRelease>", M.click_chat, "open reference")
  map(b.diff, "explain", function()
    M.explain_ask()
  end, "explain the hunk (type a question)")
  map(b.diff, "explain_quick", function()
    M.explain()
  end, "explain the hunk (default question)")
  for name, fn in pairs({ explain = M.explain_ask, explain_quick = M.explain }) do
    if keys[name] then
      vim.keymap.set("x", keys[name], function()
        local a, c = vim.fn.line("v"), vim.fn.line(".")
        vim.api.nvim_feedkeys(vim.keycode("<Esc>"), "nx", false)
        local range = { math.min(a, c), math.max(a, c) }
        if name == "explain" then
          fn(range)
        else
          fn(nil, range)
        end
      end, { buffer = b.diff, nowait = true, silent = true, desc = "differ: explain the selected lines" })
    end
  end
  map(b.diff, "explain_toggle", function()
    M.explain_toggle()
  end, "show / hide the notes")
  map(b.diff, "comment", function()
    M.comment()
  end, "comment on the line")
  map(b.diff, "comments", function()
    M.comments_list()
  end, "list the comments")
  map(b.diff, "comment_submit", function()
    M.comment_submit()
  end, "send the comments as a change request")
  if keys.comment then
    vim.keymap.set("x", keys.comment, function()
      local a, c = vim.fn.line("v"), vim.fn.line(".")
      vim.api.nvim_feedkeys(vim.keycode("<Esc>"), "nx", false)
      M.comment({ math.min(a, c), math.max(a, c) })
    end, { buffer = b.diff, nowait = true, silent = true, desc = "differ: comment on the selected lines" })
  end
  map(b.files, "open", on_files_open, "show diff")
  map(b.files, "files_view", function()
    M.files_view()
  end, "switch list / tree view")
  map(b.files, "toggle_dir", function()
    M.toggle_dir()
  end, "open / close the directory")
  map(b.files, "close_dirs", function()
    M.toggle_all_dirs(false)
  end, "close all directories")
  map(b.files, "open_dirs", function()
    M.toggle_all_dirs(true)
  end, "open all directories")
  map(b.diff, "open", M.open_source, "jump to source")
  for _, buf in ipairs({ b.files, b.diff }) do
    map(buf, "next_hunk", function()
      M.step_hunk(1, vim.v.count1)
    end, "next hunk")
    map(buf, "prev_hunk", function()
      M.step_hunk(-1, vim.v.count1)
    end, "previous hunk")
    map(buf, "next_file", function()
      M.step_file(vim.v.count1)
    end, "next file")
    map(buf, "prev_file", function()
      M.step_file(-vim.v.count1)
    end, "previous file")
  end
  -- Moving the cursor in the file list previews that file's diff.
  vim.api.nvim_create_autocmd("CursorMoved", {
    group = augroup,
    buffer = b.files,
    callback = function()
      local idx = S and file_at(vim.api.nvim_win_get_cursor(0)[1])
      if idx and idx ~= S.selected then
        M.select(idx)
      end
    end,
  })
  for _, buf in ipairs(panes) do
    map(buf, "cancel", M.cancel, "cancel the AI request")
    map(buf, "lazygit", function()
      require("differ.lazygit").open()
    end, "open lazygit")
    map(buf, "commit", function()
      require("differ.review.commit").open()
    end, "draft the commit message with the AI")
    map(buf, "terminal", M.terminal, "continue in the AI tool's own UI")
  end
  map(b.chat, "open_ref", M.open_ref, "show the referenced code")
  map(b.chat, "apply_edit", M.apply_edit, "apply the proposed change")
  map(b.chat, "reject_edit", M.reject_edit, "reject the proposed change")
  map(b.chat, "apply_all_edits", M.apply_all_edits, "apply all proposed changes of the answer")
  map(b.chat, "undo_edit", M.undo_edit, "undo the applied change")
  for _, buf in ipairs({ b.chat, b.diff }) do
    map(buf, "terminal_log", M.terminal_log, "show the last output of the AI tool's UI")
    map(buf, "terminal_edit", function()
      M.edit(nil, true)
    end, "continue the edit session")
  end
  map(b.chat, "next_turn", function()
    M.step_turn(1)
  end, "next turn")
  map(b.chat, "prev_turn", function()
    M.step_turn(-1)
  end, "previous turn")

  -- Question box (below the chat pane)
  local input_opts = { buffer = b.input, silent = true }
  if keys.input_submit then
    vim.keymap.set(
      { "i", "n" },
      keys.input_submit,
      M.submit_input,
      vim.tbl_extend("force", input_opts, { desc = "differ: send" })
    )
  end
  if keys.input_newline then
    vim.keymap.set("i", keys.input_newline, function()
      vim.api.nvim_feedkeys(vim.keycode("<CR>"), "n", false) -- "n": do not trigger the send mapping
    end, vim.tbl_extend("force", input_opts, { desc = "differ: new line" }))
  end
  vim.keymap.set("n", "<Esc>", function()
    local win = S and (S.side and S.side.win or S.layout.wins.diff)
    if win_ok(win) then
      vim.api.nvim_set_current_win(win)
    end
  end, vim.tbl_extend("force", input_opts, { desc = "differ: back to the diff / the code" }))
  map(b.input, "cancel", M.cancel, "cancel the AI request")
  vim.api.nvim_create_autocmd({ "TextChanged", "TextChangedI" }, {
    group = augroup,
    buffer = b.input,
    callback = M.update_input_bar,
  })
  map(b.files, "ask", function()
    M.ask("file")
  end, "ask about the file")
  map(b.diff, "ask", function()
    M.ask("hunk")
  end, "ask about the hunk")
  map(b.chat, "ask", M.ask_followup, "follow-up question")
  map(b.chat, "tour", function()
    M.tour()
  end, "walk through the code step by step")
  if keys.ask then
    vim.keymap.set("x", keys.ask, function()
      local a, c = vim.fn.line("v"), vim.fn.line(".")
      vim.api.nvim_feedkeys(vim.keycode("<Esc>"), "nx", false)
      M.ask("selection", { math.min(a, c), math.max(a, c) })
    end, { buffer = b.diff, nowait = true, silent = true, desc = "differ: ask about the selection" })
  end
end

local INPUT_NS = vim.api.nvim_create_namespace("differ-input")

local function esc(text)
  return (text:gsub("%%", "%%%%"))
end

--- Refresh the question box: title bar (what the question is about) and the empty-state placeholder.
function M.update_input_bar()
  local s = M.get()
  if not s then
    return
  end
  local keys = config.options.keys
  local buf, win = s.layout.bufs.input, s.layout.wins.input
  local target, placeholder
  if s.pending and s.pending.tour then
    target, placeholder = "tour of " .. s.pending.label, tour.DEFAULT_QUESTION
  elseif s.pending then
    target, placeholder =
      "about " .. s.pending.label .. (s.pending.note and " (with the note)" or ""), "Type your question…"
  elseif #s.conv.entries > 0 then
    target, placeholder = "follow-up", "Ask a follow-up…"
  else
    target, placeholder = "the repository", "Ask about the code or its history…"
  end
  if not (s.pending or #s.conv.entries > 0 or config.options.ai.history) then
    target, placeholder = "no target yet", "Press " .. (keys.ask or "a") .. " on a hunk, a selection or a file first"
  end
  if win_ok(win) then
    local hints = {}
    if keys.input_submit then
      hints[#hints + 1] = esc(keys.input_submit) .. " send"
    end
    if keys.input_newline then
      hints[#hints + 1] = esc(keys.input_newline) .. " newline"
    end
    vim.wo[win].winbar = "%#DifferUserTitle# ↳ "
      .. esc(target)
      .. "%*%=%#DifferMeta#"
      .. table.concat(hints, " · ")
      .. " %*"
  end
  vim.api.nvim_buf_clear_namespace(buf, INPUT_NS, 0, -1)
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  if #lines == 1 and lines[1] == "" then
    vim.api.nvim_buf_set_extmark(
      buf,
      INPUT_NS,
      0,
      0,
      { virt_text = { { placeholder, "DifferMeta" } }, virt_text_pos = "overlay" }
    )
  end
end

local function show_chat()
  M.terminal_log_close() -- the chat pane may be showing Claude Code's old output
  if S and S.side then
    if vim.api.nvim_get_current_tabpage() == S.layout.tab then
      reveal_chat_here()
    else
      dock_chat()
    end
  elseif S and not win_ok(S.layout.wins.chat) then
    reveal_pane("chat")
  end
  if S and not S.term then
    layout.open_input(S.layout) -- it may have been closed on its own
  end
  M.update_input_bar()
end

--- Put the cursor in the question box (showing the chat pane first if it is hidden).
local function focus_input()
  show_chat()
  if S and win_ok(S.layout.wins.input) then
    vim.api.nvim_set_current_win(S.layout.wins.input)
    vim.cmd("startinsert!")
  end
end

--- The diff lines a cursor position or a range stands for: the first diff line in it and the lines
--- that follow inside the same hunk (a selection never spans hunks).
---@param s DifferSession
---@param range { [1]: integer, [2]: integer }?
---@return { file: DifferChange, hi: integer, hunk: DifferHunk, first: integer, last: integer, first_row: integer, last_row: integer }?
local function resolve_range(s, range)
  local file = s.files[s.selected]
  local a, b
  if range and range[1] then
    a, b = math.min(range[1], range[2]), math.max(range[1], range[2])
  else
    a = vim.api.nvim_win_get_cursor(s.layout.wins.diff)[1]
    b = a
  end
  local map = s.rendered.map
  local first_row
  for r = a, b do
    local e = map[r]
    if e and e.kind == "line" then
      first_row = r
      break
    end
  end
  if not (file and first_row) then
    return nil
  end
  local hi = map[first_row].hunk
  local last_row = first_row
  for r = first_row + 1, b do
    local e = map[r]
    if e and e.kind == "line" and e.hunk == hi then
      last_row = r
    else
      break
    end
  end
  local header = s.rendered.hunks[hi]
  return {
    file = file,
    hi = hi,
    hunk = file.hunks[hi],
    first = first_row - header,
    last = last_row - header,
    first_row = first_row,
    last_row = last_row,
  }
end

---@class DifferAskOpts
---@field tour boolean? ask for a guided tour
---@field question string? send this right away instead of opening the question box

--- The target of the question is known: type the question, or send the one given.
---@param s DifferSession
---@param ctx table
---@param opts DifferAskOpts?
local function begin(s, ctx, opts)
  ctx.tour = opts and opts.tour
  s.pending = ctx
  if opts and opts.question then
    M.submit(opts.question)
  else
    focus_input()
  end
end

--- Choose what to ask about, then type the question in the box below the chat.
---@param scope "hunk"|"selection"|"file"|"all"|"repo" repo: no part of the diff, the repository and its git history
---@param range { [1]: integer, [2]: integer }? diff-buffer lines (selection)
---@param opts DifferAskOpts?
function M.ask(scope, range, opts)
  if scope == "repo" and not config.options.ai.history and not (opts and opts.tour) then
    return notify("Reading the git history is turned off (ai.history)", vim.log.levels.WARN)
  end
  local s = M.get()
  if not s then
    return notify("The review UI is not open (:Differ)", vim.log.levels.WARN)
  end
  if s.conv.busy then
    return notify(
      "The AI is still answering (cancel with " .. (config.options.keys.cancel or ":Differ cancel") .. ")",
      vim.log.levels.WARN
    )
  end
  if scope == "repo" then
    return begin(s, { repo = true, label = "the repository" }, opts)
  end
  local lines = range
  if scope == "hunk" and not lines then
    lines = { vim.api.nvim_win_get_cursor(s.layout.wins.diff)[1] }
  end
  local ctx, err = context.build(scope, s, lines, config.options.ai.exclude)
  if not ctx then
    return notify(err, vim.log.levels.WARN)
  end
  -- An inline note about this code (K) comes along: the chat starts from it.
  if scope == "hunk" or scope == "selection" then
    local file = s.files[s.selected]
    local hunk, first, last
    if scope == "selection" then
      local r = resolve_range(s, lines)
      hunk, first, last = r and r.hunk, r and r.first, r and r.last
    else
      local e = s.rendered.map[lines[1]]
      hunk = e and e.hunk and file.hunks[e.hunk] or nil
    end
    if hunk then
      local base = explain.hunk_key(file.path, hunk)
      local note = (first and s.explain.notes[explain.range_key(base, first, last)]) or s.explain.notes[base]
      if note and note.state == "done" and note.text and vim.trim(note.text) ~= "" then
        ctx.note = { question = note.question, text = note.text }
      end
    end
  end
  begin(s, ctx, opts)
end

--- Ask a follow-up in the running conversation (no new diff context).
function M.ask_followup()
  local s = M.get()
  if not s then
    return
  end
  if #s.conv.entries == 0 then
    if config.options.ai.history then
      return M.ask("repo")
    end
    return notify("Start with a question about the diff first (a)", vim.log.levels.WARN)
  end
  s.pending = nil
  focus_input()
end

--- Is this session only a hidden chat about another repository? Then a question replaces it.
---@param s DifferSession
---@param abs string? file the question is about
local function left_behind(s, abs)
  local root = nav.realpath(s.root)
  return s.side ~= nil
    and s.layout.tab == nil
    and not win_ok(s.layout.wins.chat)
    and not s.conv.busy
    and not s.term
    and abs ~= nil
    and not (root and nav.within(root, abs))
end

--- Ask about lines of a file as it is now, from the file itself rather than from the diff: the
--- source shown in the centre pane or any buffer of a file in the repository. Outside the review
--- tab the code stays on screen and only the chat opens, beside it.
---@param buf integer? buffer of the file (default: the current one)
---@param range { [1]: integer, [2]: integer }? lines of the file (nil: the cursor line)
---@param whole boolean? the whole file
---@param opts DifferAskOpts?
function M.ask_code(buf, range, whole, opts)
  buf = (buf == nil or buf == 0) and vim.api.nvim_get_current_buf() or buf
  local name = vim.api.nvim_buf_get_name(buf)
  local abs = vim.bo[buf].buftype == "" and name ~= "" and nav.realpath(name) or nil
  if not abs then
    return notify("Open a file of the repository to ask about its code", vim.log.levels.WARN)
  end
  local first, last
  if whole then
    first, last = nil, nil
  elseif range and range[1] then
    first, last = math.min(range[1], range[2]), math.max(range[1], range[2])
  else
    local win = vim.fn.bufwinid(buf)
    first = vim.api.nvim_win_get_cursor(win ~= -1 and win or 0)[1]
    last = first
  end
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false) -- as it is now, saved or not

  local function finish(s)
    if s.conv.busy then
      return notify(
        "The AI is still answering (cancel with " .. (config.options.keys.cancel or ":Differ cancel") .. ")",
        vim.log.levels.WARN
      )
    end
    local root = nav.realpath(s.root)
    if not (root and nav.within(root, abs) and abs ~= root) then
      return notify(
        vim.fn.fnamemodify(name, ":~:.") .. " is outside the repository under review (" .. s.root .. ")",
        vim.log.levels.WARN
      )
    end
    local ctx, err = context.code(abs:sub(#root + 2), lines, first, last, config.options.ai.exclude)
    if not ctx then
      return notify(err, vim.log.levels.WARN)
    end
    if s.term then
      return notify(product() .. " is open in the chat pane; close it first", vim.log.levels.WARN)
    end
    if vim.api.nvim_get_current_tabpage() ~= s.layout.tab then
      dock_chat()
    end
    begin(s, ctx, opts)
  end

  local s = M.get()
  if s and left_behind(s, abs) then
    M.close()
    s = nil
  end
  if s then
    return finish(s)
  end
  M.open({
    cwd = vim.fs.dirname(abs),
    allow_empty = true,
    side = true,
    on_open = function(opened)
      finish(opened)
    end,
  })
end

---@param buf integer
---@return boolean
local function is_file(buf)
  return vim.bo[buf].buftype == "" and vim.api.nvim_buf_get_name(buf) ~= ""
end

--- :Differ ask — in the diff or the file list, about the diff; in any other buffer of a file, about
--- its code (the selected lines, the cursor line, or with `file` the whole file).
--- `repo` asks about the repository and its history from anywhere.
---@param scope "hunk"|"file"|"all"|"repo"|nil
---@param range { [1]: integer, [2]: integer }?
---@param opts DifferAskOpts?
function M.ask_command(scope, range, opts)
  local s = M.get()
  if scope == "repo" then
    local name = vim.bo.buftype == "" and vim.api.nvim_buf_get_name(0) or ""
    local abs = name ~= "" and nav.realpath(name) or nil
    if s and left_behind(s, abs) then
      M.close()
      s = nil
    end
    if s or not (config.options.ai.history or (opts and opts.tour)) then
      if s and vim.api.nvim_get_current_tabpage() ~= s.layout.tab then
        dock_chat()
      end
      return M.ask("repo", nil, opts)
    end
    return M.open({
      cwd = abs and vim.fs.dirname(abs) or nil,
      allow_empty = true,
      side = true,
      on_open = function()
        M.ask("repo", nil, opts)
      end,
    })
  end
  local buf = vim.api.nvim_get_current_buf()
  local own = false
  if s then
    for _, b in pairs(s.layout.bufs) do
      own = own or b == buf
    end
  end
  if s and not scope and (buf == s.layout.bufs.chat or buf == s.layout.bufs.input) then
    if opts then
      local ctx = s.pending ---@type table?
      if not ctx and #s.conv.entries > 0 then
        ctx = { followup = true, label = "this conversation" }
      end
      return begin(s, ctx or { repo = true, label = "the repository" }, opts)
    elseif s.pending then
      return focus_input()
    end
    return M.ask_followup()
  end
  if own or scope == "all" then
    if range then
      return M.ask("selection", range, opts)
    end
    return M.ask(scope or "hunk", nil, opts)
  end
  if not (range or scope) and not is_file(buf) and (config.options.ai.history or (opts and opts.tour)) then
    return M.ask_command("repo", nil, opts) -- a start screen, an empty buffer, ...: there is no code to ask about
  end
  return M.ask_code(buf, range, scope == "file", opts)
end

--- :Differ tour — like :Differ ask, but the answer is a tour through the code, shown step by step in
--- the code window. In the chat pane: about the code the conversation is about.
---@param question string? empty: open the question box (Enter sends the default question)
---@param range { [1]: integer, [2]: integer }?
---@param scope "repo"? about the whole repository instead of the code under the cursor
function M.tour(question, range, scope)
  question = vim.trim(question or "")
  M.ask_command(scope, range, { tour = true, question = question ~= "" and question or nil })
end

--- Prefix a prompt with what the user did with the proposed edits since the AI last heard
--- (the AI's session remembers its proposals, not what became of them).
---@param s table session
---@param text string
---@return string
local function with_edit_report(s, text)
  local report = edits.report(s.edit_events or {})
  s.edit_events = {}
  return report and (report .. "\n\n" .. text) or text
end

--- Send a question: about the chosen part of the diff, or as a follow-up.
---@param text string
---@return boolean sent
function M.submit(text)
  local s = M.get()
  if not s then
    return false
  end
  text = vim.trim(text or "")
  if text == "" and s.pending and s.pending.tour then
    text = tour.DEFAULT_QUESTION
  end
  if text == "" then
    return false
  end
  if s.conv.busy then
    notify(
      "The AI is still answering (cancel with " .. (config.options.keys.cancel or ":Differ cancel") .. ")",
      vim.log.levels.WARN
    )
    return false
  end
  local cfg = config.options
  local args
  if (s.pending and s.pending.repo) or (not s.pending and #s.conv.entries == 0 and cfg.ai.history) then
    args = {
      question = text,
      prompt = prompt.repository({ question = text, root = s.root, base = s.base }),
      label = "the repository",
    }
  elseif s.pending and not s.pending.followup then
    local ctx = s.pending
    local built, truncated = prompt.build({
      question = text,
      scope = ctx.scope,
      root = s.root,
      base = s.base,
      sections = ctx.sections,
      max_chars = cfg.ai.max_context_chars,
      earlier = ctx.note and { question = ctx.note.question, answer = ctx.note.text } or nil,
      kind = ctx.kind,
    })
    if truncated then
      notify(
        "The " .. (ctx.kind == "code" and "code" or "diff") .. " was truncated to ai.max_context_chars",
        vim.log.levels.WARN
      )
    end
    args = { question = text, prompt = built, label = ctx.label, meta = ctx.meta }
  elseif #s.conv.entries > 0 then
    args = { question = text, prompt = prompt.followup(text), label = "follow-up" }
  else
    notify(
      "Choose what to ask about first: press " .. (cfg.keys.ask or "a") .. " on a hunk, a selection or a file",
      vim.log.levels.WARN
    )
    return false
  end
  args.prompt = with_edit_report(s, args.prompt)
  if s.pending and s.pending.tour then
    args.tour = true
    args.prompt = args.prompt .. "\n\n" .. tour.INSTRUCTIONS
    args.label = args.label .. " · tour"
  elseif cfg.review.auto_tour then
    args.tour = "auto"
    args.prompt = args.prompt .. "\n\n" .. tour.AUTO
  end
  local note = s.pending and s.pending.note
  s.pending = nil
  vim.api.nvim_buf_set_lines(s.layout.bufs.input, 0, -1, false, { "" })
  show_chat()
  if note then
    -- the chat starts from the inline note: its question and answer come first
    table.insert(s.conv.entries, { role = "user", text = note.question, label = (args.label or "") .. " · note" })
    table.insert(s.conv.entries, { role = "ai", text = note.text, done = true, references = {} })
  end
  s.conv:ask(args)
  M.update_input_bar()
  return true
end

--- Send the text typed in the question box.
function M.submit_input()
  local s = M.get()
  if not s then
    return
  end
  local text = table.concat(vim.api.nvim_buf_get_lines(s.layout.bufs.input, 0, -1, false), "\n")
  if M.submit(text) then
    vim.cmd("stopinsert")
  end
end

--- Jump to the next/previous turn in the chat pane.
---@param dir 1|-1
function M.step_turn(dir)
  if not (S and win_ok(S.layout.wins.chat)) then
    return
  end
  local win = S.layout.wins.chat
  local turns = vim.b[S.layout.bufs.chat].differ_turns or {}
  local target = chat_ui.find_turn(turns, vim.api.nvim_win_get_cursor(win)[1], dir)
  if target then
    vim.api.nvim_win_set_cursor(win, { target, 0 })
  end
end

-- Inline notes under a hunk ("why was it implemented this way") -----------------

--- Draw the notes of the displayed file (virtual lines only).
function M.draw_notes()
  if not S then
    return
  end
  local win = S.layout.wins.diff
  local width = (win_ok(win) and vim.api.nvim_win_get_width(win) or 80) - 8
  explain.apply(S.layout.bufs.diff, S.rendered, S.files[S.selected], S.explain, width)
  comments.apply(S.layout.bufs.diff, S.rendered, S.files[S.selected], S.comments, width)
end

--- Ask why the hunk under the cursor was implemented this way and show the answer under it.
---@param question string? default: explain.DEFAULT_QUESTION
---@param range { [1]: integer, [2]: integer }? diff-buffer lines: explain just these lines instead of the whole hunk
function M.explain(question, range)
  local s = M.get()
  if not s then
    return notify("The review UI is not open (:Differ)", vim.log.levels.WARN)
  end
  M.back()
  local file = s.files[s.selected]
  local ctx, err, hunk, first, last
  if range and range[1] then
    local r = resolve_range(s, range)
    if not r then
      return notify("The selection contains no diff lines", vim.log.levels.WARN)
    end
    ctx, err = context.build("selection", s, { r.first_row, r.last_row }, config.options.ai.exclude)
    hunk, first, last = r.hunk, r.first, r.last
  else
    local lnum = vim.api.nvim_win_get_cursor(s.layout.wins.diff)[1]
    ctx, err = context.build("hunk", s, { lnum }, config.options.ai.exclude)
    local e = s.rendered.map[lnum]
    hunk = ctx and file.hunks[e.hunk]
  end
  if not ctx then
    return notify(err, vim.log.levels.WARN)
  end
  local base = explain.hunk_key(file.path, hunk)
  local key = first and explain.range_key(base, first, last) or base
  local note = s.explain.notes[key]
  if note and note.state == "pending" then
    return notify("Already asking about this " .. (first and "selection" or "hunk"))
  end
  question = (question and vim.trim(question) ~= "") and vim.trim(question) or explain.DEFAULT_QUESTION
  local text = prompt.build({
    question = question .. "\n\n" .. explain.INSTRUCTIONS,
    scope = ctx.scope,
    root = s.root,
    base = s.base,
    sections = ctx.sections,
    max_chars = config.options.ai.max_context_chars,
  })
  s.explain.notes[key] = { state = "pending", question = question, hunk = base, first = first, last = last }
  s.explain.visible = true
  M.draw_notes()

  -- its own session: the notes do not become part of the chat's conversation
  s.explain.adapter = s.explain.adapter or require("differ.ai").new(config.options, s.root)
  local function settle(state, body)
    if S ~= s or not s.explain.notes[key] then
      return -- closed, or the hunk changed meanwhile
    end
    s.explain.handles[key] = nil
    s.explain.notes[key] = { state = state, text = body, question = question, hunk = base, first = first, last = last }
    M.draw_notes()
    -- make sure the answer is on screen: bring it into view if it scrolled away
    local win = s.layout.wins.diff
    local cur_file = s.files[s.selected]
    local header, stop
    for i, hl in ipairs(s.rendered.hunks) do
      if cur_file and cur_file.hunks[i] and explain.hunk_key(cur_file.path, cur_file.hunks[i]) == base then
        header, stop = hl, (s.rendered.hunks[i + 1] or (#s.rendered.lines + 1)) - 1
      end
    end
    if header and win_ok(win) and not s.view then
      vim.api.nvim_win_call(win, function()
        local cur = vim.api.nvim_win_get_cursor(win)[1]
        local top = header + (first or 0)
        local shown = header + (last or 0)
        if (shown < vim.fn.line("w0") or shown > vim.fn.line("w$")) and cur >= header and cur <= stop then
          -- the cursor is still in that hunk: go to the note's place so that the answer is in view
          vim.fn.winrestview({ lnum = top, topline = math.max(top - 1, 1) })
        end
      end)
    end
    if state == "error" then
      notify("Explanation failed: " .. tostring(body), vim.log.levels.WARN)
    end
  end
  s.explain.handles[key] = s.explain.adapter:send(
    { prompt = text, question = question, meta = ctx.meta, cwd = s.root },
    {
      on_complete = function(resp)
        settle("done", resp.message)
      end,
      on_error = function(msg)
        settle("error", msg)
      end,
    }
  )
end

--- Same, asking your own question (a box with the default question filled in).
---@param range { [1]: integer, [2]: integer }?
function M.explain_ask(range)
  local s = M.get()
  if not s then
    return notify("The review UI is not open (:Differ)", vim.log.levels.WARN)
  end
  M.back()
  if range and range[1] then
    if not resolve_range(s, range) then
      return notify("The selection contains no diff lines", vim.log.levels.WARN)
    end
  else
    local entry = s.rendered.map[vim.api.nvim_win_get_cursor(s.layout.wins.diff)[1]]
    if not (entry and entry.hunk) then
      return notify("Put the cursor inside a hunk", vim.log.levels.WARN) -- before asking for a question
    end
  end
  vim.ui.input({ prompt = "Ask about this code: ", default = explain.DEFAULT_QUESTION }, function(input)
    if input then
      M.explain(input, range)
    end
  end)
end

--- Show or hide all notes.
function M.explain_toggle()
  if not S then
    return
  end
  S.explain.visible = not S.explain.visible
  M.draw_notes()
  notify(S.explain.visible and "Notes shown" or "Notes hidden")
end

--- Forget all notes (and stop the running requests).
function M.explain_clear()
  if not S then
    return
  end
  for _, handle in pairs(S.explain.handles) do
    handle.cancel()
  end
  S.explain.handles, S.explain.notes = {}, {}
  M.draw_notes()
end

-- Review comments and the change request ----------------------------------------

--- Comment on the line under the cursor (or the given diff-buffer range). On a line that already has
--- a comment this edits it; an empty text deletes it.
---@param range { [1]: integer, [2]: integer }?
function M.comment(range)
  local s = M.get()
  if not s then
    return notify("The review UI is not open (:Differ)", vim.log.levels.WARN)
  end
  M.back()
  local r = resolve_range(s, range)
  if not r then
    return notify("Put the cursor on a diff line", vim.log.levels.WARN)
  end
  local file, hi, hunk, first, last = r.file, r.hi, r.hunk, r.first, r.last
  local existing = comments.find_at(s.comments, file, hi, first)
  vim.ui.input({
    prompt = existing and "Edit comment: " or "Comment: ",
    default = existing and existing.text or nil,
  }, function(input)
    if input == nil or S ~= s then
      return
    end
    input = vim.trim(input)
    if existing then
      if input == "" then
        for i, c in ipairs(s.comments) do
          if c == existing then
            table.remove(s.comments, i)
            break
          end
        end
      else
        existing.text = input
      end
    elseif input ~= "" then
      s.comment_seq = s.comment_seq + 1
      table.insert(s.comments, comments.create(file, hunk, first, last, input, s.comment_seq))
    else
      return
    end
    comments.reanchor(s.comments, s.files) -- in case the changes were reloaded meanwhile
    M.draw_notes()
  end)
end

---@param c DifferComment
local function comment_line(c)
  return string.format(
    "%s — %s%s",
    comments.label(c),
    (c.text:gsub("%s*\n%s*", " ")),
    c.outdated and "  (outdated)" or ""
  )
end

--- Choose a comment to jump to, edit or delete.
function M.comments_list()
  local s = M.get()
  if not s then
    return notify("The review UI is not open (:Differ)", vim.log.levels.WARN)
  end
  if #s.comments == 0 then
    return notify("No comments yet (" .. (config.options.keys.comment or ":Differ comment") .. " on a diff line)")
  end
  vim.ui.select(s.comments, { prompt = "Review comments", format_item = comment_line }, function(c)
    if not c or S ~= s then
      return
    end
    vim.ui.select({ "Jump", "Edit", "Delete" }, { prompt = comment_line(c) }, function(action)
      if not action or S ~= s then
        return
      end
      if action == "Delete" then
        for i, x in ipairs(s.comments) do
          if x == c then
            table.remove(s.comments, i)
            break
          end
        end
        return M.draw_notes()
      end
      if c.outdated then
        return notify(
          "The code of this comment has changed; it stays in the request with its quoted lines",
          vim.log.levels.WARN
        )
      end
      for i, f in ipairs(s.files) do
        if f.path == c.path then
          if i ~= s.selected then
            M.select(i)
          end
          local hi = comments.locate(f, c)
          if hi then
            reveal_pane("diff")
          end
          if hi and win_ok(s.layout.wins.diff) then
            vim.api.nvim_set_current_win(s.layout.wins.diff)
            vim.api.nvim_win_set_cursor(s.layout.wins.diff, { s.rendered.hunks[hi] + c.first, 0 })
            if action == "Edit" then
              M.comment()
            end
          end
          return
        end
      end
    end)
  end)
end

--- Forget all comments.
function M.comments_clear()
  if S then
    S.comments = {}
    M.draw_notes()
  end
end

--- Send the collected comments as a change request: to the chat, to Claude Code, or out as Markdown.
function M.comment_submit()
  local s = M.get()
  if not s then
    return notify("The review UI is not open (:Differ)", vim.log.levels.WARN)
  end
  if #s.comments == 0 then
    return notify("No comments yet (" .. (config.options.keys.comment or ":Differ comment") .. " on a diff line)")
  end
  local ctx = { root = s.root, base = s.base }
  local targets = {
    { id = "chat", label = "Chat — ask the AI for the changes (read-only: nothing is edited)" },
    { id = "code", label = product() .. " — let it edit the files (it asks before every edit)" },
    { id = "copy", label = "Copy as Markdown" },
    { id = "file", label = "Save as a Markdown file" },
  }
  local function after_sent()
    notify("Comments kept; remove them with :Differ comments clear")
  end
  vim.ui.select(targets, {
    prompt = string.format("Send %d comment%s as a change request:", #s.comments, #s.comments == 1 and "" or "s"),
    format_item = function(t)
      return t.label
    end,
  }, function(t)
    if not t or S ~= s then
      return
    end
    if t.id == "chat" then
      if s.conv.busy then
        return notify(
          "The AI is still answering (cancel with " .. (config.options.keys.cancel or ":Differ cancel") .. ")",
          vim.log.levels.WARN
        )
      end
      show_chat()
      s.conv:ask({
        question = comments.summary(s.comments),
        prompt = with_edit_report(s, comments.chat_prompt(s.comments, ctx)),
        label = "change request",
        meta = { path = s.comments[1].path },
      })
      after_sent()
    elseif t.id == "code" then
      local choices = { "Yes, open " .. product() }
      if M.has_edit_session() then
        choices = { "Yes, continue the earlier " .. product() .. " session", "Yes, start a new session" }
      end
      choices[#choices + 1] = "Cancel"
      vim.ui.select(choices, {
        prompt = product() .. " will be able to edit files in " .. s.root .. " (it asks before every edit). Continue?",
      }, function(answer)
        if not (answer and answer:find("^Yes") and S == s) then
          return
        end
        M.edit(comments.edit_prompt(s.comments, ctx), answer:find("continue", 1, true) ~= nil)
      end)
    elseif t.id == "copy" then
      local md = comments.format(s.comments)
      vim.fn.setreg("+", md)
      vim.fn.setreg('"', md)
      notify(string.format("Copied %d comment%s as Markdown", #s.comments, #s.comments == 1 and "" or "s"))
    elseif t.id == "file" then
      local default = vim.fn.stdpath("state") .. "/differ/review-" .. os.date("%Y%m%d-%H%M%S") .. ".md"
      vim.ui.input({ prompt = "Save to: ", default = default }, function(path)
        if not path or vim.trim(path) == "" or S ~= s then
          return
        end
        path = vim.fn.fnamemodify(vim.fn.expand(vim.trim(path)), ":p")
        vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
        if vim.fn.writefile(vim.split(comments.format(s.comments), "\n", { plain = true }), path) == 0 then
          notify("Saved " .. path)
        else
          notify("Could not write " .. path, vim.log.levels.ERROR)
        end
      end)
    end
  end)
end

-- Showing code in the centre pane -------------------------------------------------

local FLASH_NS = vim.api.nvim_create_namespace("differ-flash")

---@param s DifferSession
---@param path string repo-relative path from the AI
---@return DifferChange?
local function find_change(s, path)
  for _, f in ipairs(s.files) do
    if f.path == path or f.old_path == path then
      return f
    end
  end
end

--- Resolve a reference path inside the repository; a bare file name is looked up in the file list.
---@return DifferResolved?
---@return string? err "outside"|"not_found"|"invalid"|"ambiguous"
---@return string[]? candidates
local function resolve_ref(s, file)
  local r, err = nav.resolve(s.root, file)
  if r then
    return r
  end
  if err == "not_found" then
    local cands = nav.find_candidates(s.root, file)
    if #cands == 1 then
      return nav.resolve(s.root, cands[1])
    elseif #cands > 1 then
      return nil, "ambiguous", cands
    end
  end
  return nil, err
end

--- An ordinary question got a tour: say so without moving the user.
local function offer_tour()
  local key = config.options.keys.open_ref
  notify("The answer has a tour" .. (key and (": " .. key .. " on a step in the chat goes there") or ": see the chat"))
end

--- Read the code each reference points at, so the chat can show it under the reference.
---@param entry DifferEntry
function M.attach_snippets(entry)
  local s = S
  if not s then
    return
  end
  entry.sig = s.sig
  if entry.edits then
    for _, ed in ipairs(entry.edits) do
      ed.line = edits.locate(s.root, ed)
    end
    local keys = config.options.keys
    local beside = vim.api.nvim_get_current_tabpage() ~= s.layout.tab
    local show = config.options.review.preview_edits and beside
    notify(
      string.format("The AI proposes %d change%s", #entry.edits, #entry.edits == 1 and "" or "s")
        .. (
          show and " — shown in the code"
          or keys.open_ref and (" (" .. keys.open_ref .. " on one in the chat shows it in the code)")
          or ""
        )
    )
    if show and not entry.tour then
      vim.schedule(function()
        if S == s then
          M.preview_ready(entry)
        end
      end)
    end
  end
  -- An ordinary question got a tour: it starts by itself beside the code, but never leaves the review.
  local in_review = vim.api.nvim_get_current_tabpage() == s.layout.tab
  if entry.tour and entry.wants_tour == "auto" and in_review then
    offer_tour()
  end
  if entry.wants_tour == true or (entry.tour and not in_review) then
    vim.schedule(function()
      if S == s then
        M.tour_ready(entry)
      end
    end)
  elseif config.options.review.follow_references and entry.references and entry.references[1] then
    -- the centre pane goes to the first place the answer points at (the cursor stays where it is)
    vim.schedule(function()
      if S == s then
        pcall(M.show_source, entry.references[1], nil, { focus = false, quiet = true })
      end
    end)
  end
  entry.snips = {}
  for i, ref in ipairs(entry.references or {}) do
    if i > 8 then
      break
    end
    local line = tonumber(ref.line)
    local lines, path
    local change = type(ref.file) == "string" and find_change(s, ref.file) or nil
    if ref.side == "old" or (change and change.status == "D") then
      path = (change and change.old_path) or ref.file
      if nav.safe_rel(path) then
        lines = nav.old_version(s.root, s.base, path)
      end
    elseif type(ref.file) == "string" then
      local r = resolve_ref(s, ref.file)
      if r then
        ref.file, path = r.rel, r.rel -- normalised (a bare name became a full path)
        local stat = vim.uv.fs_stat(r.abs)
        if stat and stat.size <= 1024 * 1024 then
          lines = vim.fn.readfile(r.abs)
        end
      end
    end
    if lines and line then
      local sn = nav.snippet(lines, line, tonumber(ref.end_line))
      if sn then
        sn.lang = syntax.lang_for(path)
        entry.snips[i] = sn
      end
    end
  end
end

--- Return the centre pane from a shown source to the diff.
function M.back()
  local s = S
  if not s or not s.view then
    return
  end
  local v = s.view
  s.view = nil
  clear_view_maps(v)
  local win = s.layout.wins.diff
  if win_ok(win) then
    vim.api.nvim_win_set_buf(win, s.layout.bufs.diff)
    for k, val in pairs(v.wo) do
      vim.wo[win][k] = val
    end
    M.update_bar()
  end
end

---@param buf integer
local function flash(buf, line, end_line)
  vim.api.nvim_buf_clear_namespace(buf, FLASH_NS, 0, -1)
  local last = vim.api.nvim_buf_line_count(buf)
  local to = nav.clamp_line(end_line or line, last)
  for l = line, math.min(to, line + 30) do
    pcall(vim.api.nvim_buf_set_extmark, buf, FLASH_NS, l - 1, 0, { line_hl_group = "Visual", priority = 50 })
  end
  vim.defer_fn(function()
    if vim.api.nvim_buf_is_valid(buf) then
      vim.api.nvim_buf_clear_namespace(buf, FLASH_NS, 0, -1)
    end
  end, 1500)
end

--- Highlight diff rows for a moment.
---@param buf integer
local function flash_rows(buf, from, to)
  flash(buf, from, to)
end

--- Show a buffer in the centre pane (in place of the diff) with the given line in view.
local function enter_source_view(buf, title, line, end_line, focus)
  local s = S
  if s and focus ~= false then
    reveal_pane("diff")
  end
  local win = s and s.layout.wins.diff
  if not (s and win_ok(win)) then
    return
  end
  local wo = vim.wo[win]
  if not s.view then
    s.view = {
      wo = {
        number = wo.number,
        relativenumber = wo.relativenumber,
        signcolumn = wo.signcolumn,
        cursorlineopt = wo.cursorlineopt,
        wrap = wo.wrap,
      },
    }
  else
    clear_view_maps(s.view)
  end
  vim.api.nvim_win_set_buf(win, buf)
  s.view.buf = buf
  source_view_wo(win)
  local back = config.options.keys.back
  s.view.bar_left = "%#DifferMeta# ◂ " .. esc(back or ":DifferBack") .. " / q  back to the diff %*  " .. esc(title)
  M.update_bar()
  -- Temporary keys on the shown file: back to the diff, or straight on to the next hunk / file.
  local k = config.options.keys
  local maps = {
    { back, M.back },
    { "q", M.back },
    {
      k.next_hunk,
      function()
        M.step_hunk(1, vim.v.count1)
      end,
    },
    {
      k.prev_hunk,
      function()
        M.step_hunk(-1, vim.v.count1)
      end,
    },
    {
      k.next_file,
      function()
        M.step_file(1)
      end,
    },
    {
      k.prev_file,
      function()
        M.step_file(-1)
      end,
    },
    { k.zoom, M.zoom },
    {
      k.next_pane,
      function()
        M.next_pane(1)
      end,
    },
    {
      k.prev_pane,
      function()
        M.next_pane(-1)
      end,
    },
  }
  s.view.map_buf, s.view.map_lhs = buf, {}
  local taken = {}
  local function set(mode, lhs, fn, desc)
    if lhs and not taken[mode .. lhs] then
      taken[mode .. lhs] = true
      vim.keymap.set(mode, lhs, fn, { buffer = buf, silent = true, nowait = true, desc = "differ: " .. desc })
      s.view.map_lhs[#s.view.map_lhs + 1] = { mode, lhs }
    end
  end
  for _, m in ipairs(maps) do
    set("n", m[1], m[2], "back to the diff")
  end
  -- A file as it is now (not the previous version): ask about the line or the selected lines.
  if vim.bo[buf].buftype == "" then
    set("n", k.ask, function()
      M.ask_code(buf, nil)
    end, "ask about this line")
    set("x", k.ask, function()
      local a, c = vim.fn.line("v"), vim.fn.line(".")
      vim.api.nvim_feedkeys(vim.keycode("<Esc>"), "nx", false)
      M.ask_code(buf, { math.min(a, c), math.max(a, c) })
    end, "ask about the selected lines")
  end
  if focus ~= false then
    vim.api.nvim_set_current_win(win)
  end
  line = nav.clamp_line(line, vim.api.nvim_buf_line_count(buf))
  pcall(vim.api.nvim_win_set_cursor, win, { line, 0 })
  vim.api.nvim_win_call(win, function()
    vim.cmd("normal! zz")
  end)
  flash(buf, line, end_line)
end

--- Show the version of a file at the diff base (read-only) in the centre pane.
---@param rel string
---@param line integer?
---@param end_line integer?
function M.show_old(rel, line, end_line, focus)
  local s = M.get()
  if not s then
    return
  end
  if not nav.safe_rel(rel) then
    return notify("Refused: " .. tostring(rel), vim.log.levels.WARN)
  end
  local lines, err = nav.old_version(s.root, s.base, rel)
  if not lines then
    return notify(err, vim.log.levels.WARN)
  end
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].buftype, vim.bo[buf].bufhidden, vim.bo[buf].swapfile = "nofile", "wipe", false
  pcall(vim.api.nvim_buf_set_name, buf, "differ://old/" .. rel)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  local ft = vim.filetype.match({ filename = rel })
  if ft then
    vim.bo[buf].filetype = ft
  end
  enter_source_view(buf, rel .. " (previous version)", line or 1, end_line, focus)
end

--- Open a file in the code window beside the chat.
---@param abs string
---@param line integer
---@param end_line integer?
---@param quiet boolean? do not highlight the lines for a moment
---@return integer? win
local function open_beside(abs, line, end_line, quiet)
  local s = S
  local win = s.side.win ---@type integer?
  local here = vim.api.nvim_get_current_tabpage()
  if
    not (
      win_ok(win)
      and vim.api.nvim_win_get_tabpage(win) == here
      and vim.bo[vim.api.nvim_win_get_buf(win)].buftype == ""
    )
  then
    win = nil
    for _, w in ipairs(vim.api.nvim_tabpage_list_wins(here)) do
      if
        not layout.pane_of(s.layout, w)
        and vim.api.nvim_win_get_config(w).relative == ""
        and vim.bo[vim.api.nvim_win_get_buf(w)].buftype == ""
      then
        win = w
        break
      end
    end
    if not win then -- a start screen alone beside the chat gives way to the code
      local others = vim.tbl_filter(function(w)
        return not layout.pane_of(s.layout, w) and vim.api.nvim_win_get_config(w).relative == ""
      end, vim.api.nvim_tabpage_list_wins(here))
      if #others == 1 and vim.bo[vim.api.nvim_win_get_buf(others[1])].buftype == "nofile" then
        win = others[1]
      end
    end
  end
  local buf = vim.fn.bufadd(abs)
  vim.bo[buf].buflisted = true
  if win then
    vim.api.nvim_set_current_win(win)
    vim.cmd("normal! m'") -- <C-o> comes back here
    if vim.api.nvim_win_get_buf(win) ~= buf then
      local ok, err = pcall(vim.api.nvim_win_set_buf, win, buf)
      if not ok then
        notify(tostring(err), vim.log.levels.WARN)
        return nil
      end
    end
  else
    win = vim.api.nvim_open_win(buf, true, { split = "left", win = s.layout.wins.chat })
    compat.set_width(s.layout.wins.chat, layout.widths(config.options, vim.o.columns).chat)
  end
  s.side.win = win
  vim.api.nvim_win_set_cursor(win, { nav.clamp_line(line, vim.api.nvim_buf_line_count(buf)), 0 })
  vim.cmd("normal! zvzz")
  if not quiet then
    flash(buf, line, end_line)
  end
  return win
end

-- Guided tours ---------------------------------------------------------------------

--- Take the marks and the temporary keys of the current step (of a tour or of the proposed
--- changes shown in the code) away.
---@param t table s.tour or s.preview
local function leave_step(t)
  local buf, saved = t.buf, t.saved
  t.buf, t.saved = nil, nil
  if not (buf and vim.api.nvim_buf_is_valid(buf)) then
    return
  end
  tour.clear(buf)
  preview.clear(buf)
  for _, m in ipairs(saved or {}) do
    pcall(vim.keymap.del, "n", m.lhs, { buffer = buf })
    if m.old then -- the buffer had its own mapping on this key
      vim.api.nvim_buf_call(buf, function()
        vim.fn.mapset("n", false, m.old)
      end)
    end
  end
end

--- Keys that exist only in the buffer of the current step; the buffer's own mappings on them come
--- back when the step is left.
---@param t table s.tour or s.preview
---@param buf integer
---@param list { [1]: string|false|nil, [2]: function, [3]: string }[] key, action, description
local function step_keys(t, buf, list)
  t.buf, t.saved = buf, {}
  for _, m in ipairs(list) do
    if m[1] then
      local old = vim.api.nvim_buf_call(buf, function()
        return vim.fn.maparg(m[1], "n", false, true)
      end)
      t.saved[#t.saved + 1] = { lhs = m[1], old = old.buffer == 1 and old or nil }
      vim.keymap.set("n", m[1], m[2], { buffer = buf, silent = true, nowait = true, desc = "differ: " .. m[3] })
    end
  end
end

--- The tour happens in the ordinary code screen: from the review tab, go to the tab page used
--- before it (or a new one) and bring the chat along.
local function go_to_code()
  if vim.api.nvim_get_current_tabpage() == S.layout.tab then
    local prev = vim.fn.tabpagenr("#")
    vim.cmd(prev > 0 and (prev .. "tabnext") or "tabnew")
  end
  dock_chat()
end

--- Show a step of a tour in the code window.
---@param entry DifferEntry
---@param i integer
function M.tour_goto(entry, i)
  local s = M.get()
  local step = s and entry.tour and entry.tour[i]
  if not step then
    return
  end
  M.preview_end()
  if s.tour then
    leave_step(s.tour)
    s.tour.entry.tour_at = nil
  end
  s.tour = { entry = entry, step = i }
  entry.tour_at = i
  local r, err = resolve_ref(s, step.file)
  if r then
    go_to_code()
    local win = open_beside(r.abs, step.line, step.end_line, true)
    if win then
      local keys = config.options.keys
      local hint = {}
      for _, k in ipairs({
        { i < #entry.tour and keys.tour_next, "next" },
        { i > 1 and keys.tour_prev, "back" },
        { keys.tour_end, "end" },
      }) do
        if k[1] then
          hint[#hint + 1] = k[1] .. " " .. k[2]
        end
      end
      tour.draw(win, step, i, #entry.tour, table.concat(hint, " · "))
      step_keys(s.tour, vim.api.nvim_win_get_buf(win), {
        {
          keys.tour_next,
          function()
            M.tour_step(1)
          end,
          "next step of the tour",
        },
        {
          keys.tour_prev,
          function()
            M.tour_step(-1)
          end,
          "previous step of the tour",
        },
        {
          keys.tour_end,
          function()
            M.tour_end()
          end,
          "end the tour",
        },
      })
    end
  else
    notify(
      ("Step %d: %s"):format(
        i,
        err == "outside" and ("refused, " .. step.file .. " is outside the repository")
          or ("file not found: " .. step.file)
      ) .. " (:Differ tour next goes on)",
      vim.log.levels.WARN
    )
  end
  render_chat()
end

--- The answer to a tour question arrived: go to the first step, unless the user is busy elsewhere.
---@param entry DifferEntry
function M.tour_ready(entry)
  local s = M.get()
  if not s then
    return
  end
  if not entry.tour then
    return notify("The AI answered without steps; see the chat", vim.log.levels.WARN)
  end
  local here = vim.api.nvim_get_current_tabpage()
  local chat = s.layout.wins.chat
  local near = here == s.layout.tab or (win_ok(chat) and vim.api.nvim_win_get_tabpage(chat) == here)
  if near and vim.fn.mode() == "n" and vim.fn.getcmdwintype() == "" then
    return M.tour_goto(entry, 1)
  end
  if entry.wants_tour == "auto" then
    return offer_tour() -- a tour being shown stays
  end
  if s.tour then
    M.tour_end()
  end
  s.tour = { entry = entry, step = 0 }
  notify("The tour is ready: :Differ tour next starts it")
end

---@param dir 1|-1
function M.tour_step(dir)
  local s = M.get()
  if not s then
    return notify("No tour (start one with :Differ tour)")
  end
  local t = s.tour
  if not t then -- the last tour of the conversation, from its start
    for i = #s.conv.entries, 1, -1 do
      if s.conv.entries[i].tour then
        return M.tour_goto(s.conv.entries[i], 1)
      end
    end
    return notify("No tour (start one with :Differ tour)")
  end
  local i = t.step + dir
  if i < 1 then
    return notify("This is the first step")
  elseif i > #t.entry.tour then
    return notify(
      "This was the last step"
        .. (config.options.keys.tour_end and (" (" .. config.options.keys.tour_end .. " ends the tour)") or "")
    )
  end
  M.tour_goto(t.entry, i)
end

function M.tour_end()
  local t = S and S.tour
  if not t then
    return
  end
  leave_step(t)
  t.entry.tour_at = nil
  S.tour = nil
  render_chat()
end

-- Proposed changes shown in the code ---------------------------------------------

--- Show a proposed change of an answer in the code window: the lines it replaces are marked and
--- the new text sits under them. In that buffer the edit keys apply, reject or undo it, and the tour
--- keys move between the proposals of the answer.
---@param entry DifferEntry
---@param i integer
function M.preview_goto(entry, i)
  local s = M.get()
  local ed = s and entry.edits and entry.edits[i]
  if not ed then
    return
  end
  M.tour_end()
  if s.preview then
    leave_step(s.preview)
  end
  s.preview = { entry = entry, idx = i }
  local target, err = edits.target(s.root, ed)
  if not target then
    notify(("Change %d: %s"):format(i, err), vim.log.levels.WARN)
    return render_chat()
  end
  local line
  if ed.state == "applied" then
    line = ed.line
  elseif ed.state ~= "rejected" then
    line = edits.locate(s.root, ed)
    ed.line = line or ed.line
  else
    line = ed.line
  end
  go_to_code()
  local win = open_beside(target.abs, line or 1, nil, true)
  if not win then
    return render_chat()
  end
  local keys = config.options.keys
  preview.draw(win, ed, line, i, #entry.edits, preview.hint(ed, i, #entry.edits))
  step_keys(s.preview, vim.api.nvim_win_get_buf(win), {
    {
      keys.apply_edit,
      function()
        M.apply_edit()
      end,
      "apply the proposed change",
    },
    {
      keys.reject_edit,
      function()
        M.reject_edit()
      end,
      "reject the proposed change",
    },
    {
      keys.undo_edit,
      function()
        M.undo_edit()
      end,
      "undo the applied change",
    },
    {
      keys.tour_next,
      function()
        M.preview_step(1)
      end,
      "next proposed change",
    },
    {
      keys.tour_prev,
      function()
        M.preview_step(-1)
      end,
      "previous proposed change",
    },
    {
      keys.tour_end,
      function()
        M.preview_end()
      end,
      "stop showing the proposed changes",
    },
  })
  render_chat()
end

---@param dir 1|-1
function M.preview_step(dir)
  local p = S and S.preview
  if not p then
    return notify("No proposed changes are shown")
  end
  local i = p.idx + dir
  if i < 1 then
    return notify("This is the first change")
  elseif i > #p.entry.edits then
    return notify("This was the last change")
  end
  M.preview_goto(p.entry, i)
end

function M.preview_end()
  local p = S and S.preview
  if not p then
    return
  end
  leave_step(p)
  S.preview = nil
  render_chat()
end

--- :Differ changes — show the latest proposed changes in the code, from the first one still waiting.
function M.preview_last()
  local s = M.get()
  if not s then
    return notify("No proposed changes (ask for a change first)")
  end
  for i = #s.conv.entries, 1, -1 do
    local e = s.conv.entries[i]
    if e.edits and #e.edits > 0 then
      for j, ed in ipairs(e.edits) do
        if ed.state == "pending" or ed.state == "failed" then
          return M.preview_goto(e, j)
        end
      end
      return M.preview_goto(e, 1)
    end
  end
  notify("No proposed changes (ask for a change first)")
end

--- After a proposal was handled in the code: on to the next one still waiting, or show the result.
---@param p table s.preview
local function preview_next_pending(p)
  local list = p.entry.edits
  for k = 1, #list do
    local j = (p.idx + k - 1) % #list + 1
    if list[j].state == "pending" then
      return M.preview_goto(p.entry, j)
    end
  end
  M.preview_goto(p.entry, p.idx)
  local undo = config.options.keys.undo_edit
  notify("All proposed changes are handled" .. (undo and (" (" .. undo .. " on an applied one undoes it)") or ""))
end

--- An answer proposed changes: show the first one in the code, unless the user is busy elsewhere.
---@param entry DifferEntry
function M.preview_ready(entry)
  local s = M.get()
  if not (s and entry.edits) then
    return
  end
  local here = vim.api.nvim_get_current_tabpage()
  local chat = s.layout.wins.chat
  -- beside the code only: in the review tab the changes wait in the chat (<CR> shows one)
  local near = here ~= s.layout.tab and win_ok(chat) and vim.api.nvim_win_get_tabpage(chat) == here
  if near and vim.fn.mode() == "n" and vim.fn.getcmdwintype() == "" then
    M.preview_goto(entry, 1)
  end
end

--- Go where a link in the chat points: a step of a tour, or a code location.
---@param link DifferChatLink
function follow_link(link)
  if link.tour then
    return M.tour_goto(link.tour.entry, link.tour.step)
  end
  M.show_source(link.ref, link.sig)
end

--- Show the code a reference points at in the centre pane, or beside the chat in the code window. Every path from the AI is validated.
---@param ref { file: string, line: integer?, end_line: integer?, side: string? }
---@param sig string? signature of the changes when the answer was written
---@param opts { focus: boolean?, quiet: boolean? }? focus = false keeps the cursor where it is (follow mode); quiet = no warnings
function M.show_source(ref, sig, opts)
  local s = M.get()
  if not s then
    return
  end
  opts = opts or {}
  local focus = opts.focus
  local function warn(msg)
    if not opts.quiet then
      notify(msg, vim.log.levels.WARN)
    end
  end
  local beside = s.side ~= nil and vim.api.nvim_get_current_tabpage() ~= s.layout.tab
  if beside and focus == false then
    return -- the code window is the user's: it only moves when they open a reference
  end
  if beside and ref.side ~= "old" and type(ref.file) == "string" then
    local r = resolve_ref(s, ref.file)
    if r then
      if sig and s.sig and sig ~= s.sig then
        warn("The files changed since this answer; the line may have moved")
      end
      return open_beside(r.abs, tonumber(ref.line) or 1, tonumber(ref.end_line))
    end
  end
  -- removed lines and deleted files are only in the review tab
  local gone = beside and (ref.side == "old" or find_change(s, ref.file) ~= nil)
  if gone or (not beside and not layout.shown(s.layout, "diff")) then
    if focus == false then
      return -- following references never changes the panes on screen
    end
    reveal_pane("diff")
  end
  local line, end_line = tonumber(ref.line) or 1, tonumber(ref.end_line)
  local change, change_idx = nil, nil
  if type(ref.file) == "string" then
    for i, f in ipairs(s.files) do
      if f.path == ref.file or f.old_path == ref.file then
        change, change_idx = f, i
        break
      end
    end
  end
  if sig and s.sig and sig ~= s.sig then
    warn("The files changed since this answer; the line may have moved")
  end
  -- A line that is part of the diff: move the diff itself there.
  if change and not change.binary then
    if change_idx ~= s.selected then
      M.select(change_idx)
    elseif s.view then
      M.back()
    end
    local row = diff_ui.row_for(s.rendered, line, ref.side)
    if row then
      local win = s.layout.wins.diff
      pcall(vim.api.nvim_win_set_cursor, win, { row, 0 })
      vim.api.nvim_win_call(win, function()
        vim.cmd("normal! zz")
      end)
      if focus ~= false then
        vim.api.nvim_set_current_win(win)
      end
      if win_ok(s.layout.wins.files) then
        pcall(vim.api.nvim_win_set_cursor, s.layout.wins.files, { file_line(change_idx), 0 })
      end
      flash_rows(s.layout.bufs.diff, row, diff_ui.row_for(s.rendered, end_line or line, ref.side) or row)
      return
    end
    -- not part of the diff: fall through and show the file itself
  end
  if ref.side == "old" or (change and change.status == "D") then
    return M.show_old((change and change.old_path) or ref.file, line, end_line, focus)
  end
  local r, err, cands = resolve_ref(s, ref.file)
  if not r then
    if err == "ambiguous" then
      if opts.quiet then
        return
      end
      return vim.ui.select(cands, { prompt = "Which file is " .. ref.file .. "?" }, function(choice)
        if choice and S == s then
          M.show_source(vim.tbl_extend("force", ref, { file = choice }), sig, opts)
        end
      end)
    elseif err == "outside" then
      return warn("Refused: " .. tostring(ref.file) .. " is outside the repository")
    end
    return warn("File not found: " .. tostring(ref.file))
  end
  local buf = vim.fn.bufadd(r.abs)
  vim.fn.bufload(buf)
  if vim.bo[buf].filetype == "" then
    local ft = vim.filetype.match({ buf = buf, filename = r.abs })
    if ft then
      vim.bo[buf].filetype = ft
    end
  end
  enter_source_view(buf, r.rel .. ":" .. line, line, end_line, focus)
end

--- Show the code of the reference under the cursor in the chat pane.
function M.open_ref()
  local s = M.get()
  if not (s and win_ok(s.layout.wins.chat)) then
    return
  end
  local pos = vim.api.nvim_win_get_cursor(s.layout.wins.chat)
  local at = chat_ui.edit_at(s.layout.bufs.chat, pos[1])
  if at and s.conv.entries[at.entry] then
    return M.preview_goto(s.conv.entries[at.entry], at.edit)
  end
  local link = chat_ui.link_at(s.layout.bufs.chat, pos[1], pos[2])
  if not link then
    return notify("No code location on this line")
  end
  follow_link(link)
end

--- Continue the conversation in the real Claude Code UI, shown in the chat pane.
---@param opts { write: boolean?, prompt: string?, session_id: string?, resume: boolean?, on_exit: fun(code: integer)? }? write: a session that may edit files (asking first), starting with `prompt`; session_id / resume continue an earlier one
---@return boolean launched
function M.terminal(opts)
  local s = M.get()
  if not s then
    notify("The review UI is not open (:Differ)", vim.log.levels.WARN)
    return false
  end
  if s.term and opts and opts.write then
    notify(product() .. " is already open in the chat pane; close it first", vim.log.levels.WARN)
    return false
  end
  if s.term then
    if win_ok(s.layout.wins.chat) then
      vim.api.nvim_set_current_win(s.layout.wins.chat)
      vim.cmd("startinsert")
    end
    return false
  end
  if s.conv.busy then
    notify(
      "The AI is still answering; wait or cancel first (the session cannot be used twice at once)",
      vim.log.levels.WARN
    )
    return false
  end
  local adapter = s.conv.adapter
  if not adapter.terminal_command then
    notify("The '" .. config.options.ai.provider .. "' provider has no terminal UI", vim.log.levels.WARN)
    return false
  end
  local argv, linked = adapter:terminal_command(opts)
  if vim.fn.executable(argv[1]) ~= 1 then
    notify("`" .. argv[1] .. "` was not found", vim.log.levels.ERROR)
    return false
  end

  show_chat()
  layout.close_input(s.layout) -- the TUI has its own input
  local win = s.layout.wins.chat
  local prev_width = vim.api.nvim_win_get_width(win)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = "hide" -- the output is kept after Claude Code exits (:Differ log)
  vim.api.nvim_win_set_buf(win, buf)
  compat.set_width(win, math.max(prev_width, math.floor(vim.o.columns * 0.55)))
  vim.wo[win].winbar = ""

  ---@param keep boolean keep the buffer (its output) for :Differ log
  local function restore(keep)
    if S ~= s then
      if vim.api.nvim_buf_is_valid(buf) then
        pcall(vim.api.nvim_buf_delete, buf, { force = true })
      end
      return
    end
    s.term = nil
    if win_ok(s.layout.wins.chat) then
      vim.api.nvim_win_set_buf(s.layout.wins.chat, s.layout.bufs.chat)
      layout.style_chat(s.layout.wins.chat)
      compat.set_width(s.layout.wins.chat, prev_width)
      layout.open_input(s.layout)
    end
    if keep and vim.api.nvim_buf_is_valid(buf) then
      if s.term_log and s.term_log ~= buf and vim.api.nvim_buf_is_valid(s.term_log) then
        pcall(vim.api.nvim_buf_delete, s.term_log, { force = true })
      end
      s.term_log = buf
    elseif vim.api.nvim_buf_is_valid(buf) then
      vim.api.nvim_buf_delete(buf, { force = true })
    end
    render_chat()
    M.update_input_bar()
    vim.cmd("stopinsert")
  end

  local job = -1
  local ok, err = pcall(vim.api.nvim_win_call, win, function()
    job = vim.fn.jobstart(argv, {
      term = true,
      cwd = s.root,
      on_exit = function(_, code)
        vim.schedule(function()
          restore(true)
          if opts and opts.on_exit then
            opts.on_exit(code)
          end
        end)
      end,
    })
  end)
  if not ok or job <= 0 then
    restore(false)
    notify("Could not start " .. argv[1] .. (ok and "" or (": " .. tostring(err))), vim.log.levels.ERROR)
    return false
  end
  s.term = { job = job, buf = buf }
  vim.api.nvim_set_current_win(win)
  vim.cmd("startinsert")
  if not linked and not (opts and opts.write) then
    notify("No AI session yet: started a new, separate " .. product() .. " session")
  end
  return true
end

-- The Claude Code session that may edit files: one per repository, remembered while Neovim runs,
-- so that it can be opened again and continued (its conversation is stored by Claude Code itself).
---@type table<string, string> repository root + tool name -> session id
local edit_sessions = {}

--- Open the interactive Claude Code session that may edit files (it asks before every edit).
---@param prompt string? first message
---@param continue boolean? continue the earlier session of this repository instead of starting a new one
function M.edit(prompt, continue)
  local s = M.get()
  if not s then
    return notify("The review UI is not open (:Differ)", vim.log.levels.WARN)
  end
  local key = s.root .. "\n" .. product()
  local id = continue and edit_sessions[key] or nil
  if continue and not id then
    return notify("No earlier " .. product() .. " edit session in this repository", vim.log.levels.WARN)
  end
  local resume = id ~= nil
  id = id or require("differ.ai.adapters.claude").new_session_id()
  local launched = M.terminal({
    write = true,
    prompt = prompt,
    session_id = id,
    resume = resume,
    on_exit = function(code)
      if resume and code ~= 0 and edit_sessions[key] == id then
        edit_sessions[key] = nil
        notify(product() .. " could not continue that session; the next one starts fresh", vim.log.levels.WARN)
      end
    end,
  })
  if launched then
    edit_sessions[key] = id
  end
end

--- Whether an earlier edit session of this repository can be continued.
---@return boolean
function M.has_edit_session()
  return S ~= nil and edit_sessions[S.root .. "\n" .. product()] ~= nil
end

--- Show the output of the last Claude Code view in the chat pane (read-only); q goes back to the chat.
function M.terminal_log()
  local s = M.get()
  if not s then
    return notify("The review UI is not open (:Differ)", vim.log.levels.WARN)
  end
  if s.term then
    return notify(product() .. " is running in the chat pane")
  end
  local buf = s.term_log
  if not (buf and vim.api.nvim_buf_is_valid(buf)) then
    return notify("No " .. product() .. " output yet")
  end
  show_chat()
  local win = s.layout.wins.chat
  local prev_width = vim.api.nvim_win_get_width(win)
  layout.close_input(s.layout)
  vim.api.nvim_win_set_buf(win, buf)
  compat.set_width(win, math.max(prev_width, math.floor(vim.o.columns * 0.55)))
  vim.wo[win].winbar = "%#DifferMeta# ◂ q back to the chat %*  " .. product() .. " output"
  s.log_view = { prev_width = prev_width, buf = buf }
  for _, lhs in ipairs({ "q", "<BS>" }) do
    vim.keymap.set(
      "n",
      lhs,
      M.terminal_log_close,
      { buffer = buf, silent = true, nowait = true, desc = "differ: back to the chat" }
    )
  end
  vim.api.nvim_set_current_win(win)
  vim.cmd("stopinsert")
end

--- Return the chat pane from the Claude Code output to the chat.
function M.terminal_log_close()
  local s = S
  if not (s and s.log_view) then
    return
  end
  local v = s.log_view
  s.log_view = nil
  if vim.api.nvim_buf_is_valid(v.buf) then
    for _, lhs in ipairs({ "q", "<BS>" }) do
      pcall(vim.keymap.del, "n", lhs, { buffer = v.buf })
    end
  end
  if win_ok(s.layout.wins.chat) then
    vim.api.nvim_win_set_buf(s.layout.wins.chat, s.layout.bufs.chat)
    layout.style_chat(s.layout.wins.chat)
    compat.set_width(s.layout.wins.chat, v.prev_width)
    layout.open_input(s.layout)
  end
  render_chat()
  M.update_input_bar()
end

function M.cancel()
  if S and S.conv:cancel() then
    notify("Cancelled")
  end
end

--- Forget the conversation and start a new one.
function M.reset_chat()
  if S then
    M.tour_end()
    S.edit_events = {}
    S.conv:reset()
  end
end

-- Proposed edits ------------------------------------------------------------------

--- The proposed edit under the cursor in the chat pane.
---@param s table session
---@return DifferEdit? edit
---@return DifferEntry? entry
---@return boolean? shown the edit shown in the code (the cursor is in its buffer)
local function edit_under_cursor(s)
  local p = s.preview
  if p and p.buf == vim.api.nvim_get_current_buf() then
    return p.entry.edits[p.idx], p.entry, true
  end
  if not win_ok(s.layout.wins.chat) then
    return nil
  end
  local at = chat_ui.edit_at(s.layout.bufs.chat, vim.api.nvim_win_get_cursor(s.layout.wins.chat)[1])
  local entry = at and s.conv.entries[at.entry]
  return entry and entry.edits and entry.edits[at.edit], entry
end

---@param s table session
---@param ed DifferEdit
---@return boolean ok
local function apply_one(s, ed)
  local ok, err, where = edits.apply(s.root, ed, { exclude = config.options.ai.exclude })
  if ok and where then
    ed.state, ed.error, ed.file, ed.line = "applied", nil, where.rel, where.line
  else
    ed.state, ed.error = "failed", err
  end
  s.edit_events = s.edit_events or {}
  table.insert(s.edit_events, { file = ed.file, state = ed.state, error = ed.error })
  return ok
end

--- Draw the proposed change shown in the code again (after it was handled from the chat), without
--- moving the cursor.
---@param s table session
local function redraw_preview(s)
  local p = s.preview
  if not (p and p.buf and vim.api.nvim_buf_is_valid(p.buf)) then
    return
  end
  local win = vim.fn.bufwinid(p.buf)
  if win == -1 then
    return
  end
  local ed = p.entry.edits[p.idx]
  local line = ed.state == "pending" and edits.locate(s.root, ed) or ed.line
  local view = vim.fn.getcurpos(win)
  preview.draw(win, ed, line, p.idx, #p.entry.edits, preview.hint(ed, p.idx, #p.entry.edits))
  if win ~= vim.api.nvim_get_current_win() then
    pcall(vim.api.nvim_win_set_cursor, win, { view[2], view[3] - 1 })
  end
end

--- Apply the proposed edit under the cursor (chat pane), or the one shown in the code. A failed one
--- can be tried again.
function M.apply_edit()
  local s = M.get()
  if not s then
    return
  end
  local ed, _, shown = edit_under_cursor(s)
  if not ed then
    return notify("No proposed change on this line")
  end
  if ed.state == "applied" then
    return notify(
      "Already applied"
        .. (config.options.keys.undo_edit and (" (" .. config.options.keys.undo_edit .. " undoes it)") or "")
    )
  end
  local ok = apply_one(s, ed)
  if ok then
    notify("Applied the change to " .. ed.file .. ":" .. ed.line)
  else
    notify(ed.error, vim.log.levels.WARN)
  end
  render_chat()
  M.refresh()
  if shown and ok then
    preview_next_pending(s.preview)
  else
    redraw_preview(s)
  end
end

--- Reject the proposed edit under the cursor (chat pane), or the one shown in the code.
function M.reject_edit()
  local s = M.get()
  if not s then
    return
  end
  local ed, _, shown = edit_under_cursor(s)
  if not ed then
    return notify("No proposed change on this line")
  end
  if ed.state == "applied" then
    local undo = config.options.keys.undo_edit
    return notify(
      "Already applied; " .. (undo and (undo .. " undoes it") or "undo it in the file (or with git)"),
      vim.log.levels.WARN
    )
  end
  ed.state, ed.error = "rejected", nil
  s.edit_events = s.edit_events or {}
  table.insert(s.edit_events, { file = ed.file, state = "rejected" })
  render_chat()
  if shown then
    preview_next_pending(s.preview)
  else
    redraw_preview(s)
  end
end

--- Undo an applied change (under the cursor in the chat, or shown in the code): the file gets the
--- text it had before, if nothing changed it since. The proposal can then be applied again.
function M.undo_edit()
  local s = M.get()
  if not s then
    return
  end
  local ed = edit_under_cursor(s)
  if not ed then
    return notify("No proposed change on this line")
  end
  if ed.state ~= "applied" then
    return notify("This change is not applied")
  end
  local ok, err = edits.revert(ed)
  if not ok then
    return notify(err, vim.log.levels.WARN)
  end
  ed.state, ed.error = "pending", nil
  ed.line = edits.locate(s.root, ed) or ed.line
  s.edit_events = s.edit_events or {}
  table.insert(s.edit_events, { file = ed.file, state = "undone" })
  notify("Undid the change to " .. ed.file)
  render_chat()
  M.refresh()
  redraw_preview(s)
end

--- Apply every pending change of the answer under the cursor (the last answer with changes
--- when the cursor is elsewhere), in order.
function M.apply_all_edits()
  local s = M.get()
  if not s then
    return
  end
  local _, entry = edit_under_cursor(s)
  if not entry then
    for i = #s.conv.entries, 1, -1 do
      local e = s.conv.entries[i]
      if e.edits and #e.edits > 0 then
        entry = e
        break
      end
    end
  end
  if not entry then
    return notify("No proposed changes")
  end
  local applied, failed = 0, 0
  for _, ed in ipairs(entry.edits) do
    if ed.state == "pending" or ed.state == "failed" then
      if apply_one(s, ed) then
        applied = applied + 1
      else
        failed = failed + 1
      end
    end
  end
  if applied + failed == 0 then
    return notify("Nothing left to apply")
  end
  notify(
    string.format("Applied %d change%s", applied, applied == 1 and "" or "s")
      .. (failed > 0 and string.format("; %d failed (see the chat)", failed) or ""),
    failed > 0 and vim.log.levels.WARN or nil
  )
  render_chat()
  M.refresh()
  redraw_preview(s)
end

--- Open the review UI (or focus it if it is already open).
---@param opts { cwd: string?, allow_empty: boolean?, side: boolean?, on_open: fun(s: DifferSession)? }? cwd: find the repository from here; allow_empty: open even with no changes (to ask about code); side: only the chat, beside the code in the current tab page; on_open: called once it is open
function M.open(opts)
  opts = opts or {}
  local cur = M.get()
  if cur and cur.side then
    local want = layout.visible(cur.layout)
    if not (want.files or want.diff) then
      want.files, want.diff = true, true
    end
    want.chat = true
    return set_panes(want)
  elseif cur then
    return vim.api.nvim_set_current_tabpage(cur.layout.tab)
  end
  if opening then
    return
  end
  opening = true
  local cfg = config.options
  git.changes(
    { cwd = opts.cwd, base = cfg.git.base, include_untracked = cfg.git.include_untracked },
    function(changes, err)
      opening = false
      if not changes then
        return notify(err, vim.log.levels.ERROR)
      end
      if #changes.files == 0 and not opts.allow_empty then
        if not cfg.ai.history then
          return notify("No changes to review")
        end
        notify("No changes to review; you can still ask about the repository and its history")
      end
      local ok_ai, adapter = pcall(require("differ.ai").new, cfg, changes.root)
      if not ok_ai then
        return notify(tostring(adapter), vim.log.levels.ERROR)
      end
      S = {
        layout = opts.side and layout.new() or layout.open(cfg),
        side = opts.side and {} or nil,
        root = changes.root,
        base = changes.base,
        files = changes.files,
        files_view = last_files_view or (cfg.ui.files_view == "tree" and "tree" or "list"),
        collapsed = (function()
          closed_dirs[changes.root] = closed_dirs[changes.root] or {}
          return closed_dirs[changes.root]
        end)(),
        selected = 1,
        rendered = diff_ui.render(nil),
        refreshing = false,
        dirty = false,
        sig = signature(changes.files),
        refmap = {},
        explain = { notes = {}, visible = true, handles = {} },
        comments = {},
        comment_seq = 0,
        conv = conversation.new(adapter, function()
          render_chat()
        end),
      }
      chat_ui.setup_highlights()
      vim.api.nvim_create_autocmd("ColorScheme", { group = augroup, callback = chat_ui.setup_highlights })
      S.conv.on_done = M.attach_snippets
      M.update_bar()
      S.conv.root = changes.root
      vim.api.nvim_create_autocmd("WinResized", {
        group = augroup,
        callback = function()
          local w = S and S.layout.wins.chat
          if w and win_ok(w) and vim.api.nvim_win_get_width(w) ~= S.chat_width then
            S.chat_width = vim.api.nvim_win_get_width(w)
            render_chat()
          end
        end,
      })
      -- beside the code, the question box goes away with the chat (:q)
      vim.api.nvim_create_autocmd("WinClosed", {
        group = augroup,
        callback = function(ev)
          local s = S
          if s and s.side and tonumber(ev.match) == s.layout.wins.chat then
            vim.schedule(function()
              if S == s and s.side and not win_ok(s.layout.wins.chat) then
                layout.close_chat(s.layout)
              end
            end)
          end
        end,
      })
      -- the file list shortens directories to its width: redraw when the window is resized
      vim.api.nvim_create_autocmd("WinResized", {
        group = augroup,
        callback = function()
          local w = S and S.layout.wins.files
          if w and win_ok(w) and vim.api.nvim_win_get_width(w) ~= S.files_width then
            render_files()
          end
        end,
      })
      setup_keymaps()
      render_chat()
      M.update_input_bar()
      render_files()
      if #S.files > 0 then
        M.select(S.files_map.order[1] or 1) -- the first file on screen
      else
        render_diff() -- "No changes"
      end
      if cfg.review.auto_refresh then
        vim.api.nvim_create_autocmd({ "FocusGained", "BufWritePost" }, {
          group = augroup,
          callback = function()
            if M.get() then
              M.refresh()
            end
          end,
        })
        S.watch = require("differ.review.watch").start(changes.root, cfg.review.refresh_debounce_ms, function()
          if M.get() then
            M.refresh()
          end
        end)
      end
      if opts.side then
        dock_chat()
      end
      if opts.on_open then
        opts.on_open(S)
      end
    end
  )
end

--- Re-read git changes; keeps the selected file and cursor positions where possible.
function M.refresh()
  if not S then
    return
  end
  if S.refreshing then
    S.dirty = true -- run again once the current refresh is done
    return
  end
  local s = S
  s.refreshing = true
  local cfg = config.options
  git.changes(
    { cwd = s.root, base = cfg.git.base, include_untracked = cfg.git.include_untracked },
    function(changes, err)
      s.refreshing = false
      if S ~= s then
        return -- closed meanwhile
      end
      if s.dirty then
        s.dirty = false
        vim.schedule(M.refresh)
      end
      if not changes then
        return notify(err, vim.log.levels.ERROR)
      end
      local sig = signature(changes.files)
      if sig == s.sig then
        return -- nothing changed: leave the screen alone
      end
      s.sig = sig
      local old = s.files[s.selected]
      local old_path = old and old.path
      local diff_win = s.layout.wins.diff
      local cursor = win_ok(diff_win) and not s.view and vim.api.nvim_win_get_cursor(diff_win) or { 1, 0 }

      s.files, s.root, s.base = changes.files, changes.root, changes.base
      local idx = math.min(s.selected, math.max(#s.files, 1))
      for i, f in ipairs(s.files) do
        if f.path == old_path then
          idx = i
          break
        end
      end
      s.selected = idx
      for _, key in ipairs(explain.prune(s.explain.notes, s.files)) do
        local handle = s.explain.handles[key]
        if handle then
          handle.cancel()
          s.explain.handles[key] = nil
        end
      end
      comments.reanchor(s.comments, s.files)
      render_files()
      render_diff()
      if win_ok(s.layout.wins.files) and #s.files > 0 then
        vim.api.nvim_win_set_cursor(s.layout.wins.files, { file_line(idx), 0 })
      end
      local same = s.files[idx] and s.files[idx].path == old_path
      if win_ok(diff_win) and not s.view then
        local row = same and math.min(cursor[1], #s.rendered.lines) or 1
        vim.api.nvim_win_set_cursor(diff_win, { math.max(row, 1), 0 })
      end
    end
  )
end

function M.close()
  local cur = M.get()
  if not cur then
    return
  end
  M.tour_end()
  M.back() -- remove the temporary key mapping from the shown file's buffer
  S = nil
  vim.api.nvim_clear_autocmds({ group = augroup })
  cur.conv.on_change = function() end
  cur.conv:cancel()
  if cur.term_log and vim.api.nvim_buf_is_valid(cur.term_log) then
    pcall(vim.api.nvim_buf_delete, cur.term_log, { force = true })
  end
  for _, handle in pairs(cur.explain.handles) do
    handle.cancel()
  end
  if cur.term then
    pcall(vim.fn.jobstop, cur.term.job)
  end
  stop_spinner(cur)
  if cur.watch then
    cur.watch.stop()
  end
  local tab = cur.layout.tab
  if cur.side then
    layout.close_chat(cur.layout)
  end
  if not tab then
    -- only the chat was open, beside the code
  elseif #vim.api.nvim_list_tabpages() > 1 then
    vim.cmd(vim.api.nvim_tabpage_get_number(tab) .. "tabclose")
  else
    vim.cmd("enew")
  end
  for _, buf in pairs(cur.layout.bufs) do
    if vim.api.nvim_buf_is_valid(buf) then
      vim.api.nvim_buf_delete(buf, { force = true })
    end
  end
end

return M
