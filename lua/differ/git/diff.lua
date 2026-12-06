local M = {}

---@class DifferDiffLine
---@field type "add"|"del"|"ctx"
---@field text string line text without the diff prefix
---@field old integer? line number in the old file
---@field new integer? line number in the new file
---@field no_eol boolean? followed by "\ No newline at end of file"

---@class DifferHunk
---@field old_start integer
---@field old_count integer
---@field new_start integer
---@field new_count integer
---@field header string text after the second @@
---@field lines DifferDiffLine[]

---@class DifferFileDiff
---@field path string current path (new path)
---@field old_path string? previous path (renames)
---@field status "A"|"M"|"D"|"R"
---@field binary boolean
---@field added integer
---@field deleted integer
---@field hunks DifferHunk[]

local UNESCAPES = { n = "\n", t = "\t", ['"'] = '"', ["\\"] = "\\" }

local function unquote(p)
  if p:sub(1, 1) == '"' and p:sub(-1) == '"' and #p >= 2 then
    local s = p:sub(2, -2):gsub("\\(.)", function(c)
      return UNESCAPES[c] or c
    end)
    return s
  end
  return p
end

--- Path from a `--- a/x` / `+++ b/x` line. Returns nil for /dev/null.
local function header_path(rest)
  rest = rest:gsub("\t.*$", "") -- git appends a tab after names containing spaces
  rest = unquote(rest)
  if rest == "/dev/null" then
    return nil
  end
  return (rest:gsub("^[ab]/", ""))
end

--- Path from `diff --git a/P b/P` (only reliable when both sides are equal).
local function header_fallback_path(rest)
  local len = #rest
  if len >= 5 and (len - 5) % 2 == 0 then
    local n = (len - 5) / 2
    local a, b = rest:sub(3, 2 + n), rest:sub(len - n + 1)
    if rest:sub(1, 2) == "a/" and rest:sub(3 + n, 3 + n + 2) == " b/" and a == b then
      return a
    end
  end
  return rest:match("^a/.- b/(.+)$") or rest
end

---@param text string
---@return DifferFileDiff[]
function M.parse(text)
  local files = {}
  ---@type DifferFileDiff?
  local file
  ---@type DifferHunk?
  local hunk
  local old_n, new_n, old_rem, new_rem = 0, 0, 0, 0

  local function process(line)
    if hunk then
      if old_rem <= 0 and new_rem <= 0 and line:sub(1, 1) ~= "\\" then
        hunk = nil -- hunk is complete: fall through to header handling
      else
        local c = line:sub(1, 1)
        local lines = hunk.lines
        if c == "+" then
          lines[#lines + 1] = { type = "add", text = line:sub(2), new = new_n }
          new_n, new_rem, file.added = new_n + 1, new_rem - 1, file.added + 1
        elseif c == "-" then
          lines[#lines + 1] = { type = "del", text = line:sub(2), old = old_n }
          old_n, old_rem, file.deleted = old_n + 1, old_rem - 1, file.deleted + 1
        elseif c == "\\" then
          if #lines > 0 then
            lines[#lines].no_eol = true
          end
        else
          lines[#lines + 1] = { type = "ctx", text = line:sub(2), old = old_n, new = new_n }
          old_n, new_n, old_rem, new_rem = old_n + 1, new_n + 1, old_rem - 1, new_rem - 1
        end
        return
      end
    end

    local rest = line:match("^diff %-%-git (.*)$")
    if rest then
      file = {
        path = header_fallback_path(rest),
        status = "M",
        binary = false,
        added = 0,
        deleted = 0,
        hunks = {},
      }
      files[#files + 1] = file
      return
    end
    if not file then
      return
    end
    local a, b, c, d, header = line:match("^@@ %-(%d+),?(%d*) %+(%d+),?(%d*) @@ ?(.*)$")
    if a then
      hunk = {
        old_start = tonumber(a),
        old_count = b == "" and 1 or tonumber(b),
        new_start = tonumber(c),
        new_count = d == "" and 1 or tonumber(d),
        header = header,
        lines = {},
      }
      file.hunks[#file.hunks + 1] = hunk
      old_n, new_n, old_rem, new_rem = hunk.old_start, hunk.new_start, hunk.old_count, hunk.new_count
    elseif line:match("^new file mode") then
      file.status = "A"
    elseif line:match("^deleted file mode") then
      file.status = "D"
    elseif line:match("^rename from ") then
      file.status = "R"
      file.old_path = unquote(line:sub(13))
    elseif line:match("^rename to ") then
      file.path = unquote(line:sub(11))
    elseif line:match("^Binary files ") or line:match("^GIT binary patch") then
      file.binary = true
    elseif line:match("^%-%-%- ") then
      local p = header_path(line:sub(5))
      if p and file.status ~= "R" then
        file.path = p
      end
    elseif line:match("^%+%+%+ ") then
      local p = header_path(line:sub(5))
      if p then
        file.path = p
      end
    end
  end

  for _, line in ipairs(vim.split(text, "\n", { plain = true })) do
    process(line)
  end
  return files
end

return M
