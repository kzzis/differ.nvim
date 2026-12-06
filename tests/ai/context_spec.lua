local context = require("differ.review.context")
local diff_ui = require("differ.ui.diff")
local gdiff = require("differ.git.diff")

local TEXT = table.concat({
  "diff --git a/svc.py b/svc.py",
  "--- a/svc.py",
  "+++ b/svc.py",
  "@@ -1,3 +1,4 @@",
  " def get(u):",
  "-    return u",
  "+    validate(u)",
  "+    return u",
  " tail",
  "@@ -20,2 +21,2 @@",
  " x",
  "-y",
  "+z",
  "",
}, "\n")

local function state(path)
  local f = gdiff.parse(TEXT)[1]
  f.path = path or f.path
  f.untracked = false
  return { files = { f }, selected = 1, rendered = diff_ui.render(f) }
end

-- buffer lines: 1 title, 2 blank, 3 hunk1, 4 ctx, 5 del, 6 add, 7 add, 8 tail, 9 hunk2, 10 ctx, 11 del, 12 add
describe("review.context", function()
  it("hunk: the hunk under the cursor", function()
    local c = context.build("hunk", state(), { 6 }, {})
    assert.are.equal("svc.py:1", c.label)
    assert.is_truthy(c.sections[1].text:find("L2 + ", 1, true))
    assert.is_nil(c.sections[1].text:find("O11", 1, true))
    local c2 = context.build("hunk", state(), { 11 }, {})
    assert.are.equal("svc.py:21", c2.label)
    assert.are.equal(21, c2.meta.line)
  end)

  it("hunk: cursor outside a hunk is an error", function()
    local c, err = context.build("hunk", state(), { 1 }, {})
    assert.is_nil(c)
    assert.is_truthy(err:match("cursor inside a hunk"))
  end)

  it("selection: only the selected diff lines, with a line range", function()
    local c = context.build("selection", state(), { 5, 7 }, {})
    assert.are.equal("selection svc.py:2-3", c.label)
    local t = c.sections[1].text
    assert.is_truthy(t:find("O2 - ", 1, true))
    assert.is_truthy(t:find("L3 + ", 1, true))
    assert.is_nil(t:find("L1  ", 1, true)) -- the context line was not selected
  end)

  it("selection across hunks and without diff lines", function()
    local c = context.build("selection", state(), { 7, 11 }, {})
    assert.is_truthy(c.sections[1].text:find("part of hunk starting at new line 21", 1, true))
    local none, err = context.build("selection", state(), { 1, 2 }, {})
    assert.is_nil(none)
    assert.is_truthy(err:match("no diff lines"))
  end)

  it("file and all", function()
    local f = context.build("file", state(), nil, {})
    assert.are.equal("svc.py", f.label)
    assert.is_truthy(f.sections[1].text:find("@@ -20,2 +21,2 @@", 1, true))
    local a = context.build("all", state(), nil, {})
    assert.are.equal("all changes", a.label)
  end)

  it("refuses excluded files, and skips them for 'all'", function()
    local c, err = context.build("file", state(".env"), nil, { ".env" })
    assert.is_nil(c)
    assert.is_truthy(err:match("excluded"))
    local none, err2 = context.build("all", state(".env"), nil, { ".env" })
    assert.is_nil(none)
    assert.is_truthy(err2:match("Nothing to send"))
  end)
end)
