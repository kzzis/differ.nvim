local claude = require("differ.ai.adapters.claude")

local FAKE = vim.fn.fnamemodify("tests/fixtures/fake-claude.sh", ":p")

local function has(list, ...)
  local want = { ... }
  for i = 1, #list - #want + 1 do
    local ok = true
    for j, w in ipairs(want) do
      ok = ok and list[i + j - 1] == w
    end
    if ok then
      return true
    end
  end
  return false
end

--- Send a request through the adapter and collect what the callbacks saw.
local function run(adapter, prompt)
  local r = { chunks = {}, status = {}, tools = {} }
  adapter:send({ prompt = prompt or "Review question", question = "q" }, {
    on_status = function(t)
      r.status[#r.status + 1] = t
    end,
    on_tool = function(t)
      r.tools[#r.tools + 1] = t
    end,
    on_chunk = function(t)
      r.chunks[#r.chunks + 1] = t
    end,
    on_complete = function(resp)
      r.done = resp
    end,
    on_error = function(m)
      r.err = m
    end,
  })
  assert(
    vim.wait(10000, function()
      return r.done or r.err
    end, 10),
    "adapter timed out"
  )
  return r
end

describe("claude adapter: argument builder", function()
  local base = { cmd = "claude", prompt = "P", session_id = "sid", resume = false }

  it("always carries the read-only flags, on first call and on resume", function()
    for _, resume in ipairs({ false, true }) do
      local a = claude.build_args(vim.tbl_extend("force", base, { resume = resume }))
      assert.is_true(has(a, "--tools", "Read,Grep,Glob"))
      assert.is_true(has(a, "--permission-mode", "dontAsk"))
      assert.is_true(vim.tbl_contains(a, "--strict-mcp-config"))
      assert.is_true(vim.tbl_contains(a, "--json-schema"))
      assert.is_true(has(a, resume and "--resume" or "--session-id", "sid"))
      assert.is_false(vim.tbl_contains(a, resume and "--session-id" or "--resume"))
    end
  end)

  it("keeps the prompt as the first positional argument after -p", function()
    local a = claude.build_args(base)
    assert.are.same({ "claude", "-p", "P" }, { a[1], a[2], a[3] })
  end)

  it("adds model and extra args", function()
    local a = claude.build_args(vim.tbl_extend("force", base, { model = "sonnet", extra_args = { "--effort", "low" } }))
    assert.is_true(has(a, "--model", "sonnet"))
    assert.is_true(has(a, "--effort", "low"))
  end)
end)

describe("claude adapter: terminal command", function()
  it("repeats the read-only flags, resumes a started session and is not in print mode", function()
    local a = claude.new({ cmd = "claude", model = "sonnet" })
    local argv, linked = a:terminal_command()
    assert.is_false(linked)
    assert.is_false(vim.tbl_contains(argv, "--resume")) -- no session yet: fresh, unlinked
    a.session_id, a.started = "sid-1", true
    argv, linked = a:terminal_command()
    assert.is_true(linked)
    assert.is_true(has(argv, "--resume", "sid-1"))
    assert.is_true(has(argv, "--model", "sonnet"))
    local fresh = claude.new({ cmd = "claude" }):terminal_command()
    for _, args in ipairs({ argv, fresh }) do
      assert.is_true(has(args, "--tools", "Read,Grep,Glob"))
      assert.is_true(has(args, "--permission-mode", "dontAsk"))
      assert.is_true(vim.tbl_contains(args, "--strict-mcp-config"))
      for _, forbidden in ipairs({ "-p", "--output-format", "--json-schema", "--session-id" }) do
        assert.is_false(vim.tbl_contains(args, forbidden))
      end
    end
  end)
end)

describe("claude adapter: tool check", function()
  it("accepts the read-only set and rejects anything else", function()
    assert.is_true(claude.check_tools({ "Glob", "Grep", "Read", "StructuredOutput" }))
    local ok, bad = claude.check_tools({ "Read", "Bash", "mcp__x__trash" })
    assert.is_false(ok)
    assert.are.equal("Bash, mcp__x__trash", bad)
  end)
end)

describe("claude interactive args that may edit files", function()
  it("keeps asking for permission, drops the read-only tool list and starts with the prompt", function()
    local args = claude.build_interactive_args({
      cmd = "claude",
      write = true,
      prompt = "Fix these",
      model = "m",
      extra_args = { "--x" },
    })
    assert.are.same(
      { "claude", "Fix these", "--permission-mode", "default", "--strict-mcp-config", "--model", "m", "--x" },
      args
    )
    assert.is_false(vim.tbl_contains(args, "--tools"))
    assert.is_false(vim.tbl_contains(args, "dontAsk"))
    assert.is_false(vim.tbl_contains(args, "acceptEdits"))
    assert.is_false(vim.tbl_contains(args, "bypassPermissions"))
  end)

  it("names the session: --session-id for a new one, --resume to continue it", function()
    local new = claude.build_interactive_args({ cmd = "claude", write = true, prompt = "p", session_id = "abc" })
    assert.are.same(
      { "claude", "p", "--session-id", "abc", "--permission-mode", "default", "--strict-mcp-config" },
      new
    )
    local again = claude.build_interactive_args({ cmd = "claude", write = true, session_id = "abc", resume = true })
    assert.are.same({ "claude", "--resume", "abc", "--permission-mode", "default", "--strict-mcp-config" }, again)
    local a = claude.new({ cmd = "claude" })
    local _, linked = a:terminal_command({ write = true, session_id = "abc", resume = true })
    assert.is_true(linked)
    assert.is_truthy(claude.new_session_id():match("^%x%x%x%x%x%x%x%x%-%x%x%x%x%-4%x%x%x%-[89ab]%x%x%x%-%x+$"))
  end)

  it("the read-only interactive args are unchanged", function()
    local args = claude.build_interactive_args({ cmd = "claude", session_id = "abc" })
    assert.are.same({
      "claude",
      "--tools",
      "Read,Grep,Glob",
      "--permission-mode",
      "dontAsk",
      "--strict-mcp-config",
      "--resume",
      "abc",
    }, args)
  end)

  it("terminal_command with write starts a new unlinked session", function()
    local a = claude.new({ cmd = "claude" })
    a.started, a.session_id = true, "abc"
    local argv, linked = a:terminal_command({ write = true, prompt = "p" })
    assert.is_false(linked)
    assert.is_false(vim.tbl_contains(argv, "abc"))
    assert.are.equal("p", argv[2])
    local ro, ro_linked = a:terminal_command()
    assert.is_true(ro_linked)
    assert.is_true(vim.tbl_contains(ro, "--resume"))
  end)
end)

describe("claude adapter with a fake CLI", function()
  after_each(function()
    vim.env.FAKE_SCENARIO = nil
    vim.env.FAKE_ARGS_FILE = nil
  end)

  it("streams the message, reports tools and completes with references", function()
    local r = run(claude.new({ cmd = FAKE }))
    assert.is_nil(r.err)
    assert.are.equal("Hello world\n", table.concat(r.chunks))
    assert.are.same({ "Reading svc.py" }, r.status)
    assert.are.same({ { name = "Read", path = "/repo/svc.py" } }, r.tools)
    assert.are.equal("Hello world\n", r.done.message)
    assert.are.same({ { file = "svc.py", line = 2, side = "new" } }, r.done.references)
    assert.are.equal("fake-session", r.done.session_id)
    assert.are.equal(0.01, r.done.cost_usd)
  end)

  it("starts a session first and resumes it afterwards, repeating the restrictions", function()
    local argfile = vim.fn.tempname()
    vim.env.FAKE_ARGS_FILE = argfile
    local a = claude.new({ cmd = FAKE })
    run(a)
    run(a)
    local lines = vim.fn.readfile(argfile)
    local calls, cur = {}, {}
    for _, l in ipairs(lines) do
      if l == "---" then
        calls[#calls + 1] = cur
        cur = {}
      else
        cur[#cur + 1] = l
      end
    end
    assert.are.equal(2, #calls)
    assert.is_true(vim.tbl_contains(calls[1], "--session-id"))
    assert.is_true(vim.tbl_contains(calls[2], "--resume"))
    for _, c in ipairs(calls) do
      assert.is_true(has(c, "--tools", "Read,Grep,Glob"))
      assert.is_true(vim.tbl_contains(c, "--strict-mcp-config"))
    end
  end)

  it("aborts when the CLI reports unexpected tools", function()
    vim.env.FAKE_SCENARIO = "bad_tools"
    local r = run(claude.new({ cmd = FAKE }))
    assert.is_truthy(r.err:match("unexpected tools %(Bash%)"))
    assert.is_nil(r.done)
  end)

  it("reports an error result", function()
    vim.env.FAKE_SCENARIO = "error_result"
    local r = run(claude.new({ cmd = FAKE }))
    assert.are.equal("Not logged in. Run /login", r.err)
  end)

  it("reports a crash with stderr", function()
    vim.env.FAKE_SCENARIO = "crash"
    local r = run(claude.new({ cmd = FAKE }))
    assert.is_truthy(r.err:match("exited with code 3: boom"))
  end)

  it("reports a missing CLI", function()
    local r = run(claude.new({ cmd = "definitely-not-installed-claude" }))
    assert.is_truthy(r.err:match("was not found"))
  end)

  it("cancels a running request without calling back, and resets the session", function()
    vim.env.FAKE_SCENARIO = "slow"
    local a = claude.new({ cmd = FAKE })
    local called = false
    local h = a:send({ prompt = "p", question = "q" }, {
      on_complete = function()
        called = true
      end,
      on_error = function()
        called = true
      end,
    })
    vim.wait(300) -- let the process start and emit init
    assert.is_true(a.started)
    h.cancel()
    vim.wait(500)
    assert.is_false(called)
    assert.is_false(a.started)
    assert.is_nil(a.session_id)
  end)
end)
