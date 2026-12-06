local M = {}

---@class DifferLayout
---@field tab integer
---@field wins { files: integer, diff: integer, chat: integer?, input: integer? }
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
  if not (chat and vim.api.nvim_win_is_valid(chat)) or (layout.wins.input and vim.api.nvim_win_is_valid(layout.wins.input)) then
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

--- Open the three-pane layout in a new tab page.
---@param cfg DifferConfig
---@return DifferLayout
function M.open(cfg)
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
  local layout = { tab = tab, wins = { files = files_win, diff = diff_win, chat = chat_win }, bufs = bufs }
  M.open_input(layout)
  vim.api.nvim_set_current_win(files_win)
  return layout
end

--- Window options of the conversation pane (also used after the terminal view hands the window back).
---@param win integer
function M.style_chat(win)
  style(win, { cursorline = false, fixed = true, wrap = true, signcolumn = "yes:1", folds = true })
end

--- Show or hide the conversation pane.
---@param layout DifferLayout
---@param cfg DifferConfig
function M.toggle_chat(layout, cfg)
  local w = layout.wins.chat
  if w and vim.api.nvim_win_is_valid(w) then
    M.close_input(layout)
    vim.api.nvim_win_close(w, true)
    layout.wins.chat = nil
    return
  end
  local win = vim.api.nvim_open_win(layout.bufs.chat, false, {
    split = "right",
    win = layout.wins.diff,
    width = M.widths(cfg, vim.o.columns).chat,
  })
  M.style_chat(win)
  layout.wins.chat = win
  M.open_input(layout)
end

--- Show or hide the changed-files pane.
---@param layout DifferLayout
---@param cfg DifferConfig
---@return boolean shown
function M.toggle_files(layout, cfg)
  local w = layout.wins.files
  if w and vim.api.nvim_win_is_valid(w) then
    vim.api.nvim_win_close(w, true)
    layout.wins.files = nil
    return false
  end
  local win = vim.api.nvim_open_win(layout.bufs.files, false, {
    split = "left",
    win = layout.wins.diff,
    width = M.widths(cfg, vim.o.columns).files,
  })
  style(win, { cursorline = true, fixed = true })
  layout.wins.files = win
  return true
end

return M
