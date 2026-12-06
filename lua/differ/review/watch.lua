local M = {}

--- Paths inside .git that matter: staging (index) and branch changes (HEAD).
---@param fname string path relative to the repo root
local function relevant(fname)
  if fname == ".git" or fname:sub(1, 5) ~= ".git/" then
    return fname ~= ".git"
  end
  return fname == ".git/index" or fname == ".git/HEAD"
end
M.relevant = relevant

--- Call `on_change` (debounced, on the main loop) when files under `root` change.
--- macOS/Windows: recursive fs events. Elsewhere libuv cannot watch recursively, so poll.
---@param root string
---@param debounce_ms integer
---@param on_change fun()
---@return { stop: fun() }
function M.start(root, debounce_ms, on_change)
  local timer = vim.uv.new_timer()
  local handle
  local poll
  local function fire()
    timer:stop()
    timer:start(debounce_ms, 0, vim.schedule_wrap(on_change))
  end

  local function start_poll()
    if not poll then
      poll = vim.uv.new_timer()
      -- refresh() skips the redraw when nothing changed, so polling is cheap for the UI
      poll:start(2000, 2000, vim.schedule_wrap(on_change))
    end
  end

  local sysname = vim.uv.os_uname().sysname
  if sysname == "Darwin" or sysname:match("Windows") then
    handle = vim.uv.new_fs_event()
    local ok = handle:start(root, { recursive = true }, function(err, fname)
      if err then
        -- e.g. EMFILE on huge trees or a restricted environment: fall back to polling
        if handle and not handle:is_closing() then
          handle:close()
        end
        start_poll()
      elseif not fname or relevant(fname) then
        fire()
      end
    end)
    if ok ~= 0 and ok ~= true then
      handle = nil
    end
  end
  if not handle then
    start_poll()
  end

  return {
    stop = function()
      for _, h in ipairs({ timer, handle, poll }) do
        if h and not h:is_closing() then
          h:stop()
          h:close()
        end
      end
    end,
  }
end

return M
