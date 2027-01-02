local compat = require("differ.compat")

local M = {}

---@class DifferLayout
---@field tab integer? tab page of the review UI (nil: only the chat was opened, beside the code)
---@field wins { files: integer?, diff: integer?, chat: integer?, input: integer? }
---@field bufs { files: integer, diff: integer, chat: integer, input: integer }

local function scratch(name, ft)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].bufhidden = "hide" -- the chat pane can be hidden and shown again
  vim.bo[buf].swapfile = false
  vim.bo[buf].filetype = ft
  vim.bo[buf].modifiable = false
  pcall(vim.api.nvim_buf_set_name, buf, name)
  return buf
end

local function style(win, opts)
  local wo = vim.wo[win]
  wo.number, wo.relativenumber, wo.signcolumn = false, false, "no"
  wo.wrap, wo.list, wo.spell, wo.foldcolumn = opts.wrap or false, false, false, "0"
  wo.linebreak = opts.wrap or false
  if opts.wrap then
    wo.breakindent, wo.breakindentopt = true, "shift:0,list:-1"
    wo.conceallevel, wo.concealcursor = 2, "nc"
  end
  wo.cursorline = opts.cursorline
  if opts.number_only then
    wo.cursorlineopt = "number" -- keep diff colours visible under the cursor
  end
  wo.winfixwidth = opts.fixed or false
  if opts.signcolumn then
    wo.signcolumn = opts.signcolumn
  end
  if opts.folds then
    wo.foldmethod, wo.foldexpr = "expr", "v:lua.require'differ.ui.chat'.foldexpr()"
    wo.foldtext, wo.foldenable, wo.foldlevel = "v:lua.require'differ.ui.chat'.foldtext()", true, 99
    wo.fillchars = "fold: "
  end
end

local INPUT_HEIGHT = 4

--- Open the question input below the chat pane.
---@param layout DifferLayout
function M.open_input(layout)
  local chat = layout.wins.chat
  if
    not (chat and vim.api.nvim_win_is_valid(chat))
    or (layout.wins.input and vim.api.nvim_win_is_valid(layout.wins.input))
  then
    return
  end
  local win = vim.api.nvim_open_win(layout.bufs.input, false, { split = "below", win = chat, height = INPUT_HEIGHT })
  style(win, { cursorline = false, wrap = true })
  vim.wo[win].winfixheight = true
  layout.wins.input = win
end

---@param layout DifferLayout
function M.close_input(layout)
  local w = layout.wins.input
  if w and vim.api.nvim_win_is_valid(w) then
    vim.api.nvim_win_close(w, true)
  end
  layout.wins.input = nil
end

--- Side pane widths: the configured widths, shrunk on narrow terminals so the diff keeps room.
---@param cfg DifferConfig
---@param columns integer
---@return { files: integer, chat: integer }
function M.widths(cfg, columns)
  return {
    files = math.max(20, math.min(cfg.ui.files_width, math.floor(columns * 0.22))),
    chat = math.max(30, math.min(cfg.ui.chat_width, math.floor(columns * 0.34))),
  }
end

--- The buffers of the panes, without any window yet.
---@return DifferLayout
function M.new()
  local bufs = {
    files = scratch("differ://files", "differ-files"),
    diff = scratch("differ://diff", "differ-diff"),
    chat = scratch("differ://chat", "differ-chat"),
    input = scratch("differ://input", "differ-input"),
  }
  vim.bo[bufs.input].modifiable = true
  -- Markdown highlighting from treesitter only: markdown renderer plugins draw tables and code
  -- blocks with virtual text that breaks in a narrow, wrapping pane.
  pcall(vim.treesitter.start, bufs.chat, "markdown")
  return { wins = {}, bufs = bufs }
end

--- Open the three-pane layout in a new tab page.
---@param cfg DifferConfig
---@return DifferLayout
function M.open(cfg)
  local layout = M.new()
  M.open_tab(layout, cfg)
  return layout
end

---@param layout DifferLayout
---@param cfg DifferConfig
function M.open_tab(layout, cfg)
  local bufs = layout.bufs
  vim.cmd("tabnew")
  local tab = vim.api.nvim_get_current_tabpage()
  local widths = M.widths(cfg, vim.o.columns)
  local diff_win = vim.api.nvim_get_current_win()
  vim.api.nvim_win_set_buf(diff_win, bufs.diff)
  local files_win = vim.api.nvim_open_win(bufs.files, false, { split = "left", win = diff_win, width = widths.files })
  local chat_win = vim.api.nvim_open_win(bufs.chat, false, { split = "right", win = diff_win, width = widths.chat })
  style(files_win, { cursorline = true, fixed = true })
  style(diff_win, { cursorline = true, number_only = true })
  M.style_chat(chat_win)
  style(files_win, { cursorline = true, fixed = true })
  layout.tab, layout.wins = tab, { files = files_win, diff = diff_win, chat = chat_win }
  M.open_input(layout)
  vim.api.nvim_set_current_win(files_win)
end

--- Open the chat and its question box at the right edge of the current tab page.
---@param layout DifferLayout
---@param cfg DifferConfig
function M.open_chat(layout, cfg)
  local width = M.widths(cfg, vim.o.columns).chat
  local win = vim.api.nvim_open_win(layout.bufs.chat, false, { split = "right", win = -1, width = width })
  M.style_chat(win)
  layout.wins.chat = win
  M.open_input(layout)
