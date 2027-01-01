--- Neovim APIs that were renamed after 0.11 (the oldest version differ supports): the new name where it
--- exists, else the old one, so that differ runs on 0.11 without deprecation warnings on newer versions.
local M = {}

--- vim.diff, renamed to vim.text.diff in 0.12.
---@diagnostic disable-next-line: deprecated
M.diff = (vim.text and vim.text.diff) or vim.diff

--- Set the width of a window: nvim_win_resize from 0.13, nvim_win_set_width before.
---@param win integer
---@param width integer
function M.set_width(win, width)
  local api = vim.api --[[@as table]]
  if api.nvim_win_resize then
    api.nvim_win_resize(win, width, -1, {})
  else
    api.nvim_win_set_width(win, width)
  end
end

return M
