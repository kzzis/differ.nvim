local M = {}

local ENV = {
  GIT_AUTHOR_NAME = "t",
  GIT_AUTHOR_EMAIL = "t@t",
  GIT_COMMITTER_NAME = "t",
  GIT_COMMITTER_EMAIL = "t@t",
  GIT_CONFIG_GLOBAL = "/dev/null",
  GIT_CONFIG_SYSTEM = "/dev/null",
}

---@param dir string
function M.git(dir, ...)
  local res = vim.system({ "git", ... }, { cwd = dir, text = true, env = ENV }):wait()
  assert(res.code == 0, "git failed: " .. table.concat({ ... }, " ") .. "\n" .. (res.stderr or ""))
  return res.stdout
end

function M.write(dir, path, content)
  local full = dir .. "/" .. path
  vim.fn.mkdir(vim.fn.fnamemodify(full, ":h"), "p")
  local f = assert(io.open(full, "wb"))
  f:write(content)
  f:close()
end

--- Create an initialised temporary repo (no commits yet).
function M.repo()
  local dir = vim.fn.resolve(vim.fn.tempname())
  vim.fn.mkdir(dir, "p")
  M.git(dir, "init", "-q", "-b", "main")
  return dir
end

--- Run the async git.changes and wait for it.
function M.changes(opts)
  local out, err, done
  require("differ.git").changes(opts, function(c, e)
    out, err, done = c, e, true
  end)
  assert(
    vim.wait(10000, function()
      return done
    end, 10),
    "git.changes timed out"
  )
  return out, err
end

return M
