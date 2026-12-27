local status = require("differ.git.status")
local diff = require("differ.git.diff")

local M = {}

local EMPTY_TREE = "4b825dc642cb6eb9a060e54bf8d69288fbee4904"

---@class DifferChange : DifferFileDiff
---@field untracked boolean
---@field staged boolean

---@class DifferChanges
---@field root string
---@field base string
---@field files DifferChange[]

--- Run git with an argument array (never through a shell).
--- With `cb` it is asynchronous and cb runs on the main loop; without it, blocks and returns the result.
---@param args string[]
---@param opts { cwd: string?, env: table<string, string>?, timeout: integer? }?
---@param cb fun(res: vim.SystemCompleted)?
function M.run(args, opts, cb)
  opts = opts or {}
  local cmd = { "git", "--no-pager", "-c", "core.quotepath=false" }
  vim.list_extend(cmd, args)
  local env = vim.tbl_extend("force", { GIT_OPTIONAL_LOCKS = "0" }, opts.env or {})
  local sysopts = { cwd = opts.cwd, text = true, env = env, timeout = opts.timeout }
  if cb then
    return vim.system(cmd, sysopts, vim.schedule_wrap(cb))
  end
  return vim.system(cmd, sysopts):wait()
end

local function trim(s)
  return (s or ""):gsub("%s+$", "")
end

--- Collect staged + unstaged + untracked changes relative to the base.
---@param opts { cwd: string?, base: string?, include_untracked: boolean? }?
---@param cb fun(changes: DifferChanges?, err: string?)
function M.changes(opts, cb)
  opts = opts or {}
  local cwd = opts.cwd or vim.uv.cwd()

  M.run({ "rev-parse", "--show-toplevel" }, { cwd = cwd }, function(r)
    if r.code ~= 0 then
      return cb(nil, "not a git repository: " .. cwd)
    end
    local root = trim(r.stdout)

    local function with_base(base)
      local diff_args = { "diff", "--no-ext-diff", "--no-color", "-M", base }
      M.run(diff_args, { cwd = root }, function(d)
        if d.code ~= 0 then
          return cb(nil, "git diff failed: " .. trim(d.stderr))
        end
        M.run({ "status", "--porcelain=v1", "-z", "-uall" }, { cwd = root }, function(s)
          if s.code ~= 0 then
            return cb(nil, "git status failed: " .. trim(s.stderr))
          end
          local entries = status.parse(s.stdout)
          local by_path = {}
          for _, e in ipairs(entries) do
            by_path[e.path] = e
          end

          local files = diff.parse(d.stdout)
          for _, f in ipairs(files) do
            local e = by_path[f.path]
            f.untracked = false
            f.staged = e ~= nil and e.x ~= " " and e.x ~= "?"
          end

          local untracked = {}
          if opts.include_untracked ~= false then
            for _, e in ipairs(entries) do
              if e.untracked then
                untracked[#untracked + 1] = e.path
              end
            end
          end

          local function finish()
            table.sort(files, function(a, b)
              return a.path < b.path
            end)
            cb({ root = root, base = base, files = files })
          end

          if #untracked == 0 then
            return finish()
          end
          local left = #untracked
          for _, path in ipairs(untracked) do
            -- `--no-index` exits with 1 when the files differ; that is the expected case.
            local args = { "diff", "--no-index", "--no-ext-diff", "--no-color", "--", "/dev/null", path }
            M.run(args, { cwd = root }, function(u)
              for _, f in ipairs(diff.parse(u.stdout)) do
                f.status, f.untracked, f.staged, f.path = "A", true, false, path
                files[#files + 1] = f
              end
              left = left - 1
              if left == 0 then
                finish()
              end
            end)
          end
        end)
      end)
    end

    if opts.base then
      return with_base(opts.base)
    end
    M.run({ "rev-parse", "--verify", "-q", "HEAD" }, { cwd = root }, function(h)
      with_base(h.code == 0 and "HEAD" or EMPTY_TREE) -- no commits yet: compare with the empty tree
    end)
  end)
end

return M
