local diff_ui = require("differ.ui.diff")
local files_ui = require("differ.ui.files")
local gdiff = require("differ.git.diff")

local TEXT = table.concat({
  "diff --git a/svc.py b/svc.py",
  "--- a/svc.py",
  "+++ b/svc.py",
  "@@ -1,3 +1,4 @@ def get(u):",
  " def get(u):",
  "-    return u",
  "+    validate(u)",
  "+    return u",
  " ",
  "@@ -20,2 +21,2 @@",
  " x",
  "-y",
  "+z",
  "",
}, "\n")

local function file()
  local f = gdiff.parse(TEXT)[1]
  f.untracked = false
  return f
end

describe("ui.diff.render", function()
  local r = diff_ui.render(file())

  it("lays out title, blank, hunk headers and gutter + code", function()
    assert.are.equal("svc.py  (M)  +3 -2", r.lines[1])
    assert.are.equal("", r.lines[2])
    assert.are.equal("@@ -1,3 +1,4 @@ def get(u):", r.lines[3])
    assert.are.equal("  1   1 │  def get(u):", r.lines[4])
    assert.are.equal("  2     │-     return u", r.lines[5])
    assert.are.equal("      2 │+     validate(u)", r.lines[6])
    -- code starts right after "<gutter>│<sign> "
    assert.are.equal("def get(u):", r.lines[4]:sub(r.code_col + 1))
    assert.are.equal("  1   1 ", r.lines[4]:sub(1, r.gutter_end - 3))
  end)

  it("records hunk header lines and highlights add/del lines", function()
    assert.are.same({ 3, 9 }, r.hunks)
    local groups = {}
    for _, h in ipairs(r.hl) do
      groups[h[1]] = h[2]
    end
    assert.are.equal("DiffDelete", groups[5])
    assert.are.equal("DiffAdd", groups[6])
    assert.is_nil(groups[4])
  end)

  it("finds next/previous hunk", function()
    assert.are.equal(3, diff_ui.find_hunk(r.hunks, 1, 1))
    assert.are.equal(9, diff_ui.find_hunk(r.hunks, 3, 1))
    assert.is_nil(diff_ui.find_hunk(r.hunks, 9, 1))
    assert.are.equal(3, diff_ui.find_hunk(r.hunks, 9, -1))
    assert.is_nil(diff_ui.find_hunk(r.hunks, 3, -1))
  end)

  it("maps buffer lines to source locations", function()
    assert.are.same({ line = 1 }, diff_ui.source_at(r, 4))
    assert.are.same({ deleted = true, line = 2 }, diff_ui.source_at(r, 5))
    assert.are.same({ line = 2 }, diff_ui.source_at(r, 6))
    assert.are.same({ line = 21 }, diff_ui.source_at(r, 9)) -- hunk header -> new_start
    assert.is_nil(diff_ui.source_at(r, 2))
  end)

  it("renders placeholders for binary, empty and missing files", function()
    local b = diff_ui.render({ path = "i.png", status = "M", binary = true, added = 0, deleted = 0, hunks = {} })
    assert.are.equal("Binary file: no text diff", b.lines[3])
    local e =
      diff_ui.render({ path = "n", old_path = "o", status = "R", binary = false, added = 0, deleted = 0, hunks = {} })
    assert.are.equal("o → n  (R)  +0 -0", e.lines[1])
    assert.are.equal("(no content changes)", e.lines[3])
    assert.are.same({ "No changes" }, diff_ui.render(nil).lines)
  end)
end)

