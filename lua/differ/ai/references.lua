--- Find code locations written in plain text (pure). Used to make `path:line` in answers clickable.
local M = {}

---@class DifferTextRef
---@field s integer 0-based start byte
---@field e integer 0-based end byte (exclusive)
---@field file string
---@field line integer? nil for a file mentioned without a line
---@field end_line integer?

local FILE = "[%w_%-%./]+%.%a[%w]*" -- something like src/a/b.cs, needs an extension

local EXT = {}
for e in
  ([[cs csproj sln lua py js jsx ts tsx mjs cjs json jsonc md mdx sql sh bash zsh yml yaml toml ini cfg conf
  go rs java kt kts rb php c h cpp hpp cc swift css scss html xml txt vue svelte ex exs erl hs ml tf gradle lock env]]):gmatch(
    "%S+"
  )
do
  EXT[e] = true
end

--- Locations in one line of text: `path:12`, `path:12-20`, `path (L12)`, `path (L12-L20)`.
--- With `opts.bare`, files named without a line are returned too (line = nil): paths with a
--- directory anywhere, and bare file names only when written in `backticks`.
---@param text string
---@param opts { bare: boolean? }?
---@return DifferTextRef[]
function M.extract(text, opts)
  local found, seen = {}, {}
  local function add(s, e, file, a, b)
    if seen[s] then
      return
    end
    seen[s] = true
    local line = tonumber(a)
    if not line or line < 1 then
      return
    end
    local end_line = tonumber(b)
    if end_line and end_line <= line then
      end_line = nil
    end
    found[#found + 1] = { s = s - 1, e = e, file = file, line = line, end_line = end_line }
  end

  local init = 1
  while true do
    local s, e, file, a, b = text:find("(" .. FILE .. "):(%d+)%-?(%d*)", init)
    if not s then
      break
    end
    add(s, e, file, a, b ~= "" and b or nil)
    init = e + 1
  end
  init = 1
  while true do
    local s, e, file, a, b = text:find("(" .. FILE .. ")%s*%(L?(%d+)%-?L?(%d*)%)", init)
    if not s then
      break
    end
    add(s, e, file, a, b ~= "" and b or nil)
    init = e + 1
  end
  if opts and opts.bare then
    init = 1
    while true do
      local s, e = text:find(FILE, init)
      if not s then
        break
      end
      init = e + 1
      local token = text:sub(s, e)
      local ext = token:match("%.(%a[%w]*)$")
      local prev, nxt = text:sub(s - 1, s - 1), text:sub(e + 1, e + 1)
      local quoted = prev == "`" and nxt == "`"
      local ok = ext and EXT[ext:lower()] and not seen[s] and prev ~= "@" and token:sub(1, 2) ~= "//"
      if ok and (token:find("/", 1, true) or quoted) and not token:find("^%./?$") then
        seen[s] = true
        found[#found + 1] = { s = s - 1, e = e, file = token }
      end
    end
  end
  table.sort(found, function(x, y)
    return x.s < y.s
  end)
  return found
end

return M
