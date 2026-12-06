local stream = require("differ.ai.stream")

describe("ai.stream splitter", function()
  it("splits NDJSON across arbitrary chunk boundaries and skips junk", function()
    local got = {}
    local sp = stream.new_splitter(function(ev)
      got[#got + 1] = ev
    end)
    sp.feed('{"a":1}\n{"b"')
    sp.feed(':2}\nnot json\n\n{"c":null,"d":[]}')
    assert.are.equal(2, #got)
    sp.finish()
    assert.are.equal(3, #got)
    assert.are.equal(1, got[1].a)
    assert.are.equal(2, got[2].b)
    assert.is_nil(got[3].c) -- null becomes nil, not vim.NIL
  end)
end)

describe("ai.stream message_stream", function()
  local function run(fragments)
    local ms = stream.new_message_stream()
    local out = {}
    for _, f in ipairs(fragments) do
      out[#out + 1] = ms.feed(f)
    end
    return table.concat(out), out
  end

  it("extracts the message value as fragments arrive", function()
    local text, parts = run({ '{"mess', 'age": "Hel', "lo wor", 'ld", "references": []}' })
    assert.are.equal("Hello world", text)
    assert.are.equal("", parts[1])
    assert.are.equal("Hel", parts[2])
  end)

  it("decodes escapes, also when split in the middle", function()
    local text = run({ '{"message":"a\\', 'nb\\"c\\\\d\\u00', "e9 \\ud83d", '\\ude00!"}' })
    assert.are.equal('a\nb"c\\dé 😀!', text)
  end)

  it("does not emit anything after the closing quote", function()
    local text = run({ '{"message":"x"', ', "references":[{"description":"y"}]}' })
    assert.are.equal("x", text)
  end)

  it("works when references come first", function()
    local text = run({ '{"references": [{"file": "a", "line": 1}], "message": "after"}' })
    assert.are.equal("after", text)
  end)

  it("holds back an incomplete UTF-8 sequence", function()
    local ms = stream.new_message_stream()
    local bytes = "é" -- 0xC3 0xA9
    local first = ms.feed('{"message":"a' .. bytes:sub(1, 1))
    assert.are.equal("a", first)
    assert.are.equal("é!", ms.feed(bytes:sub(2) .. '!"}'))
  end)
end)
