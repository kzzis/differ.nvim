--- Decide what part of the diff is sent with a question (pure).
local prompt = require("differ.ai.prompt")

local M = {}

---@class DifferContext
---@field sections DifferPromptSection[]
---@field scope string description for the prompt
---@field label string short label for the chat
---@field meta { path: string?, line: integer? }

---@class DifferContextState
---@field files DifferChange[]
---@field selected integer
---@field rendered DifferRendered

---@param file DifferChange
local function file_section(file)
  local parts = {}
  for _, h in ipairs(file.hunks) do
    parts[#parts + 1] = prompt.format_hunk(h)
  end
  return { path = file.path, status = file.status, text = table.concat(parts, "\n") }
end

--- Build the context for a scope.
---@param scope "hunk"|"selection"|"file"|"all"
---@param state DifferContextState
---@param lines { [1]: integer, [2]: integer }? diff-buffer line range ("hunk": first element is the cursor line)
---@param exclude string[]
---@return DifferContext?
---@return string? error
function M.build(scope, state, lines, exclude)
  local file = state.files[state.selected]
  if not file then
    return nil, "No file selected"
  end
  local function excluded(f)
    return prompt.is_excluded(f.path, exclude)
  end
  local function refuse(f)
    return nil, f.path .. " is excluded from AI context (ai.exclude)"
  end

  if scope == "all" then
    local sections, skipped = {}, 0
    for _, f in ipairs(state.files) do
      if f.binary or excluded(f) then
        skipped = skipped + 1
      else
        sections[#sections + 1] = file_section(f)
      end
    end
    if #sections == 0 then
      return nil, "Nothing to send (all changes are binary or excluded)"
    end
    local label = "all changes"
    if skipped > 0 then
      label = label .. string.format(" (%d skipped)", skipped)
    end
    return { sections = sections, scope = "all changed files", label = label, meta = { path = state.files[1].path } }
  end

  if excluded(file) then
    return refuse(file)
  end
  if file.binary then
    return nil, file.path .. " is binary"
  end
  if #file.hunks == 0 then
    return nil, "No text changes in " .. file.path
  end

  if scope == "file" then
    return {
      sections = { file_section(file) },
      scope = "all changes of " .. file.path,
      label = file.path,
      meta = { path = file.path, line = file.hunks[1].new_start },
    }
  end

  local map = state.rendered.map
  if scope == "hunk" then
    local lnum = lines and lines[1] or 1
    local e = map[lnum]
    if not e or not e.hunk then
      return nil, "Put the cursor inside a hunk (or select lines)"
    end
    local h = file.hunks[e.hunk]
    return {
      sections = { { path = file.path, status = file.status, text = prompt.format_hunk(h) } },
      scope = string.format("one hunk of %s (new lines %d-%d)", file.path, h.new_start, h.new_start + math.max(h.new_count - 1, 0)),
      label = string.format("%s:%d", file.path, h.new_start),
      meta = { path = file.path, line = h.new_start },
    }
  end

  if scope == "selection" then
    if not lines then
      return nil, "No selection"
    end
    local first, last = math.min(lines[1], lines[2]), math.max(lines[1], lines[2])
    local by_hunk, order = {}, {}
    for lnum = first, last do
      local e = map[lnum]
      if e and e.kind == "line" then
        if not by_hunk[e.hunk] then
          by_hunk[e.hunk] = {}
          order[#order + 1] = e.hunk
        end
        table.insert(by_hunk[e.hunk], e.line)
      end
    end
    if #order == 0 then
      return nil, "The selection contains no diff lines"
    end
    local parts, from, to = {}, nil, nil
    for _, hi in ipairs(order) do
      local h = file.hunks[hi]
      parts[#parts + 1] = string.format("@@ part of hunk starting at new line %d @@\n%s", h.new_start, prompt.format_lines(by_hunk[hi]))
      for _, l in ipairs(by_hunk[hi]) do
        if l.new then
          from = math.min(from or l.new, l.new)
          to = math.max(to or l.new, l.new)
        end
      end
    end
    local range = from and string.format("%s:%d-%d", file.path, from, to) or file.path
    return {
      sections = { { path = file.path, status = file.status, text = table.concat(parts, "\n") } },
      scope = "selected diff lines of " .. file.path,
      label = "selection " .. range,
      meta = { path = file.path, line = from or file.hunks[order[1]].new_start },
    }
  end

  return nil, "Unknown scope: " .. tostring(scope)
end

return M