end

--- Close the chat and its question box. A tab page that would be left without a window gets one
--- first: the diff in the review tab, an empty buffer beside the code.
---@param layout DifferLayout
function M.close_chat(layout)
  M.close_input(layout)
  local chat = layout.wins.chat
  if chat and vim.api.nvim_win_is_valid(chat) then
    local tab = vim.api.nvim_win_get_tabpage(chat)
    local others = vim.iter(vim.api.nvim_tabpage_list_wins(tab)):any(function(w)
      return w ~= chat and vim.api.nvim_win_get_config(w).relative == ""
    end)
    if not others then
      local review = tab == layout.tab
      local buf = review and layout.bufs.diff or vim.api.nvim_create_buf(true, false)
      local win = vim.api.nvim_open_win(buf, false, { split = "left", win = chat })
      if review then
        style(win, { cursorline = true, number_only = true })
        layout.wins.diff = win
      end
    end
    vim.api.nvim_win_close(chat, true)
  end
  layout.wins.chat = nil
end

--- Window options of the conversation pane (also used after the terminal view hands the window back).
---@param win integer
function M.style_chat(win)
  style(win, { cursorline = false, fixed = true, wrap = true, signcolumn = "yes:1", folds = true })
end

--- The panes, left to right.
M.PANES = { "files", "diff", "chat" }

---@param layout DifferLayout
---@param name "files"|"diff"|"chat"
function M.shown(layout, name)
  local w = layout.wins[name]
  return w ~= nil and vim.api.nvim_win_is_valid(w)
end

--- Which panes are on screen.
---@param layout DifferLayout
---@return table<string, boolean>
function M.visible(layout)
  local out = {}
  for _, name in ipairs(M.PANES) do
    out[name] = M.shown(layout, name) or nil
  end
  return out
end

--- Pane a window belongs to (the question box belongs to the chat), or nil.
---@param layout DifferLayout
---@param win integer
---@return "files"|"diff"|"chat"|nil
function M.pane_of(layout, win)
  for _, name in ipairs(M.PANES) do
    if layout.wins[name] == win then
      return name
    end
  end
  if layout.wins.input == win then
    return "chat"
  end
end

--- Widths of the panes on screen. With the diff shown, the side panes keep their widths and the
--- diff takes the rest; without it, the chat (or else the file list) takes the rest.
---@param layout DifferLayout
---@param cfg DifferConfig
function M.fit(layout, cfg)
  local widths = M.widths(cfg, vim.o.columns)
  local wide = M.shown(layout, "diff") and "diff" or (M.shown(layout, "chat") and "chat" or "files")
  for _, name in ipairs(M.PANES) do
    local w = layout.wins[name]
    if w and vim.api.nvim_win_is_valid(w) then
      vim.wo[w].winfixwidth = name ~= wide and name ~= "diff"
    end
  end
  for _, name in ipairs({ "files", "chat" }) do
    local w = layout.wins[name]
    if name ~= wide and w and vim.api.nvim_win_is_valid(w) then
      compat.set_width(w, widths[name])
    end
  end
end

--- Show exactly the given panes (at least one), in the order files | diff | chat.
--- Panes are opened before others are closed, so the tab page always keeps a window.
---@param layout DifferLayout
---@param cfg DifferConfig
---@param want table<string, boolean>
---@return table<string, boolean> opened the panes that were opened
function M.apply(layout, cfg, want)
  local opened = {}
  local widths = M.widths(cfg, vim.o.columns)
  if want.diff and not M.shown(layout, "diff") then
    -- right of the file list, or else at the left edge of the tab page (left of the chat column)
    local cfg_win = M.shown(layout, "files") and { split = "right", win = layout.wins.files }
      or { split = "left", win = -1 }
    local win = vim.api.nvim_open_win(layout.bufs.diff, false, cfg_win)
    style(win, { cursorline = true, number_only = true })
    layout.wins.diff, opened.diff = win, true
  end
  if want.files and not M.shown(layout, "files") then
    local win = vim.api.nvim_open_win(layout.bufs.files, false, { split = "left", win = -1, width = widths.files })
    style(win, { cursorline = true, fixed = true })
    layout.wins.files, opened.files = win, true
  end
  if want.chat and not M.shown(layout, "chat") then
    M.open_chat(layout, cfg)
    opened.chat = true
  end
  for _, name in ipairs(M.PANES) do
    if not want[name] and M.shown(layout, name) then
      if name == "chat" then
        M.close_input(layout)
      end
      vim.api.nvim_win_close(layout.wins[name], true)
    end
    if not M.shown(layout, name) then
      layout.wins[name] = nil
    end
  end
  M.fit(layout, cfg)
  return opened
end

--- Show or hide the conversation pane.
---@param layout DifferLayout
---@param cfg DifferConfig
function M.toggle_chat(layout, cfg)
  local want = M.visible(layout)
  want.chat = not want.chat or nil
  if next(want) then
    M.apply(layout, cfg, want)
  end
end

--- Show or hide the changed-files pane.
---@param layout DifferLayout
---@param cfg DifferConfig
---@return boolean shown
function M.toggle_files(layout, cfg)
  local want = M.visible(layout)
  want.files = not want.files or nil
  if next(want) then
    M.apply(layout, cfg, want)
  end
  return M.shown(layout, "files")
end

return M
