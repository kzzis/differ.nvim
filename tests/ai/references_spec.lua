local references = require("differ.ai.references")

describe("ai.references.extract", function()
  it("finds path:line and path:start-end", function()
    local text = "See src/Catalog/ProductRepository.cs:88 and lib/x.lua:10-20 for details"
    local r = references.extract(text)
    assert.are.equal(2, #r)
    assert.are.equal("src/Catalog/ProductRepository.cs", r[1].file)
    assert.are.equal(88, r[1].line)
    assert.is_nil(r[1].end_line)
    assert.are.equal("lib/x.lua", r[2].file)
    assert.are.same({ 10, 20 }, { r[2].line, r[2].end_line })
    assert.are.equal("src/Catalog/ProductRepository.cs:88", text:sub(r[1].s + 1, r[1].e))
  end)

  it("finds `path (L12)` and `path (L12-L20)`", function()
    local r = references.extract("ProductRepository.cs (L88) and Interfaces.cs (L5-L9)")
    assert.are.equal(2, #r)
    assert.are.same({ "ProductRepository.cs", 88 }, { r[1].file, r[1].line })
    assert.are.same({ "Interfaces.cs", 5, 9 }, { r[2].file, r[2].line, r[2].end_line })
  end)

  it("ignores text that is not a location", function()
    assert.are.same({}, references.extract("version 1.2 at 10:30, see README"))
    assert.are.same({}, references.extract(""))
  end)

  it("ignores a zero line number and a reversed range", function()
    assert.are.same({}, references.extract("a.lua:0"))
    assert.is_nil(references.extract("a.lua:9-3")[1].end_line)
  end)
end)

describe("ai.references.extract with bare files", function()
  it("is off by default", function()
    assert.are.same({}, references.extract("see src/a.lua and `b.lua`"))
  end)

  it("finds paths and backticked names, but not plain names or URLs", function()
    local text = "src/a.lua, `b.lua`, c.lua, https://x.com/d.js, user@e.com/f.js, v1.2 and a/b.unknownext"
    local r = references.extract(text, { bare = true })
    local files = {}
    for _, t in ipairs(r) do
      files[#files + 1] = t.file
      assert.is_nil(t.line)
      assert.are.equal(t.file, text:sub(t.s + 1, t.e))
    end
    assert.are.same({ "src/a.lua", "b.lua" }, files)
  end)

  it("does not duplicate a path:line token", function()
    local r = references.extract("src/a.lua:12 and src/b.lua", { bare = true })
    assert.are.same(
      { { "src/a.lua", 12 }, { "src/b.lua", nil } },
      { { r[1].file, r[1].line }, { r[2].file, r[2].line } }
    )
  end)
end)
