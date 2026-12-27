local h = require("tests.helpers")
local claude = require("differ.ai.adapters.claude")
local history = require("differ.git.history")

describe("git history tools", function()
  local dir, ctx

  before_each(function()
    dir = h.repo()
    h.write(dir, "a.lua", "one\ntwo\n")
    h.write(dir, ".env", "SECRET=hunter2\n")
    h.git(dir, "add", ".")
    h.git(dir, "commit", "-q", "-m", "first commit")
    h.write(dir, "a.lua", "one\nTWO\n")
    h.git(dir, "commit", "-q", "-am", "shout two")
    ctx = { root = dir, exclude = { ".env" } }
  end)

  it("lists commits, filtered by path, lines and message", function()
    local out, ok = history.call(ctx, "git_log", {})
    assert.is_true(ok)
    assert.is_truthy(out:find("shout two", 1, true))
    assert.is_truthy(out:find("first commit", 1, true))
    out = history.call(ctx, "git_log", { message = "SHOUT" })
    assert.is_nil(out:find("first commit", 1, true))
    out = history.call(ctx, "git_log", { path = "a.lua", line_start = 1 })
    assert.is_nil(out:find("shout two", 1, true))
  end)

  it("shows a commit, blame and an old version of a file", function()
    assert.is_truthy(history.call(ctx, "git_show", { commit = "HEAD" }):find("+TWO", 1, true))
    assert.is_truthy(history.call(ctx, "git_blame", { path = "a.lua", line_start = 2 }):find("TWO", 1, true))
    assert.are.equal("1: one\n2: two", (history.call(ctx, "git_file", { commit = "HEAD~1", path = "a.lua" })))
  end)

  it("never shows excluded files", function()
    local shown = history.call(ctx, "git_show", { commit = "HEAD~1" })
    assert.is_truthy(shown:find("excluded", 1, true))
    assert.is_nil(shown:find("hunter2", 1, true))
    assert.are.equal("No commits found.", (history.call(ctx, "git_log", { text = "hunter2" })))
    for _, path in ipairs({ ".env", "./.env" }) do
      local _, ok = history.call(ctx, "git_file", { commit = "HEAD", path = path })
      assert.is_false(ok)
    end
  end)

  it("refuses paths outside the repository, options in place of commits, and unknown tools", function()
    for _, c in ipairs({
      { "git_blame", { path = "../x" } },
      { "git_blame", { path = "/etc/passwd" } },
      { "git_show", { commit = "--output=x" } },
      { "git_show", { commit = "HEAD:.env" } },
      { "git_push", {} },
    }) do
      local _, ok = history.call(ctx, c[1], c[2])
      assert.is_false(ok)
    end
  end)

  it("answers over MCP when started with the flags given to Claude Code", function()
    local args = claude.build_args({ cmd = "claude", prompt = "P", session_id = "s", resume = false, history = ctx })
    local value = {}
    for i, a in ipairs(args) do
      value[a] = args[i + 1]
    end
    assert.is_truthy(value["--allowedTools"]:find("mcp__differ__git_log", 1, true))
    local server = vim.json.decode(value["--mcp-config"]).mcpServers.differ
    local input = table.concat({
      vim.json.encode({ jsonrpc = "2.0", id = 1, method = "initialize", params = { protocolVersion = "2025-06-18" } }),
      vim.json.encode({ jsonrpc = "2.0", method = "notifications/initialized" }),
      vim.json.encode({ jsonrpc = "2.0", id = 2, method = "tools/list" }),
      vim.json.encode({ jsonrpc = "2.0", id = 3, method = "tools/call", params = { name = "git_log", arguments = {} } }),
    }, "\n") .. "\n"
    local res = vim.system(vim.list_extend({ server.command }, server.args), { text = true, stdin = input }):wait(10000)
    assert.are.equal(0, res.code, res.stderr)
    local replies = vim.tbl_map(vim.json.decode, vim.split(vim.trim(res.stdout), "\n"))
    assert.are.equal(3, #replies)
    assert.are.equal(#history.tools, #replies[2].result.tools)
    assert.is_false(replies[3].result.isError)
    assert.is_truthy(replies[3].result.content[1].text:find("shout two", 1, true))
  end)

  it("accepts the history tools only when they were requested", function()
    assert.is_true((claude.check_tools({ "Read", "mcp__differ__git_log" }, true)))
    assert.is_false((claude.check_tools({ "Read", "mcp__differ__git_log" })))
    assert.is_false((claude.check_tools({ "mcp__other__git_log" }, true)))
  end)
end)
