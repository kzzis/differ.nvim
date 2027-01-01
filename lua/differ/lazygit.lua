--- lazygit in a floating window, in the repository being reviewed: review the AI's changes, apply
--- what it proposes, then stage and commit without leaving Neovim. When lazygit exits, the review
--- and the buffers of changed files are read again.
local config = require("differ.config")

local M = {}

---@type { buf: integer, win: integer }?
M.current = nil

---@param msg string
---@param level integer?
local function notify(msg, level)
  vim.notify("[differ] " .. msg, level)
end

--- The repository: the one under review, else the one around the current file or directory.
---@return string?
local function repo_root()
  local ok, session = pcall(require, "differ.review.session")
  local s = ok and session.get and session.get()
  if s and s.root then
    return s.root
  end
  local name = vim.api.nvim_buf_get_name(0)
  local file_dir = name ~= "" and vim.bo.buftype == "" and vim.fs.dirname(name) or nil
  for _, from in ipairs(file_dir and { file_dir, vim.fn.getcwd() } or { vim.fn.getcwd() }) do
    if from and vim.fn.isdirectory(from) == 1 then
      local out = vim.fn.systemlist({ "git", "-C", from, "rev-parse", "--show-toplevel" })
      if vim.v.shell_error == 0 and out[1] and out[1] ~= "" then
        return out[1]
      end
    end
  end
end

---@param fraction number
---@param total integer
local function size(fraction, total)
  return math.max(20, math.min(total - 2, math.floor(total * fraction)))
end

--- Open lazygit (again: focus it).
---@param args string[]? extra arguments for lazygit (e.g. { "log" })
function M.open(args)
  local cur = M.current
  if cur and vim.api.nvim_win_is_valid(cur.win) then
    vim.api.nvim_set_current_win(cur.win)
    return vim.cmd("startinsert")
  end
  local opts = config.options.lazygit or {}
  local cmd = opts.cmd or "lazygit"
  if vim.fn.executable(cmd) ~= 1 then
    return notify(
      cmd .. " is not installed (or not on $PATH): https://github.com/jesseduffield/lazygit",
      vim.log.levels.WARN
    )
  end
  local root = repo_root()
  if not root then
    return notify("Not inside a git repository", vim.log.levels.WARN)
  end
  local width, height = size(opts.width or 0.9, vim.o.columns), size(opts.height or 0.9, vim.o.lines - 2)
  local buf = vim.api.nvim_create_buf(false, true)
  local win = vim.api.nvim_open_win(buf, true, {
    relative = "editor",
    width = width,
    height = height,
    row = math.floor((vim.o.lines - 2 - height) / 2),
    col = math.floor((vim.o.columns - width) / 2),
    border = opts.border or "rounded",
    title = " lazygit ",
    title_pos = "center",
    style = "minimal",
  })
  M.current = { buf = buf, win = win }
  local argv = vim.list_extend({ cmd }, args or {})
  local ok, job = pcall(vim.fn.jobstart, argv, {
    term = true,
    cwd = root,
    on_exit = function()
      vim.schedule(function()
        M.closed(buf, win)
      end)
    end,
  })
  if not ok or job <= 0 then
    M.closed(buf, win)
    return notify("Could not start " .. cmd .. (ok and "" or (": " .. tostring(job))), vim.log.levels.ERROR)
  end
  pcall(vim.api.nvim_buf_set_name, buf, "differ://lazygit") -- not the long term:// name in the tab line
  vim.cmd("startinsert")
end

--- lazygit exited: close its window and read the changes again.
---@param buf integer
---@param win integer
function M.closed(buf, win)
  if vim.api.nvim_win_is_valid(win) then
    pcall(vim.api.nvim_win_close, win, true)
  end
  if vim.api.nvim_buf_is_valid(buf) then
    pcall(vim.api.nvim_buf_delete, buf, { force = true })
  end
  if M.current and M.current.buf == buf then
    M.current = nil
  end
  vim.cmd("silent! checktime") -- files lazygit changed (checkout, stash, discard)
  local ok, session = pcall(require, "differ.review.session")
  if ok and session.get() then
    session.refresh()
  end
end

return M
