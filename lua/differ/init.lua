local M = {}

---@param opts table?
function M.setup(opts)
  require("differ.config").setup(opts)
end

return M
