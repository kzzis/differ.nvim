local chat = require("differ.ui.chat")

local function row_of(r, text)
  for i, l in ipairs(r.lines) do
    if l == text then
      return i
    end
  end
end

describe("ui.chat.render", function()
  local KEYS = { ask = "a", cancel = "<C-c>" }

  it("shows the available keys for an empty conversation", function()
    local r = chat.render({ entries = {} }, KEYS)
    local text = table.concat(r.lines, "\n")
    assert.is_truthy(text:find("Ask about the change", 1, true))
    assert.is_truthy(text:find("v a ", 1, true))
    assert.is_truthy(text:find("<C-c>", 1, true))
    -- a disabled key is not listed
    local none = table.concat(chat.render({ entries = {} }, { ask = "a", cancel = false }).lines, "\n")
    assert.is_nil(none:find("cancel", 1, true))
  end)

  it("renders flat headers for turns, with the label dimmed", function()
    local r = chat.render({
      entries = {
        { role = "user", text = "why?\nreally", label = "a.lua:3" },
        { role = "ai", text = "Because\nof X\n\n", done = true },
      },
    })
    assert.are.same({ "󰌢  a.lua:3", "why?", "really", "", "󰚩", "Because", "of X", "" }, r.lines)
    assert.are.same({}, r.bands) -- no coloured bands behind the headers
    assert.are.same({ 0, 0, #"󰌢", "DifferUserTitle" }, r.marks[1])
    assert.are.same({ 0, #"󰌢" + 2, #"󰌢" + 2 + 7, "DifferMeta" }, r.marks[2])
  end)

  it("renders references as links and maps their lines", function()
    local ref = { file = "a.lua", line = 3, end_line = 5, description = "check" }
    local r = chat.render({
      entries = { { role = "user", text = "q" }, { role = "ai", text = "done", done = true, references = { ref } } },
    })
    local n = row_of(r, "  ↪ a.lua:3-5  check")
    assert.is_truthy(n)
    assert.are.equal(ref, r.refmap[n])
    local found
    for _, m in ipairs(r.marks) do
      if m[1] == n - 1 and m[4] == "DifferRef" then
        found = m
      end
    end
    assert.are.same({ n - 1, 6, 6 + #"a.lua:3-5", "DifferRef" }, found)
  end)

  it("renders errors, cancellation and the thinking placeholder", function()
    local r = chat.render({
      entries = {
        { role = "user", text = "q" },
        { role = "ai", text = "", done = true, error = "Not logged in\nrun /login" },
        { role = "user", text = "q2" },
        { role = "ai", text = "partial", done = true, cancelled = true },
        { role = "user", text = "q3" },
        { role = "ai", text = "", done = false },
      },
    })
    assert.is_truthy(row_of(r, "⚠ Not logged in run /login"))
    assert.is_truthy(row_of(r, "(cancelled)"))
    assert.is_truthy(row_of(r, "…"))
  end)
end)

describe("ui.chat.winbar", function()
  local KEYS = { ask = "a", cancel = "<C-c>" }

  it("has no title, only state and the key hint", function()
    local w = chat.winbar({ entries = {}, busy = false }, KEYS)
    assert.is_nil(w:find("AI", 1, true))
    assert.is_nil(w:find("✦", 1, true))
  end)

  it("shows progress and the cancel key while busy", function()
    local w = chat.winbar({ entries = {}, busy = true, status = "Reading 100%.lua" }, KEYS, 0)
    assert.is_truthy(w:find("Reading 100%%.lua", 1, true))
    assert.is_truthy(w:find("<C-c> cancel", 1, true))
    assert.is_truthy(w:find("⠋", 1, true))
    assert.is_truthy(chat.winbar({ entries = {}, busy = true }, KEYS, 1):find("⠙", 1, true))
  end)

  it("shows the ask key when idle and flags a failed last request", function()
    assert.is_truthy(chat.winbar({ entries = {}, busy = false }, KEYS):find("a ask", 1, true))
    local failed = chat.winbar({ entries = { { role = "ai", error = "x" } }, busy = false }, KEYS)
    assert.is_truthy(failed:find("failed", 1, true))
  end)
end)

describe("ui.chat extras", function()
  local conv = {
    entries = {
      { role = "user", text = "q1", label = "a.lua:1" },
      { role = "ai", text = "Intro\n```lua\nlocal x = 1\n```\nOutro", done = true },
      { role = "user", text = "q2" },
      { role = "ai", text = "second", done = true },
    },
  }

  it("marks turn starts and draws a coloured bar next to every message line", function()
    local r = chat.render(conv, {})
    assert.are.same({ 1, 11 }, r.turns)
    local bars = {}
    for _, b in ipairs(r.bars) do
      bars[b[1]] = b[2]
    end
    assert.are.equal("DifferUserTitle", bars[0]) -- "You" header
    assert.are.equal("DifferUserTitle", bars[1]) -- question text
    assert.is_nil(bars[2]) -- blank separator
    assert.are.equal("DifferAITitle", bars[3]) -- "AI" header
    assert.are.equal("DifferAITitle", bars[8]) -- last line of the first answer ("Outro")
  end)

  it("gives code blocks a background and dims the fences", function()
    local r = chat.render(conv, {})
    local bands = {}
    for _, b in ipairs(r.bands) do
      bands[b[1]] = b[2]
    end
    -- rows: 3 "AI", 4 "Intro", 5 fence, 6 code, 7 fence, 8 "Outro"
    assert.is_nil(bands[4])
    assert.are.equal("DifferCode", bands[5])
    assert.are.equal("DifferCode", bands[6])
    assert.are.equal("DifferCode", bands[7])
    assert.is_nil(bands[8])
  end)

  it("folds one turn per question", function()
    local r = chat.render(conv, {})
    local buf = vim.api.nvim_create_buf(false, true)
    chat._turns[buf] = { [r.turns[1]] = true, [r.turns[2]] = true }
    assert.are.equal(">1", chat.fold_level(buf, 1))
    assert.are.equal("=", chat.fold_level(buf, 2))
    assert.are.equal(">1", chat.fold_level(buf, 11))
    assert.are.equal("0", chat.fold_level(-1, 1)) -- unknown buffer
  end)

  it("describes a closed fold with its question and size", function()
    local lines = { "󰌢  a.lua:1", "why is this here?", "", "󰚩", "because" }
    local t = chat.fold_text(1, 5, function(l)
      return lines[l]
    end)
    assert.are.equal("▸ 󰌢  a.lua:1  why is this here?  (5 lines)", t)
    local long = chat.fold_text(1, 2, function(l)
      return l == 1 and "󰌢" or string.rep("x", 100)
    end)
    assert.is_truthy(long:find("…", 1, true))
  end)

  it("finds the next / previous turn", function()
    assert.are.equal(8, chat.find_turn({ 1, 8 }, 1, 1))
    assert.is_nil(chat.find_turn({ 1, 8 }, 8, 1))
    assert.are.equal(1, chat.find_turn({ 1, 8 }, 8, -1))
    assert.is_nil(chat.find_turn({ 1, 8 }, 1, -1))
  end)

  it("lists turn navigation in the empty state", function()
    local text = table.concat(
      chat.render({ entries = {} }, { ask = "a", cancel = "<C-c>", next_turn = "]]", prev_turn = "[[" }).lines,
      "\n"
    )
    assert.is_truthy(text:find("]] [[", 1, true))
    assert.is_truthy(text:find("za", 1, true))
  end)
end)

describe("ui.chat: code under references and clickable locations", function()
  local ref = { file = "a.lua", line = 2, description = "check" }
  local conv = {
    entries = {
      { role = "user", text = "q" },
      {
        role = "ai",
        done = true,
        sig = "S1",
        text = "Look at a.lua:2 and `lib/b.lua:10-12`.\n```lua\nx = other.lua:3\n```",
        references = { ref },
        snips = {
          { first = 1, text = { "local a = 1", "local b = 2", "return a" }, hit_from = 2, hit_to = 2, lang = "lua" },
        },
      },
    },
  }

  it("shows the referenced lines under the reference, with the hit highlighted", function()
    local r = chat.render(conv, {})
    local rows = {}
    for i, l in ipairs(r.lines) do
      rows[l] = i - 1
    end
    assert.is_truthy(rows["  ↪ a.lua:2  check"])
    local hit = rows["    2 │ local b = 2"]
    assert.is_truthy(hit)
    local bands = {}
    for _, b in ipairs(r.bands) do
      bands[b[1]] = b[2]
    end
    assert.are.equal("DifferSnippetHit", bands[hit])
    assert.are.equal("DifferSnippet", bands[hit - 1])
    assert.are.equal("DifferSnippet", bands[hit + 1])
    local gutter
    for _, m in ipairs(r.marks) do
      if m[1] == hit and m[4] == "LineNr" then
        gutter = m
      end
    end
    assert.are.same({ hit, 0, #"    2 │ ", "LineNr" }, gutter)
  end)

  it("highlights snippet code with treesitter when a parser exists", function()
    if not pcall(vim.treesitter.language.add, "lua") then
      return pending("lua parser not available")
    end
    local r = chat.render(conv, {})
    local found
    for _, m in ipairs(r.marks) do
      if m[4]:match("^@keyword") and not found then
        found = m
      end
    end
    assert.is_truthy(found)
    assert.are.equal(#"    1 │ ", found[2]) -- starts right after the gutter
    assert.are.equal(#"    1 │ " + 5, found[3]) -- "local"
  end)

  it("makes path:line in the text clickable, but not inside code blocks", function()
    local r = chat.render(conv, {})
    local texts = {}
    for _, l in ipairs(r.links) do
      if l.ref.file ~= "a.lua" or l.s > 0 then
        texts[#texts + 1] = l
      end
    end
    local files = {}
    for _, l in ipairs(r.links) do
      files[l.ref.file] = true
    end
    assert.is_true(files["a.lua"])
    assert.is_true(files["lib/b.lua"])
    assert.is_nil(files["other.lua"]) -- inside the fenced code block
    local b
    for _, l in ipairs(r.links) do
      if l.ref.file == "lib/b.lua" then
        b = l
      end
    end
    assert.are.same({ 10, 12 }, { b.ref.line, b.ref.end_line })
    assert.are.equal("S1", b.sig) -- carries the signature of the answer
  end)

  it("finds the link under the cursor, or the only link on the line", function()
    local buf = vim.api.nvim_create_buf(false, true)
    local lines = chat.apply(buf, nil, conv, {})
    local text = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    local row, col
    for i, l in ipairs(text) do
      local s = l:find("a.lua:2", 1, true)
      if s and l:find("Look at", 1, true) then
        row, col = i, s - 1
      end
    end
    assert.is_truthy(row)
    local link = chat.link_at(buf, row, col + 2)
    assert.are.equal("a.lua", link.ref.file)
    local far = chat.link_at(buf, row, #text[row] + 5) -- two links on this line: no guess
    assert.is_nil(far)
    -- a reference list line has exactly one link: anywhere on it works
    for i, l in ipairs(text) do
      if l == "  ↪ a.lua:2  check" then
        assert.are.equal(ref, chat.link_at(buf, i, 0).ref)
        assert.are.equal(ref, chat.link_at(buf, i, 15).ref)
      end
    end
    assert.is_truthy(lines)
  end)
end)

describe("ui.chat: tools, tables and file links", function()
  local function render(e, opts, root)
    return chat.render({
      root = root,
      entries = { { role = "user", text = "q" }, vim.tbl_extend("force", { role = "ai", done = true, text = "" }, e) },
    }, nil, opts)
  end

  it("lists what the AI read as a tree, with paths relative to the repository", function()
    local r = render({
      tools = {
        { name = "Read", path = "/repo/src/a/One.cs" },
        { name = "Read", path = "/repo/src/b/Two.cs" },
        { name = "Grep", pattern = "TODO", path = "/repo/src" },
        { name = "Glob", pattern = "**/*.md" },
      },
      text = "done",
    }, nil, "/repo")
    local l = r.lines
    assert.are.same({
      "• Read (2)",
      "  ├─ src/a/One.cs",
      "  └─ src/b/Two.cs",
      "• Search (1)",
      "  └─ TODO in src",
      "• Find (1)",
      "  └─ **/*.md",
      "",
      "done",
    }, { unpack(l, 5, 13) })
    local file, dir
    for _, m in ipairs(r.marks) do
      if m[1] == 5 and m[4] == "DifferToolFile" then
        file = m
      elseif m[1] == 5 and m[4] == "DifferMeta" and m[2] == #"  ├─ " then
        dir = m
      end
    end
    assert.are.same({ 5, #"  ├─ src/a/", #"  ├─ src/a/One.cs", "DifferToolFile" }, file)
    assert.are.same({ 5, #"  ├─ ", #"  ├─ src/a/", "DifferMeta" }, dir)
    local link
    for _, k in ipairs(r.links) do
      if k.row == 5 then
        link = k
      end
    end
    assert.are.same({ file = "src/a/One.cs", line = 1 }, link.ref)
  end)

  it("draws a table that fits as a box, and a list when it does not", function()
    local text = "| Where | Role |\n|---|---|\n| src/Api | The API |\n| db | Data |"
    local boxed = render({ text = text }, { width = 40 })
    local out = { unpack(boxed.lines, 5) }
    assert.are.same({
      "┌─────────┬─────────┐",
      "│ Where   │ Role    │",
      "├─────────┼─────────┤",
      "│ src/Api │ The API │",
      "│ db      │ Data    │",
      "└─────────┴─────────┘",
    }, { unpack(out, 1, 6) })
    local list = render({ text = text }, { width = 20 })
    assert.are.same({ "• src/Api — The API", "• db — Data" }, { unpack(list.lines, 5, 6) })
  end)

  it("pads table cells by display width", function()
    local r = render({ text = "| 名前 | x |\n|--|--|\n| ab | y |" }, { width = 40 })
    assert.are.equal(vim.fn.strdisplaywidth(r.lines[6]), vim.fn.strdisplaywidth(r.lines[7]))
    assert.are.equal(vim.fn.strdisplaywidth(r.lines[6]), vim.fn.strdisplaywidth(r.lines[9]))
  end)

  it("leaves a table inside a code block alone", function()
    local r = render({ text = "```\n| a | b |\n|---|---|\n```" })
    assert.are.equal("| a | b |", r.lines[6])
  end)

  it("links files written without a line: paths, and bare names in backticks", function()
    local r =
      render({ text = "See Docs/architecture.md and `README.md`, not README.md or Node and https://x.com/a.js" })
    local files = {}
    for _, k in ipairs(r.links) do
      files[#files + 1] = k.ref.file .. ":" .. k.ref.line
    end
    assert.are.same({ "Docs/architecture.md:1", "README.md:1" }, files)
  end)
end)

describe("ui.chat: wrapping CJK text", function()
  it("detects Japanese and Chinese text", function()
    assert.is_true(chat.has_cjk({ "plain", "在庫を確保する" }))
    assert.is_true(chat.has_cjk({ "数据库" }))
    assert.is_true(chat.has_cjk({ "「quote」" }))
    assert.is_false(chat.has_cjk({ "plain ascii", "Ünïcödé — ok →" }))
  end)

  it("turns 'linebreak' off for a conversation with CJK text", function()
    local buf = vim.api.nvim_create_buf(false, true)
    vim.cmd("vsplit")
    local win = vim.api.nvim_get_current_win()
    vim.api.nvim_win_set_buf(win, buf)
    vim.wo[win].wrap, vim.wo[win].linebreak = true, true
    chat.apply(
      buf,
      win,
      { entries = { { role = "user", text = "why?" }, { role = "ai", text = "Because.", done = true } } },
      {}
    )
    assert.is_true(vim.wo[win].linebreak)
    chat.apply(buf, win, {
      entries = {
        { role = "user", text = "なぜ？" },
        { role = "ai", text = "在庫を先に確保するため。", done = true },
      },
    }, {})
    assert.is_false(vim.wo[win].linebreak)
    vim.api.nvim_win_close(win, true)
  end)
end)

describe("ui.chat: code is shown as it is", function()
  it("keeps proposed changes out of the Markdown highlighting, so backticks stay visible", function()
    local buf = vim.api.nvim_create_buf(false, true)
    if not pcall(vim.treesitter.start, buf, "markdown") then
      return pending("markdown parser not available")
    end
    local win = vim.api.nvim_open_win(buf, false, { split = "right" })
    vim.wo[win].conceallevel = 2
    local conv = {
      entries = {
        {
          role = "ai",
          done = true,
          text = "Use `x` here",
          references = {},
          edits = {
            { file = "a.ts", old = "go()", new = "fetch(`${API}/refund`)", state = "pending" },
          },
        },
      },
    }
    chat.apply(buf, win, conv, {})
    local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    local function row_of(pat)
      for i, l in ipairs(lines) do
        if l:find(pat, 1, true) then
          return i - 1
        end
      end
    end
    local function concealed(row)
      vim.treesitter.get_parser(buf, "markdown"):parse(true)
      local n = 0
      for col = 0, #lines[row + 1] - 1 do
        local pos = vim.inspect_pos(buf, row, col, { extmarks = false, semantic_tokens = false, syntax = false })
        for _, c in ipairs(pos.treesitter) do
          if c.metadata and c.metadata.conceal then
            n = n + 1
          end
        end
      end
      return n
    end
    local edit_row, text_row = row_of("+ fetch(`${API}/refund`)"), row_of("Use `x` here")
    assert.is_truthy(edit_row)
    assert.are.equal(0, concealed(edit_row)) -- the code of the change: nothing hidden
    assert.is_true(concealed(text_row) > 0) -- the answer's Markdown is still rendered
    vim.api.nvim_win_close(win, true)
  end)
end)
