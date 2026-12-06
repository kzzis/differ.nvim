local M = {}

---@class DifferStatusEntry
---@field x string index status
---@field y string worktree status
---@field path string
---@field orig_path string? source path of a rename/copy
---@field untracked boolean

--- Parse `git status --porcelain=v1 -z` output.
---@param out string
---@return DifferStatusEntry[]
function M.parse(out)
  local entries = {}
  local fields = vim.split(out, "\0", { plain = true })
  local i = 1
  while i <= #fields do
    local f = fields[i]
    if #f >= 4 then
      local x, y, path = f:sub(1, 1), f:sub(2, 2), f:sub(4)
      local entry = { x = x, y = y, path = path, untracked = x == "?" and y == "?" }
      -- In -z mode a rename/copy is followed by one extra field: the source path.
      if x == "R" or x == "C" or y == "R" or y == "C" then
        entry.orig_path = fields[i + 1]
        i = i + 1
      end
      entries[#entries + 1] = entry
    end
    i = i + 1
  end
  return entries
end

return M
