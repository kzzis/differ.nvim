--- Treesitter highlighting for code that is not in a real buffer (diff lines, answer snippets).
local M = {}

--- Treesitter language for a path, or nil when there is no usable parser.
---@param path string
---@return string?
function M.lang_for(path)
  local ft = vim.filetype.match({ filename = path })
  local lang = ft and vim.treesitter.language.get_lang(ft)
  if lang and pcall(vim.treesitter.language.add, lang) then
    return lang
  end
end

--- Highlight `texts` (one entry per line); returns { {row0, start_col, end_col, group}... }.
---@param texts string[]
---@param lang string
---@return { [1]: integer, [2]: integer, [3]: integer, [4]: string }[]
function M.marks(texts, lang)
  local src = table.concat(texts, "\n")
  local ok, parser = pcall(vim.treesitter.get_string_parser, src, lang)
  if not ok then
    return {}
  end
  local query = vim.treesitter.query.get(lang, "highlights")
  if not query then
    return {}
  end
  local ok_parse, trees = pcall(function()
    return parser:parse()
  end)
  if not ok_parse or not trees[1] then
    return {}
  end
  local out = {}
  for id, node in query:iter_captures(trees[1]:root(), src, 0, -1) do
    local name = query.captures[id]
    if name:sub(1, 1) ~= "_" and name ~= "spell" and name ~= "nospell" then
      local sr, sc, er, ec = node:range()
      for row = sr, er do
        local line = texts[row + 1] or ""
        local s = row == sr and sc or 0
        local e = row == er and ec or #line
        if e > s then
          out[#out + 1] = { row, s, e, "@" .. name .. "." .. lang }
        end
      end
    end
  end
  return out
end

return M
