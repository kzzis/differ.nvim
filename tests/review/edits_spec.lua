local h = require("tests.helpers")
local edits = require("differ.review.edits")

local function read(path)
  local f = assert(io.open(path, "rb"))
  local s = f:read("*a")
  f:close()
  return s
end

local function edit(file, old, new)
  return edits.normalize({ { file = file, old_string = old, new_string = new } })[1]
end

describe("proposed edits", function()
  local dir

  before_each(function()
    dir = h.repo()
    h.write(dir, "a.lua", "local x = 1\nreturn x\n")
    h.write(dir, "dup.lua", "x\nx\n")
  end)

  it("keeps only well-formed proposals", function()
    local list = edits.normalize({
      { file = "a.lua", old_string = "1", new_string = "2", description = "bump" },
      { file = "a.lua", old_string = "same", new_string = "same" },
      { file = "", old_string = "a", new_string = "b" },
      { file = "a.lua", old_string = 1, new_string = "b" },
      "junk",
    })
    assert.are.equal(1, #list)
    assert.are.same({ file = "a.lua", old = "1", new = "2", description = "bump", state = "pending" }, list[1])
    assert.are.same({}, edits.normalize(nil))
  end)

  it("replaces the only occurrence and tells where it is", function()
    local ok, err, where = edits.apply(dir, edit("a.lua", "return x", "return x + 1"))
    assert.is_true(ok, err)
    assert.are.equal("local x = 1\nreturn x + 1\n", read(dir .. "/a.lua"))
    assert.are.equal("a.lua", where.rel)
    assert.are.equal(2, where.line)
  end)

  it("finds the line before applying", function()
    assert.are.equal(2, edits.locate(dir, edit("a.lua", "return x", "y")))
    assert.is_nil(edits.locate(dir, edit("a.lua", "missing", "y")))
    assert.is_nil(edits.locate(dir, edit("dup.lua", "x", "y")))
  end)

  it("refuses text that is missing or occurs more than once", function()
    local ok, err = edits.apply(dir, edit("a.lua", "nope", "y"))
    assert.is_false(ok)
    assert.is_truthy(err:find("no longer in a.lua", 1, true))
    ok, err = edits.apply(dir, edit("dup.lua", "x", "y"))
    assert.is_false(ok)
    assert.is_truthy(err:find("occurs 2 times", 1, true))
    assert.are.equal("x\nx\n", read(dir .. "/dup.lua"))
  end)

  it("applies LF proposals to a CRLF file", function()
    h.write(dir, "w.lua", "a\r\nb\r\nc\r\n")
    local ok, err = edits.apply(dir, edit("w.lua", "a\nb", "a\nB\nb"))
    assert.is_true(ok, err)
    assert.are.equal("a\r\nB\r\nb\r\nc\r\n", read(dir .. "/w.lua"))
  end)

  it("creates a new file, but never overwrites one", function()
    local ok, err, where = edits.apply(dir, edit("src/new.lua", "", "return 1\n"))
    assert.is_true(ok, err)
    assert.are.equal("return 1\n", read(dir .. "/src/new.lua"))
    assert.are.equal("src/new.lua", where.rel)
    ok, err = edits.apply(dir, edit("a.lua", "", "boom"))
    assert.is_false(ok)
    assert.is_truthy(err:find("already exists", 1, true))
  end)

  it("refuses paths outside the repository, inside .git and excluded files", function()
    local outside = vim.fn.resolve(vim.fn.tempname())
    vim.fn.mkdir(outside, "p")
    h.write(outside, "o.lua", "secret\n")
    for _, file in ipairs({ "../" .. vim.fs.basename(outside) .. "/o.lua", outside .. "/o.lua" }) do
      local ok = edits.apply(dir, edit(file, "secret", "x"))
      assert.is_false(ok)
    end
    assert.is_false((edits.apply(dir, edit("../evil.lua", "", "x"))))
    assert.is_false((edits.apply(dir, edit(outside .. "/evil.lua", "", "x"))))
    assert.is_nil(vim.uv.fs_stat(vim.fs.dirname(dir) .. "/evil.lua"))
    assert.are.equal("secret\n", read(outside .. "/o.lua"))

    local ok, err = edits.apply(dir, edit(".git/hooks/pre-commit", "", "x"))
    assert.is_false(ok)
    assert.is_truthy(err:find(".git", 1, true))
    ok, err = edits.apply(dir, edit(".git/HEAD", "ref", "x"))
    assert.is_false(ok)

    h.write(dir, ".env", "KEY=1\n")
    ok, err = edits.apply(dir, edit(".env", "KEY=1", "KEY=2"), { exclude = { ".env" } })
    assert.is_false(ok)
    assert.is_truthy(err:find("excluded", 1, true))
    assert.are.equal("KEY=1\n", read(dir .. "/.env"))
  end)

  it("does not touch a file with unsaved changes in Neovim, and reloads a saved one", function()
    local buf = vim.fn.bufadd(dir .. "/a.lua")
    vim.fn.bufload(buf)
    vim.api.nvim_buf_set_lines(buf, 0, 1, false, { "local x = 9" })
    local ok, err = edits.apply(dir, edit("a.lua", "return x", "return -x"))
    assert.is_false(ok)
    assert.is_truthy(err:find("unsaved", 1, true))

    vim.api.nvim_buf_call(buf, function()
      vim.cmd("silent! edit!")
    end)
    ok, err = edits.apply(dir, edit("a.lua", "return x", "return -x"))
    assert.is_true(ok, err)
    assert.are.same({ "local x = 1", "return -x" }, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
    vim.api.nvim_buf_delete(buf, { force = true })
  end)

  it("previews removed and added lines", function()
    local p = edits.preview(edit("a.lua", "a\n\tb", "c"))
    assert.are.same({ { "- a", "del" }, { "-   b", "del" }, { "+ c", "add" } }, p)
    local long = edits.preview(edit("n.lua", "", "1\n2\n3\n4\n"), 2)
    assert.are.same({ { "+ 1", "add" }, { "+ 2", "add" }, { "  … 2 more lines", "more" } }, long)
  end)

  it("undoes an applied proposal while the file is as applying left it", function()
    local e = edit("a.lua", "return x", "return x + 1")
    assert.is_true((edits.apply(dir, e)))
    local ok, err = edits.revert(e)
    assert.is_true(ok, err)
    assert.are.equal("local x = 1\nreturn x\n", read(dir .. "/a.lua"))
    assert.is_nil(e.undo)
    ok, err = edits.revert(e)
    assert.is_false(ok)
    assert.are.equal("nothing to undo", err)
  end)

  it("refuses to undo when the file changed after the change was applied", function()
    local e = edit("a.lua", "return x", "return x + 1")
    assert.is_true((edits.apply(dir, e)))
    h.write(dir, "a.lua", "something else\n")
    local ok, err = edits.revert(e)
    assert.is_false(ok)
    assert.is_truthy(err:find("changed after the change was applied", 1, true))
    assert.are.equal("something else\n", read(dir .. "/a.lua"))
  end)

  it("undoing a created file removes it", function()
    local e = edit("new/n.lua", "", "return 1\n")
    assert.is_true((edits.apply(dir, e)))
    assert.is_true((edits.revert(e)))
    assert.is_nil(vim.uv.fs_stat(dir .. "/new/n.lua"))
  end)

  it("finds the file a proposal is about, refusing paths outside the repository", function()
    local t = edits.target(dir, edit("a.lua", "return x", "y"))
    assert.are.equal("a.lua", t.rel)
    t = edits.target(dir, edit("new/n.lua", "", "y"))
    assert.are.equal("new/n.lua", t.rel)
    local none, err = edits.target(dir, edit("../out.lua", "", "y"))
    assert.is_nil(none)
    assert.is_truthy(err:find("refused", 1, true))
    none, err = edits.target(dir, edit("missing.lua", "a", "b"))
    assert.is_nil(none)
    assert.is_truthy(err:find("file not found", 1, true))
  end)

  it("reports what became of the proposals", function()
    assert.is_nil(edits.report({}))
    local r = edits.report({
      { file = "a.lua", state = "applied" },
      { file = "b.lua", state = "failed", error = "gone" },
      { file = "c.lua", state = "undone" },
    })
    assert.is_truthy(r:find("- c.lua: applied, then undone", 1, true))
    assert.is_truthy(r:find("- a.lua: applied", 1, true))
    assert.is_truthy(r:find("- b.lua: could not be applied (gone)", 1, true))
  end)
end)