describe("ui.diff word diff", function()
  it("marks only the changed word", function()
    local ra, rb = diff_ui.word_ranges("local x = foo(1)", "local x = bar(1)")
    assert.are.same({ { 10, 13 } }, ra)
    assert.are.same({ { 10, 13 } }, rb)
  end)

  it("merges adjacent changed tokens and handles insertions", function()
    local ra, rb = diff_ui.word_ranges("return u", "return validate(u)")
    assert.is_truthy(ra and rb)
    assert.are.equal(7, rb[1][1])
  end)

  it("skips lines that are mostly different", function()
    assert.is_nil(diff_ui.word_ranges("abc def ghi", "123 456 789"))
  end)

  it("adds DiffText marks for paired del/add lines", function()
    local r = diff_ui.render(gdiff.parse(table.concat({
      "diff --git a/a b/a",
      "--- a/a",
      "+++ b/a",
      "@@ -1 +1 @@",
      "-local x = foo(1)",
      "+local x = bar(1)",
      "",
    }, "\n"))[1])
    diff_ui.word_marks(r)
    assert.are.equal(2, #r.marks)
    assert.are.equal("DiffText", r.marks[1][4])
    assert.are.equal(r.code_col + 10, r.marks[1][2])
  end)
end)

describe("ui.diff syntax marks", function()
  it("adds treesitter marks on code columns (lua)", function()
    if not pcall(vim.treesitter.language.add, "lua") then
      return pending("lua parser not available")
    end
    local r = diff_ui.render(gdiff.parse(table.concat({
      "diff --git a/x.lua b/x.lua",
      "--- a/x.lua",
      "+++ b/x.lua",
      "@@ -1 +1 @@",
      "-local a = 1",
      "+local b = 2",
      "",
    }, "\n"))[1])
    diff_ui.syntax_marks(r, "x.lua")
    local kw = {}
    for _, m in ipairs(r.marks) do
      if m[4]:match("^@keyword") then
        kw[m[1]] = m
      end
    end
    assert.is_truthy(kw[4] and kw[5]) -- "local" highlighted on both the deleted and the added line
    assert.are.equal(r.code_col, kw[4][2])
    assert.are.equal(r.code_col + 5, kw[4][3])
  end)

  it("ignores unknown file types", function()
    local r =
      diff_ui.render(gdiff.parse("diff --git a/x.zzz b/x.zzz\n--- a/x.zzz\n+++ b/x.zzz\n@@ -1 +1 @@\n-a\n+b\n")[1])
    diff_ui.syntax_marks(r, "x.zzz")
    assert.are.equal(0, #r.marks)
  end)
end)

describe("ui.files.render", function()
  local function icon(name)
    return "I", "Icon" .. (name:match("%.(%w+)$") or "")
  end
  local list = {
    { path = "README.md", status = "A", untracked = true, added = 5, deleted = 0, binary = false },
    { path = "src/Shop.Service/ProductRepository.cs", status = "M", added = 12, deleted = 3, binary = false },
    { path = "n/new.lua", old_path = "o/old.lua", status = "R", added = 0, deleted = 0, binary = false },
    { path = "gone.txt", status = "D", added = 0, deleted = 2, binary = false },
  }

  it("shows icon, name and directory, with the status split out for the right edge", function()
    local l, marks, virts = files_ui.render(list, { width = 60, icon = icon })
    assert.are.equal("Changes (4)", l[1])
    assert.are.equal("I README.md", l[3])
    assert.are.equal("I ProductRepository.cs src/Shop.Service/", l[4])
    assert.are.equal("I new.lua n/ ← old.lua", l[5])
    assert.are.equal("I gone.txt", l[6])
    assert.are.same(
      { { 2, "??", "DiagnosticInfo" }, { 3, "M", "Changed" }, { 4, "R", "Changed" }, { 5, "D", "Removed" } },
      virts
    )
    assert.are.same({ 0, 0, 11, "Title" }, marks[1])
    assert.are.same({ 2, 0, 1, "Iconmd" }, marks[2]) -- icon highlight from the provider
    local dir
    for _, m in ipairs(marks) do
      if m[1] == 3 and m[4] == "DifferDir" then
        dir = m
      end
    end
    assert.are.same({ 3, #"I ProductRepository.cs", #l[4], "DifferDir" }, dir)
  end)

  it("works without icons", function()
    local l = files_ui.render({ list[1] }, { width = 40, icon = function() end })
    assert.are.equal("README.md", l[3])
  end)

  it("shortens long directories with an ellipsis and drops them when there is no room", function()
    local l = files_ui.render({ list[2] }, { width = 34, icon = icon })
    assert.are.equal("I ProductRepository.cs src/Sho…", l[3])
    assert.is_true(vim.fn.strdisplaywidth(l[3]) <= 34 - 1 - 2)
    local narrow = files_ui.render({ list[2] }, { width = 26, icon = icon })
    assert.are.equal("I ProductRepository.cs", narrow[3])
    local tiny = files_ui.render({ list[2] }, { width = 16, icon = icon })
    assert.is_true(vim.fn.strdisplaywidth(tiny[3]) <= 16 - 1 - 1)
    assert.is_truthy(tiny[3]:find("…", 1, true))
  end)

  it("truncates by display width (wide characters)", function()
    assert.are.equal("日本…", files_ui.truncate("日本語のファイル", 5))
    assert.are.equal("abc", files_ui.truncate("abc", 5))
    assert.are.equal("…", files_ui.truncate("abc", 1))
    assert.are.equal("", files_ui.truncate("abc", 0))
  end)

  it("maps lines to indexes", function()
    local _, _, _, map = files_ui.render({ list[1], list[2], list[3] }, { width = 60, icon = icon })
    assert.is_nil(files_ui.index_at(map, 1))
    assert.are.equal(1, files_ui.index_at(map, 3))
    assert.are.equal(3, files_ui.index_at(map, 5))
    assert.is_nil(files_ui.index_at(map, 6))
    assert.are.equal(5, files_ui.line_of(map, 3))
    assert.are.same({ 1, 2, 3 }, map.order)
  end)
end)

describe("ui.files.render tree view", function()
  local function icon()
    return "I", "Icon"
  end
  local function dir_icon()
    return "D", "DirIcon"
  end
  -- sorted by path, as git.changes returns them
  local list = {
    { path = "README.md", status = "M", added = 1, deleted = 0, binary = false },
    { path = "lua/differ/git/diff.lua", status = "M", added = 1, deleted = 0, binary = false },
    { path = "lua/differ/ui/files.lua", status = "M", added = 1, deleted = 0, binary = false },
    { path = "lua/differ/ui/tree.lua", status = "A", untracked = true, added = 1, deleted = 0, binary = false },
    { path = "tests/files_spec.lua", status = "D", added = 0, deleted = 1, binary = false },
  }
  local opts = { width = 60, view = "tree", icon = icon, dir_icon = dir_icon }

  it("groups files under their directories, directories first, indented by depth", function()
    local l = files_ui.render(list, opts)
    assert.are.same({
      "Changes (5)",
      "",
      "▾ D lua/differ/", -- lua/ only holds differ/: folded into one line
      "  ▾ D git/",
      "      I diff.lua", -- file icons line up with the directory icons of the same depth
      "  ▾ D ui/",
      "      I files.lua",
      "      I tree.lua",
      "▾ D tests/",
      "    I files_spec.lua",
      "  I README.md",
    }, l)
  end)

  it("maps rows to files and keeps the display order for file motions", function()
    local _, _, virts, map = files_ui.render(list, opts)
    assert.are.same({ 2, 3, 4, 5, 1 }, map.order)
    assert.is_nil(files_ui.index_at(map, 3)) -- a directory line
    assert.are.equal(2, files_ui.index_at(map, 5))
    assert.are.equal(1, files_ui.index_at(map, 11))
    assert.are.equal(11, files_ui.line_of(map, 1))
    assert.are.equal(8, files_ui.line_of(map, 4))
    -- the status stays on the file rows, right-aligned
    assert.are.same({ 4, "M", "Changed" }, virts[1])
    assert.are.same({ 7, "??", "DiagnosticInfo" }, virts[3])
    assert.are.same({ 10, "M", "Changed" }, virts[5])
  end)

  it("highlights directory names and icons after the indent", function()
    local _, marks = files_ui.render(list, opts)
    local by_row = {}
    for _, m in ipairs(marks) do
      by_row[m[1]] = by_row[m[1]] or {}
      table.insert(by_row[m[1]], m)
    end
    local head = #"  ▾ "
    assert.are.same({
      { 3, 2, head, "DifferMeta" }, -- the open / closed marker
      { 3, head, head + 1, "DirIcon" },
      { 3, head + 2, #"  ▾ D git/", "DifferDir" },
    }, by_row[3])
    assert.are.same({ { 4, 6, 7, "Icon" } }, by_row[4]) -- file icon after 6 spaces of indent, no dir tail
  end)

  it("shortens long directory names and works without icons", function()
    local deep =
      { { path = "averyveryverylongdirectoryname/x.lua", status = "M", added = 1, deleted = 0, binary = false } }
    local l = files_ui.render(deep, { width = 20, view = "tree", icon = function() end, dir_icon = function() end })
    assert.are.equal("▾ averyveryverylon…", l[3])
    assert.is_true(vim.fn.strdisplaywidth(l[3]) <= 19)
    assert.are.equal("    x.lua", l[4])
  end)

  it("shows the old name of a renamed file", function()
    local l = files_ui.render(
      { { path = "n/new.lua", old_path = "o/old.lua", status = "R", added = 0, deleted = 0, binary = false } },
      opts
    )
    assert.are.equal("    I new.lua ← old.lua", l[4])
  end)

  it("hides the content of a closed directory and shows how many files it holds", function()
    local o = vim.tbl_extend("force", opts, { collapsed = { ["lua/differ/ui"] = true } })
    local l, _, virts, map = files_ui.render(list, o)
    assert.are.same({
      "Changes (5)",
      "",
      "▾ D lua/differ/",
      "  ▾ D git/",
      "      I diff.lua",
      "  ▸ D ui/",
      "▾ D tests/",
      "    I files_spec.lua",
      "  I README.md",
    }, l)
    assert.are.same({ 2, 5, 1 }, map.order) -- ]f / [f skip the hidden files
    assert.are.equal("lua/differ/ui", map.hidden[3])
    assert.are.equal("lua/differ/ui", map.hidden[4])
    assert.are.equal(6, files_ui.line_of(map, 3)) -- a hidden file points at its closed directory
    assert.is_nil(files_ui.index_at(map, 6))
    assert.are.equal("lua/differ/ui", files_ui.dir_at(map, 6))
    assert.are.equal("lua/differ", files_ui.dir_at(map, 3))
    assert.are.equal("lua/differ/git", map.parent[2])
    assert.is_nil(map.parent[1]) -- a file at the root
    local count
    for _, v in ipairs(virts) do
      if v[1] == 5 then
        count = v
      end
    end
    assert.are.same({ 5, "(2)", "DifferMeta" }, count)
  end)

  it("a closed directory hides its subdirectories, which keep their own state", function()
    local o = vim.tbl_extend("force", opts, { collapsed = { ["lua/differ"] = true, ["lua/differ/ui"] = true } })
    local l, _, _, map = files_ui.render(list, o)
    assert.are.same(
      { "Changes (5)", "", "▸ D lua/differ/", "▾ D tests/", "    I files_spec.lua", "  I README.md" },
      l
    )
    assert.are.equal("lua/differ", map.hidden[2])
    assert.are.equal("lua/differ", map.hidden[3]) -- the outermost closed directory
    assert.are.equal(3, files_ui.line_of(map, 4))
    assert.is_nil(map.dir_lines["lua/differ/ui"])
    -- every directory is known, shown or not (for "close all")
    assert.are.same({ "lua/differ", "lua/differ/git", "lua/differ/ui", "tests" }, map.all_dirs)
  end)

  it("list view has no directory rows", function()
    local _, _, _, map = files_ui.render(list, { width = 60, icon = icon })
    assert.is_nil(files_ui.dir_at(map, 3))
  end)
end)

describe("ui.layout.widths", function()
  local layout = require("differ.ui.layout")
  local cfg = { ui = { files_width = 32, chat_width = 50 } }

  it("keeps the configured widths on wide terminals", function()
    assert.are.same({ files = 32, chat = 50 }, layout.widths(cfg, 240))
  end)

  it("shrinks the side panes on narrow terminals so the diff keeps room", function()
    local w = layout.widths(cfg, 100)
    assert.are.equal(22, w.files)
    assert.are.equal(34, w.chat)
    assert.is_true(100 - w.files - w.chat >= 40)
  end)

  it("never goes below the minimum widths", function()
    assert.are.same({ files = 20, chat = 30 }, layout.widths(cfg, 60))
  end)
end)
