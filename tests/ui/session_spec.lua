local h = require("tests.helpers")
local session = require("differ.review.session")
local diff_ui = require("differ.ui.diff")
local config = require("differ.config")

local FAKE = vim.fn.fnamemodify("tests/fixtures/fake-claude.sh", ":p")

local function wait(cond, msg)
  assert(vim.wait(10000, cond, 10), msg or "timeout")
end

local function buf_lines(buf)
  return vim.api.nvim_buf_get_lines(buf, 0, -1, false)
end

describe("review session (headless UI)", function()
  require("differ.commands").register()
  local dir
  local orig_cwd = vim.uv.cwd()

  before_each(function()
    config.setup({})
    dir = h.repo()
    h.write(dir, "a.lua", "1\n2\n3\n4\n5\n6\n7\n8\n9\n10\n11\n12\n13\n14\n15\n")
    h.write(dir, "b.lua", "x\n")
    h.git(dir, "add", ".")
    h.git(dir, "commit", "-q", "-m", "init")
    -- two separate hunks in a.lua, plus an untracked file
    h.write(dir, "a.lua", "ONE\n2\n3\n4\n5\n6\n7\n8\n9\n10\n11\n12\n13\n14\nFIFTEEN\n")
    h.write(dir, "c.lua", "new\n")
    vim.cmd("cd " .. vim.fn.fnameescape(dir))
  end)

  after_each(function()
    session.close()
    vim.cmd("cd " .. vim.fn.fnameescape(orig_cwd))
  end)

  it("opens three panes with the file list and first diff", function()
    session.open()
    wait(function()
      return session.get() ~= nil
    end)
    local S = session.get()
    assert.are.equal(4, #vim.api.nvim_tabpage_list_wins(S.layout.tab)) -- files, diff, chat, question box
    local files = buf_lines(S.layout.bufs.files)
    assert.are.equal("Changes (2)", files[1])
    assert.are.equal("a.lua", files[3])
    assert.are.equal("c.lua", files[4])
    local diff = buf_lines(S.layout.bufs.diff)
    assert.is_truthy(diff[1]:match("^a%.lua"))
    assert.are.equal(2, #S.rendered.hunks)
  end)

  it("shows the status at the right edge of each file row", function()
    session.open()
    wait(function()
      return session.get() ~= nil
    end)
    local S = session.get()
    local ns = require("differ.ui.files").ns
    local marks = vim.api.nvim_buf_get_extmarks(S.layout.bufs.files, ns, 0, -1, { details = true })
    local status = {}
    for _, m in ipairs(marks) do
      local vt = m[4].virt_text
      if vt then
        status[m[2]] = { vt[1][1], m[4].virt_text_pos }
      end
    end
    assert.are.same({ "M", "right_align" }, status[2])
    assert.are.same({ "??", "right_align" }, status[3]) -- c.lua is untracked
  end)

  it("moves between hunks and files", function()
    session.open()
    wait(function()
      return session.get() ~= nil
    end)
    local S = session.get()
    local win = S.layout.wins.diff
    vim.api.nvim_set_current_win(win)
    session.step_hunk(1)
    assert.are.equal(S.rendered.hunks[1], vim.api.nvim_win_get_cursor(win)[1])
    session.step_hunk(1)
    assert.are.equal(S.rendered.hunks[2], vim.api.nvim_win_get_cursor(win)[1])
    session.step_file(1)
    assert.are.equal(2, S.selected)
    assert.is_truthy(buf_lines(S.layout.bufs.diff)[1]:match("^c%.lua"))
    session.step_file(1) -- clamped at the last file
    assert.are.equal(2, S.selected)
  end)

  it("accepts a count for hunk motions", function()
    session.open()
    wait(function()
      return session.get() ~= nil
    end)
    local S = session.get()
    vim.api.nvim_set_current_win(S.layout.wins.diff)
    session.step_hunk(1, 5) -- more than available: lands on the last hunk
    assert.are.equal(S.rendered.hunks[2], vim.api.nvim_win_get_cursor(S.layout.wins.diff)[1])
    session.step_hunk(-1, 1)
    assert.are.equal(S.rendered.hunks[1], vim.api.nvim_win_get_cursor(S.layout.wins.diff)[1])
  end)

  it("previews the diff when the cursor moves in the file list", function()
    session.open()
    wait(function()
      return session.get() ~= nil
    end)
    local S = session.get()
    local win = S.layout.wins.files
    vim.api.nvim_set_current_win(win)
    vim.api.nvim_win_set_cursor(win, { 4, 0 })
    vim.api.nvim_exec_autocmds("CursorMoved", { buffer = S.layout.bufs.files })
    assert.are.equal(2, S.selected)
    assert.is_truthy(buf_lines(S.layout.bufs.diff)[1]:match("^c%.lua"))
    assert.are.equal(win, vim.api.nvim_get_current_win()) -- focus stays in the list
  end)

  it("switches the file list between the list and the tree view", function()
    h.write(dir, "sub/d.lua", "d\n")
    h.git(dir, "add", "sub/d.lua")
    session.open()
    wait(function()
      return session.get() ~= nil
    end)
    local S = session.get()
    local win = S.layout.wins.files
    assert.are.same({ "Changes (3)", "", "a.lua", "c.lua", "d.lua sub/" }, buf_lines(S.layout.bufs.files))

    session.select(2) -- c.lua
    vim.api.nvim_set_current_win(win)
    vim.fn.feedkeys("t", "xt")
    assert.are.same(
      { "Changes (3)", "", "▾ sub/", "    d.lua", "  a.lua", "  c.lua" },
      buf_lines(S.layout.bufs.files)
    )
    assert.are.equal(2, S.selected) -- the selection survives the switch
    assert.are.equal(6, vim.api.nvim_win_get_cursor(win)[1])

    -- ]f / [f follow the order on screen
    session.step_file(-1)
    assert.are.equal(1, S.selected) -- a.lua
    session.step_file(-1)
    assert.are.equal(3, S.selected) -- sub/d.lua comes first in the tree
    assert.are.equal(4, vim.api.nvim_win_get_cursor(win)[1])
    session.step_file(-1) -- clamped at the first file on screen
    assert.are.equal(3, S.selected)

    -- a directory line is not a file
    vim.api.nvim_win_set_cursor(win, { 3, 0 })
    vim.api.nvim_exec_autocmds("CursorMoved", { buffer = S.layout.bufs.files })
    assert.are.equal(3, S.selected)

    -- the view is kept for the next :Differ
    session.close()
    session.open()
    wait(function()
      return session.get() ~= nil
    end)
    S = session.get()
    assert.are.equal("▾ sub/", buf_lines(S.layout.bufs.files)[3])
    assert.are.equal(3, S.selected) -- the first file on screen
    session.files_view("list")
    assert.are.equal("a.lua", buf_lines(S.layout.bufs.files)[3])
    assert.are.equal(3, S.selected)
    assert.are.equal(5, vim.api.nvim_win_get_cursor(S.layout.wins.files)[1])
  end)

  it("opens and closes directories of the tree view", function()
    h.write(dir, "sub/d.lua", "d\n")
    h.write(dir, "sub/e.lua", "e\n")
    h.git(dir, "add", "sub")
    session.open()
    wait(function()
      return session.get() ~= nil
    end)
    local S = session.get()
    local win = S.layout.wins.files
    local function lines()
      return buf_lines(S.layout.bufs.files)
    end
    session.files_view("tree")
    assert.are.same({ "Changes (4)", "", "▾ sub/", "    d.lua", "    e.lua", "  a.lua", "  c.lua" }, lines())

    -- za on a file closes its directory; the cursor goes to the directory row and the diff stays
    vim.api.nvim_set_current_win(win)
    session.select(3) -- sub/d.lua
    vim.fn.feedkeys("za", "xt")
    assert.are.same({ "Changes (4)", "", "▸ sub/", "  a.lua", "  c.lua" }, lines())
    assert.are.equal(3, vim.api.nvim_win_get_cursor(win)[1])
    assert.are.equal(3, S.selected)
    assert.is_truthy(buf_lines(S.layout.bufs.diff)[1]:match("^sub/d%.lua"))

    -- ]f / [f skip what is hidden, starting from the closed directory
    session.step_file(1)
    assert.are.equal(1, S.selected) -- a.lua
    session.step_file(-1)
    assert.are.equal(1, S.selected) -- the first file on screen

    -- <CR> on the directory row opens it again
    vim.api.nvim_win_set_cursor(win, { 3, 0 })
    vim.fn.feedkeys(vim.keycode("<CR>"), "xt")
    assert.are.equal("    d.lua", lines()[4])
    assert.are.equal(3, vim.api.nvim_win_get_cursor(win)[1])

    -- zM closes all, zR opens all
    vim.fn.feedkeys("zM", "xt")
    assert.are.equal(5, #lines())
    vim.fn.feedkeys("zR", "xt")
    assert.are.equal(7, #lines())

    -- selecting a hidden file (a reference, for example) opens its directory
    vim.fn.feedkeys("zM", "xt")
    session.select(4) -- sub/e.lua
    assert.are.equal("▾ sub/", lines()[3])
    assert.are.equal(5, vim.api.nvim_win_get_cursor(win)[1])

    -- the closed directories are kept for the next :Differ of the repository
    session.toggle_dir("sub", false)
    session.close()
    session.open()
    wait(function()
      return session.get() ~= nil
    end)
    S = session.get()
    assert.are.equal("▸ sub/", lines()[3])
    assert.are.equal(1, S.selected) -- the first file on screen: a.lua
    session.files_view("list")
  end)

  it("does nothing to directories in the list view", function()
    session.open()
    wait(function()
      return session.get() ~= nil
    end)
    local S = session.get()
    local before = buf_lines(S.layout.bufs.files)
    session.toggle_dir()
    session.toggle_all_dirs(false)
    assert.are.same(before, buf_lines(S.layout.bufs.files))
  end)

  it("refreshes by itself when a file changes on disk", function()
    session.open()
    wait(function()
      return session.get() ~= nil
    end)
    local S = session.get()
    assert.are.equal(2, #S.files)
    h.write(dir, "b.lua", "changed outside\n")
    wait(function()
      return #S.files == 3
    end, "auto refresh did not happen")
  end)

  it("does not redraw when nothing changed", function()
    session.open()
    wait(function()
      return session.get() ~= nil
    end)
    local S = session.get()
    local before = S.rendered
    session.refresh()
    vim.wait(800, function()
      return false
    end)
    assert.are.equal(before, S.rendered)
  end)

  it("refresh keeps the selected file and picks up new changes", function()
    session.open()
    wait(function()
      return session.get() ~= nil
    end)
    local S = session.get()
    session.select(2) -- c.lua
    h.write(dir, "b.lua", "changed\n") -- appears before c.lua alphabetically
    session.refresh()
    wait(function()
      return #S.files == 3
    end)
    assert.are.equal("c.lua", S.files[S.selected].path)
    assert.are.equal("Changes (3)", buf_lines(S.layout.bufs.files)[1])
  end)

  it("toggles the file list pane and shows the selection again", function()
    session.open()
    wait(function()
      return session.get() ~= nil
    end)
    local S = session.get()
    session.select(2)
    session.toggle_files()
    assert.is_nil(S.layout.wins.files)
    assert.are.equal(3, #vim.api.nvim_tabpage_list_wins(S.layout.tab))
    session.toggle_files()
    assert.is_truthy(S.layout.wins.files)
    assert.are.equal(4, #vim.api.nvim_tabpage_list_wins(S.layout.tab))
    assert.are.equal("Changes (2)", vim.api.nvim_buf_get_lines(S.layout.bufs.files, 0, 1, false)[1])
    assert.are.equal(4, vim.api.nvim_win_get_cursor(S.layout.wins.files)[1]) -- second file
    -- the file list is the leftmost pane again
    assert.is_true(
      vim.api.nvim_win_get_position(S.layout.wins.files)[2] < vim.api.nvim_win_get_position(S.layout.wins.diff)[2]
    )
    session.toggle_files()
    session.step_file(1) -- still works while the list is hidden
    session.close()
    assert.is_nil(session.get())
  end)

  it("toggles the chat pane and closes cleanly", function()
    session.open()
    wait(function()
      return session.get() ~= nil
    end)
    local S = session.get()
    session.toggle_chat()
    assert.are.equal(2, #vim.api.nvim_tabpage_list_wins(S.layout.tab)) -- chat and its question box are hidden together
    session.toggle_chat()
    assert.are.equal(4, #vim.api.nvim_tabpage_list_wins(S.layout.tab))
    session.close()
    assert.is_nil(session.get())
  end)

  describe("asking the AI", function()
    local function open_with(ai)
      config.setup({ ai = ai })
      session.open()
      wait(function()
        return session.get() ~= nil
      end)
      return session.get()
    end
    local function open_mock()
      return open_with({ provider = "mock" })
    end
    local function capture_notify(fn)
      local msgs, orig = {}, vim.notify
      vim.notify = function(m)
        msgs[#msgs + 1] = m
      end
      local ok, err = pcall(fn)
      vim.notify = orig
      assert(ok, err)
      return msgs
    end
    local function idle(S, entries)
      wait(function()
        return not S.conv.busy and #S.conv.entries == entries
      end)
    end

    it("`a` chooses the target and moves into the question box", function()
      local S = open_mock()
      vim.api.nvim_set_current_win(S.layout.wins.diff)
      vim.api.nvim_win_set_cursor(S.layout.wins.diff, { S.rendered.hunks[1] + 1, 0 })
      session.ask("hunk")
      assert.are.equal(S.layout.wins.input, vim.api.nvim_get_current_win())
      assert.are.equal("a.lua:1", S.pending.label)
      local bar = vim.wo[S.layout.wins.input].winbar
      assert.is_truthy(bar:find("about a.lua:1", 1, true))
      assert.is_truthy(bar:find("<CR> send", 1, true))
      assert.are.equal(0, #S.conv.entries) -- nothing is sent until the question is submitted
    end)

    it("answers a question about the current hunk in the chat pane", function()
      local S = open_mock()
      vim.api.nvim_set_current_win(S.layout.wins.diff)
      vim.api.nvim_win_set_cursor(S.layout.wins.diff, { S.rendered.hunks[1] + 1, 0 })
      session.ask("hunk")
      vim.api.nvim_buf_set_lines(S.layout.bufs.input, 0, -1, false, { "why this change?" })
      session.submit_input()
      idle(S, 2)
      local chat = table.concat(buf_lines(S.layout.bufs.chat), "\n")
      assert.is_truthy(chat:find("󰌢  a.lua:1", 1, true))
      assert.is_truthy(chat:find("Mock answer to: why this change?", 1, true))
      assert.is_truthy(chat:find("↪ a.lua:1  mock reference", 1, true))
      assert.are.same({ "" }, buf_lines(S.layout.bufs.input)) -- the box is cleared
      assert.is_nil(S.pending)
      local sent = S.conv.adapter.requests[1].prompt
      assert.is_truthy(sent:find("<untrusted-diff>", 1, true))
      assert.is_truthy(sent:find("L1 + ONE", 1, true))
    end)

    it("multi-line questions keep their line breaks", function()
      local S = open_mock()
      session.ask("file")
      vim.api.nvim_buf_set_lines(S.layout.bufs.input, 0, -1, false, { "line one", "line two" })
      session.submit_input()
      idle(S, 2)
      assert.are.equal("line one\nline two", S.conv.entries[1].text)
    end)

    it("sends follow-ups without new context, and a new target gets its own context", function()
      local S = open_mock()
      session.ask("file")
      assert.is_true(session.submit("first"))
      idle(S, 2)
      session.ask_followup()
      assert.are.equal(S.layout.wins.input, vim.api.nvim_get_current_win())
      assert.is_truthy(vim.wo[S.layout.wins.input].winbar:find("follow-up", 1, true))
      assert.is_true(session.submit("and then?"))
      idle(S, 4)
      local followup = S.conv.adapter.requests[2].prompt
      assert.are.equal("Follow-up question: and then?", followup:match("^[^\n]+"))
      assert.is_nil(followup:find("<untrusted-", 1, true))
      session.ask("file") -- same session, but a new piece of the diff
      assert.is_true(session.submit("what about this file?"))
      idle(S, 6)
      assert.is_truthy(S.conv.adapter.requests[3].prompt:find("<untrusted-diff>", 1, true))
    end)

    it("explains how to start when there is no target yet (ai.history off), and ignores empty input", function()
      local S = open_with({ provider = "mock", history = false })
      local msgs = capture_notify(function()
        assert.is_false(session.submit("hello"))
      end)
      assert.is_truthy(msgs[1]:find("Choose what to ask about first", 1, true))
      assert.is_false(session.submit("   "))
      assert.are.equal(0, #S.conv.entries)
    end)

    it("asks about the repository and its history when there is no target yet", function()
      local S = open_mock()
      assert.is_false(session.submit("   "))
      assert.is_true(session.submit("why was a.lua added?"))
      idle(S, 2)
      assert.is_truthy(S.conv.adapter.requests[1].prompt:find("its history", 1, true))
    end)

    it("refuses a second question while the AI is answering", function()
      local S = open_with({ provider = "mock" })
      S.conv.adapter.opts.delay_ms = 50
      session.ask("file")
      assert.is_true(session.submit("first"))
      local msgs = capture_notify(function()
        assert.is_false(session.submit("second"))
      end)
      assert.is_truthy(msgs[1]:find("still answering", 1, true))
      session.cancel()
    end)

    it("shows the chat pane and question box again when asking while they are hidden", function()
      local S = open_mock()
      session.toggle_chat()
      assert.is_nil(S.layout.wins.chat)
      session.ask("file")
      assert.is_truthy(S.layout.wins.chat)
      assert.are.equal(S.layout.wins.input, vim.api.nvim_get_current_win())
    end)

    it("jumps between turns in the chat pane", function()
      local S = open_mock()
      session.ask("file")
      session.submit("one")
      idle(S, 2)
      session.ask("file")
      session.submit("two")
      idle(S, 4)
      local turns = vim.b[S.layout.bufs.chat].differ_turns
      assert.are.equal(2, #turns)
      vim.api.nvim_set_current_win(S.layout.wins.chat)
      vim.api.nvim_win_set_cursor(S.layout.wins.chat, { 1, 0 })
      session.step_turn(1)
      assert.are.equal(turns[2], vim.api.nvim_win_get_cursor(S.layout.wins.chat)[1])
      session.step_turn(-1)
      assert.are.equal(turns[1], vim.api.nvim_win_get_cursor(S.layout.wins.chat)[1])
    end)

    it("has no terminal UI for the mock provider", function()
      local S = open_mock()
      local msgs = capture_notify(session.terminal)
      assert.is_truthy(msgs[1]:find("no terminal UI", 1, true))
      assert.is_nil(S.term)
    end)

    it("refuses to open the terminal view while the AI is answering", function()
      vim.env.FAKE_SCENARIO = "slow"
      local S = open_with({ provider = "claude", claude = { cmd = FAKE } })
      session.ask("file")
      assert.is_true(session.submit("q"))
      assert.is_true(S.conv.busy)
      local msgs = capture_notify(session.terminal)
      vim.env.FAKE_SCENARIO = nil
      assert.is_truthy(msgs[1]:find("still answering", 1, true))
      assert.is_nil(S.term)
      session.cancel()
    end)

    it("hands the chat pane back when the terminal cannot start", function()
      local S = open_with({ provider = "claude", claude = { cmd = FAKE } })
      local orig_job = vim.fn.jobstart
      rawset(vim.fn, "jobstart", function()
        error("E903: Process failed to start")
      end)
      local msgs = capture_notify(session.terminal)
      rawset(vim.fn, "jobstart", orig_job)
      assert.is_truthy(msgs[#msgs]:find("Could not start", 1, true))
      assert.is_nil(S.term)
      assert.are.equal(S.layout.bufs.chat, vim.api.nvim_win_get_buf(S.layout.wins.chat))
      assert.is_truthy(S.layout.wins.input) -- the question box is back
    end)

    it("continues the session in the terminal view and hands the chat pane back", function()
      -- needs a pseudo-terminal; some sandboxes forbid creating one
      local pty_ok = pcall(function()
        vim.fn.jobstop(vim.fn.jobstart({ "true" }, { term = true }))
      end)
      if not pty_ok then
        return pending("no pseudo-terminal available in this environment")
      end
      local argfile = vim.fn.tempname()
      vim.env.FAKE_ARGS_FILE = argfile
      local S = open_with({ provider = "claude", claude = { cmd = FAKE } })
      session.ask("file")
      session.submit("first")
      idle(S, 2)
      local width = vim.api.nvim_win_get_width(S.layout.wins.chat)
      session.terminal()
      assert.is_truthy(S.term)
      assert.is_nil(S.layout.wins.input) -- the TUI has its own input
      wait(function()
        return S.term == nil
      end)
      vim.env.FAKE_ARGS_FILE = nil
      assert.are.equal(S.layout.bufs.chat, vim.api.nvim_win_get_buf(S.layout.wins.chat))
      assert.are.equal(width, vim.api.nvim_win_get_width(S.layout.wins.chat))
      assert.is_truthy(S.layout.wins.input)
      local calls = vim.split(table.concat(vim.fn.readfile(argfile), "\n"), "---\n", { plain = true, trimempty = true })
      local last = calls[#calls]
      assert.is_truthy(last:find("--resume\nfake-session", 1, true))
      assert.is_truthy(last:find("--tools\nRead,Grep,Glob", 1, true))
      assert.is_nil(last:find("--output-format", 1, true))
    end)

    it("refuses to ask outside a hunk", function()
      local S = open_mock()
      vim.api.nvim_win_set_cursor(S.layout.wins.diff, { 1, 0 })
      local msgs = capture_notify(function()
        session.ask("hunk")
      end)
      assert.is_truthy(msgs[1]:find("cursor inside a hunk", 1, true))
      assert.is_nil(S.pending)
    end)
  end)

  describe("showing code in the centre pane", function()
    local function open_ui()
      config.setup({ ai = { provider = "mock" } })
      session.open()
      wait(function()
        return session.get() ~= nil
      end)
      return session.get()
    end
    local function capture_notify(fn)
      local msgs, orig = {}, vim.notify
      vim.notify = function(m)
        msgs[#msgs + 1] = m
      end
      local ok, err = pcall(fn)
      vim.notify = orig
      assert(ok, err)
      return msgs
    end
    local function centre(S)
      return vim.api.nvim_win_get_buf(S.layout.wins.diff)
    end
    local function shows_diff(S)
      return centre(S) == S.layout.bufs.diff
    end

    it("shows a referenced file at the line, then returns to the diff", function()
      local S = open_ui()
      local before = vim.wo[S.layout.wins.diff].number
      session.show_source({ file = "a.lua", line = 5 })
      assert.is_false(shows_diff(S))
      assert.is_truthy(vim.api.nvim_buf_get_name(centre(S)):match("a%.lua$"))
      assert.are.equal(5, vim.api.nvim_win_get_cursor(S.layout.wins.diff)[1])
      assert.is_true(vim.wo[S.layout.wins.diff].number)
      assert.is_truthy(vim.wo[S.layout.wins.diff].winbar:find("back to the diff", 1, true))
      assert.are.equal(1, vim.fn.maparg("<BS>", "n", false, true).buffer) -- temporary key on the file buffer
      assert.are.equal(S.layout.wins.diff, vim.api.nvim_get_current_win())
      local shown = centre(S)

      session.back()
      assert.is_true(shows_diff(S))
      assert.are.equal(before, vim.wo[S.layout.wins.diff].number)
      assert.is_nil(vim.wo[S.layout.wins.diff].winbar:find("back to the diff", 1, true))
      assert.is_truthy(vim.wo[S.layout.wins.diff].winbar:find("Files", 1, true)) -- the pane toggles stay
      vim.api.nvim_buf_call(shown, function()
        assert.are.equal(0, vim.fn.maparg("<BS>", "n", false, true).buffer or 0) -- key mapping removed again
      end)
    end)

    it("q and the hunk/file keys also leave the shown source", function()
      local S = open_ui()
      session.show_source({ file = "a.lua", line = 7 })
      vim.fn.feedkeys("q", "xt")
      assert.is_true(shows_diff(S))
      session.show_source({ file = "a.lua", line = 7 })
      vim.fn.feedkeys("]c", "xt")
      assert.is_true(shows_diff(S))
      session.show_source({ file = "a.lua", line = 7 })
      vim.fn.feedkeys("]f", "xt")
      assert.is_true(shows_diff(S))
      vim.api.nvim_buf_call(vim.fn.bufnr("a.lua"), function()
        assert.are.equal(0, vim.fn.maparg("q", "n", false, true).buffer or 0)
      end)
    end)

    it("clamps a line number beyond the end of the file", function()
      local S = open_ui()
      session.show_source({ file = "a.lua", line = 9999 })
      assert.are.equal(15, vim.api.nvim_win_get_cursor(S.layout.wins.diff)[1])
    end)

    it("refuses files outside the repository, including through a symlink", function()
      local S = open_ui()
      vim.uv.fs_symlink("/etc/hosts", dir .. "/link.txt")
      for _, file in ipairs({ "../../../etc/hosts", "/etc/hosts", "link.txt" }) do
        local msgs = capture_notify(function()
          session.show_source({ file = file, line = 1 })
        end)
        assert.is_truthy(msgs[1]:find("Refused", 1, true), file)
        assert.is_true(shows_diff(S), file)
      end
    end)

    it("reports files that do not exist", function()
      local S = open_ui()
      local msgs = capture_notify(function()
        session.show_source({ file = "ghost.lua", line = 1 })
      end)
      assert.is_truthy(msgs[1]:find("File not found", 1, true))
      assert.is_true(shows_diff(S))
    end)

    it("finds a file given only by its name, and asks when the name is ambiguous", function()
      local S = open_ui()
      h.write(dir, "sub/only.lua", "o\n")
      session.show_source({ file = "only.lua", line = 1 })
      assert.is_truthy(vim.api.nvim_buf_get_name(centre(S)):match("sub/only%.lua$"))
      session.back()

      h.write(dir, "p/twin.lua", "t1\n")
      h.write(dir, "q/twin.lua", "t2\n")
      local offered
      local orig = vim.ui.select
      vim.ui.select = function(items, _, cb)
        offered = items
        cb(items[2])
      end
      session.show_source({ file = "twin.lua", line = 1 })
      vim.ui.select = orig
      assert.are.same({ "p/twin.lua", "q/twin.lua" }, offered)
      assert.is_truthy(vim.api.nvim_buf_get_name(centre(S)):match("q/twin%.lua$"))
    end)

    it("shows the previous version, read-only, for the old side", function()
      local S = open_ui()
      session.show_source({ file = "a.lua", line = 2, side = "old" })
      local buf = centre(S)
      assert.is_truthy(vim.api.nvim_buf_get_name(buf):find("differ://old/a.lua", 1, true))
      assert.is_false(vim.bo[buf].modifiable)
      assert.are.equal("1", vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1]) -- before the change ("ONE")
      assert.are.equal(2, vim.api.nvim_win_get_cursor(S.layout.wins.diff)[1])
      assert.is_truthy(vim.wo[S.layout.wins.diff].winbar:find("previous version", 1, true))
      session.back()
      assert.is_false(vim.api.nvim_buf_is_valid(buf)) -- the temporary buffer is gone
    end)

    it("Enter on a deleted diff line shows the old version at that line", function()
      local S = open_ui()
      vim.api.nvim_set_current_win(S.layout.wins.diff)
      local lnum
      for l, e in pairs(S.rendered.map) do
        if e.kind == "line" and e.line.type == "del" and e.line.old == 15 then
          lnum = l
        end
      end
      assert.is_truthy(lnum)
      vim.api.nvim_win_set_cursor(S.layout.wins.diff, { lnum, 0 })
      session.open_source()
      assert.are.equal("15", vim.api.nvim_buf_get_lines(centre(S), 14, 15, false)[1])
      assert.are.equal(15, vim.api.nvim_win_get_cursor(S.layout.wins.diff)[1])
    end)

    it("warns when the files changed after the answer, but still shows the code", function()
      local S = open_ui()
      local msgs = capture_notify(function()
        session.show_source({ file = "a.lua", line = 7 }, "an-older-signature")
      end)
      assert.is_truthy(msgs[1]:find("changed since this answer", 1, true))
      assert.is_false(shows_diff(S))
      session.back()
      local quiet = capture_notify(function()
        session.show_source({ file = "a.lua", line = 7 }, S.sig)
      end)
      assert.are.same({}, quiet)
    end)

    it("selecting another file or moving to a hunk returns to the diff", function()
      local S = open_ui()
      session.show_source({ file = "a.lua", line = 7 })
      session.select(2)
      assert.is_true(shows_diff(S))
      session.show_source({ file = "a.lua", line = 7 })
      session.step_hunk(1)
      assert.is_true(shows_diff(S))
    end)

    it("closing the UI while a source is shown leaves no mapping behind", function()
      local S = open_ui()
      session.show_source({ file = "a.lua", line = 7 })
      local buf = centre(S)
      session.close()
      vim.api.nvim_buf_call(buf, function()
        assert.are.equal(0, vim.fn.maparg("<BS>", "n", false, true).buffer or 0)
      end)
    end)

    it("shows the referenced code under the reference in the chat, and opens it with Enter", function()
      local S = open_ui()
      vim.api.nvim_set_current_win(S.layout.wins.diff)
      vim.api.nvim_win_set_cursor(S.layout.wins.diff, { S.rendered.hunks[1] + 1, 0 })
      session.ask("hunk")
      assert.is_true(session.submit("what is this?"))
      wait(function()
        return not S.conv.busy and #S.conv.entries == 2
      end)
      local entry = S.conv.entries[2]
      assert.are.equal(S.sig, entry.sig)
      assert.is_truthy(entry.snips[1])
      local text = buf_lines(S.layout.bufs.chat)
      local ref_row
      for i, l in ipairs(text) do
        if l:find("↪ a.lua:1", 1, true) then
          ref_row = i
        end
      end
      assert.is_truthy(ref_row)
      assert.are.equal("    1 │ ONE", text[ref_row + 1]) -- the code itself is in the chat
      assert.are.equal("    2 │ 2", text[ref_row + 2])

      vim.api.nvim_set_current_win(S.layout.wins.chat)
      vim.api.nvim_win_set_cursor(S.layout.wins.chat, { ref_row + 2, 0 }) -- any line of the snippet works
      session.open_ref()
      -- line 1 is part of the diff: the diff itself moves there (no separate source view)
      assert.is_true(shows_diff(S))
      assert.are.equal(diff_ui.row_for(S.rendered, 1), vim.api.nvim_win_get_cursor(S.layout.wins.diff)[1])
      assert.are.equal(S.layout.wins.diff, vim.api.nvim_get_current_win())
    end)

    it("says so when Enter is pressed where there is no code location", function()
      local S = open_ui()
      vim.api.nvim_set_current_win(S.layout.wins.chat)
      local msgs = capture_notify(session.open_ref)
      assert.is_truthy(msgs[1]:find("No code location", 1, true))
      assert.is_true(shows_diff(S))
    end)
  end)

  describe("mouse and toggle keys", function()
    local function open_ui()
      config.setup({ ai = { provider = "mock" } })
      session.open()
      wait(function()
        return session.get() ~= nil
      end)
      return session.get()
    end
    local function click_at(win, line, col)
      vim.fn.getmousepos = function()
        return { winid = win, line = line, column = (col or 0) + 1 }
      end
    end
    after_each(function()
      vim.fn.getmousepos = nil
      rawset(vim.fn, "getmousepos", nil)
    end)

    it("has default keys that toggle the side panes from every pane", function()
      local S = open_ui()
      for _, buf in ipairs({ S.layout.bufs.files, S.layout.bufs.diff, S.layout.bufs.chat }) do
        vim.api.nvim_buf_call(buf, function()
          assert.is_truthy(vim.fn.maparg("<leader>dl", "n", false, true).callback)
          assert.is_truthy(vim.fn.maparg("<leader>dc", "n", false, true).callback)
        end)
      end
    end)

    it("shows clickable pane toggles in the diff's top bar and keeps them up to date", function()
      local S = open_ui()
      local bar = vim.wo[S.layout.wins.diff].winbar
      assert.is_truthy(bar:find("differ_click_files", 1, true))
      assert.is_truthy(bar:find("differ_click_chat", 1, true))
      assert.is_truthy(bar:find("DifferKey#%s*◧ Files"))
      _G.differ_click_files()
      wait(function()
        return S.layout.wins.files == nil
      end)
      assert.is_truthy(vim.wo[S.layout.wins.diff].winbar:find("DifferMeta#%s*◧ Files"))
      _G.differ_click_chat()
      wait(function()
        return S.layout.wins.chat == nil
      end)
      assert.is_truthy(vim.wo[S.layout.wins.diff].winbar:find("DifferMeta#%s*Chat"))
      _G.differ_click_files()
      wait(function()
        return S.layout.wins.files ~= nil
      end)
    end)

    it("selects a file on click and moves into the diff on double click", function()
      local S = open_ui()
      vim.api.nvim_set_current_win(S.layout.wins.diff)
      click_at(S.layout.wins.files, 4)
      session.click_files(false)
      assert.are.equal(2, S.selected)
      assert.are.equal(S.layout.wins.files, vim.api.nvim_get_current_win())
      click_at(S.layout.wins.files, 3)
      session.click_files(true)
      assert.are.equal(1, S.selected)
      assert.are.equal(S.layout.wins.diff, vim.api.nvim_get_current_win())
      click_at(S.layout.wins.files, 1) -- the title line
      session.click_files(false)
      assert.are.equal(1, S.selected)
    end)

    it("opens the code of a reference when it is clicked in the chat", function()
      local S = open_ui()
      vim.api.nvim_set_current_win(S.layout.wins.diff)
      vim.api.nvim_win_set_cursor(S.layout.wins.diff, { S.rendered.hunks[1] + 1, 0 })
      session.ask("hunk")
      assert.is_true(session.submit("what is this?"))
      wait(function()
        return not S.conv.busy and #S.conv.entries == 2
      end)
      local text = vim.api.nvim_buf_get_lines(S.layout.bufs.chat, 0, -1, false)
      local row
      for i, l in ipairs(text) do
        if l:find("↪ a.lua:1", 1, true) then
          row = i
        end
      end
      assert.is_truthy(row)
      click_at(S.layout.wins.chat, row, 5)
      session.click_chat()
      assert.are.equal(S.layout.bufs.diff, vim.api.nvim_win_get_buf(S.layout.wins.diff))
      assert.are.equal(diff_ui.row_for(S.rendered, 1), vim.api.nvim_win_get_cursor(S.layout.wins.diff)[1])
      -- a click that is not on a location opens nothing
      click_at(S.layout.wins.chat, 1, 0)
      pcall(session.click_chat)
      assert.are.equal(S.layout.bufs.diff, vim.api.nvim_win_get_buf(S.layout.wins.diff))
    end)

    it("keeps the diff's mouse behaviour: no mouse maps there", function()
      local S = open_ui()
      vim.api.nvim_buf_call(S.layout.bufs.diff, function()
        assert.are.equal("", vim.fn.maparg("<LeftMouse>", "n"))
        assert.are.equal("", vim.fn.maparg("<2-LeftMouse>", "n"))
        assert.are.equal("", vim.fn.maparg("<LeftDrag>", "n"))
      end)
    end)

    it("does not treat the end of a drag selection in the chat as a click", function()
      local S = open_ui()
      vim.api.nvim_set_current_win(S.layout.wins.chat)
      session.ask("file")
      assert.is_true(session.submit("q"))
      wait(function()
        return not S.conv.busy and #S.conv.entries == 2
      end)
      local text = vim.api.nvim_buf_get_lines(S.layout.bufs.chat, 0, -1, false)
      local row
      for i, l in ipairs(text) do
        if l:find("↪", 1, true) then
          row = i
        end
      end
      assert.is_truthy(row)
      vim.api.nvim_set_current_win(S.layout.wins.chat)
      vim.api.nvim_win_set_cursor(S.layout.wins.chat, { 1, 0 })
      vim.cmd("normal! v")
      click_at(S.layout.wins.chat, row, 5)
      session.click_chat()
      assert.are.equal(S.layout.bufs.diff, vim.api.nvim_win_get_buf(S.layout.wins.diff))
      vim.cmd("normal! \27")
    end)

    it("the release that ends a double click in the file list does not pull the focus back", function()
      local S = open_ui()
      click_at(S.layout.wins.files, 4)
      session.click_files(true)
      assert.are.equal(S.layout.wins.diff, vim.api.nvim_get_current_win())
      session.click_files(false) -- the LeftRelease of the double click
      assert.are.equal(S.layout.wins.diff, vim.api.nvim_get_current_win())
      session.click_files(false) -- the next real click works again
      assert.are.equal(S.layout.wins.files, vim.api.nvim_get_current_win())
    end)

    it("ignores clicks that land in another window", function()
      local S = open_ui()
      click_at(S.layout.wins.diff, 2)
      session.click_files(false)
      session.click_chat()
      assert.are.equal(1, S.selected)
    end)
  end)

  describe("following references in the diff", function()
    local function open_mock(opts)
      config.setup(vim.tbl_deep_extend("force", { ai = { provider = "mock" } }, opts or {}))
      session.open()
      wait(function()
        return session.get() ~= nil
      end)
      return session.get()
    end

    it("moves the diff to a referenced line that is part of the diff", function()
      local S = open_mock()
      vim.api.nvim_set_current_win(S.layout.wins.files)
      session.show_source({ file = "a.lua", line = 15 }, nil, { focus = false })
      assert.are.equal(diff_ui.row_for(S.rendered, 15), vim.api.nvim_win_get_cursor(S.layout.wins.diff)[1])
      assert.are.equal(S.layout.bufs.diff, vim.api.nvim_win_get_buf(S.layout.wins.diff))
      assert.are.equal(S.layout.wins.files, vim.api.nvim_get_current_win()) -- focus stays
      session.show_source({ file = "a.lua", line = 15 }) -- a click moves the focus
      assert.are.equal(S.layout.wins.diff, vim.api.nvim_get_current_win())
    end)

    it("switches to the file of the reference, and finds removed lines by their old number", function()
      local S = open_mock()
      session.show_source({ file = "c.lua", line = 1 }, nil, { focus = false })
      assert.are.equal(2, S.selected)
      assert.are.equal(diff_ui.row_for(S.rendered, 1), vim.api.nvim_win_get_cursor(S.layout.wins.diff)[1])
      assert.are.equal(4, vim.api.nvim_win_get_cursor(S.layout.wins.files)[1])
      session.show_source({ file = "a.lua", line = 15, side = "old" }, nil, { focus = false })
      assert.are.equal(1, S.selected)
      local row = diff_ui.row_for(S.rendered, 15, "old")
      assert.is_truthy(row)
      assert.are.equal(row, vim.api.nvim_win_get_cursor(S.layout.wins.diff)[1])
      assert.are.equal("del", S.rendered.map[row].line.type)
    end)

    it("shows the file itself when the line is not part of the diff", function()
      local S = open_mock()
      session.show_source({ file = "a.lua", line = 8 }, nil, { focus = false })
      assert.is_truthy(vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(S.layout.wins.diff)):match("a%.lua$"))
      assert.are.equal(8, vim.api.nvim_win_get_cursor(S.layout.wins.diff)[1])
    end)

    it("follows the first reference of an answer without taking the focus", function()
      local S = open_mock()
      S.conv.adapter.opts.response = function()
        return {
          message = "It is written here.",
          references = { { file = "c.lua", line = 1 }, { file = "a.lua", line = 15 } },
        }
      end
      vim.api.nvim_set_current_win(S.layout.wins.diff)
      vim.api.nvim_win_set_cursor(S.layout.wins.diff, { S.rendered.hunks[1] + 1, 0 })
      session.ask("hunk")
      assert.is_true(session.submit("go to where it is written"))
      wait(function()
        return S.selected == 2
      end, "the diff did not follow the answer")
      assert.are.equal(diff_ui.row_for(S.rendered, 1), vim.api.nvim_win_get_cursor(S.layout.wins.diff)[1])
      assert.are_not.equal(S.layout.wins.diff, vim.api.nvim_get_current_win())
    end)

    it("does not follow when review.follow_references is off", function()
      local S = open_mock({ review = { follow_references = false } })
      S.conv.adapter.opts.response = function()
        return { message = "Here.", references = { { file = "c.lua", line = 1 } } }
      end
      vim.api.nvim_win_set_cursor(S.layout.wins.diff, { S.rendered.hunks[1] + 1, 0 })
      session.ask("hunk")
      assert.is_true(session.submit("where?"))
      wait(function()
        return not S.conv.busy and #S.conv.entries == 2
      end)
      vim.wait(100)
      assert.are.equal(1, S.selected)
    end)

    it("ignores a bad reference quietly when following", function()
      local S = open_mock()
      S.conv.adapter.opts.response = function()
        return { message = "Here.", references = { { file = "../../etc/passwd", line = 1 } } }
      end
      vim.api.nvim_win_set_cursor(S.layout.wins.diff, { S.rendered.hunks[1] + 1, 0 })
      session.ask("hunk")
      local msgs, orig = {}, vim.notify
      vim.notify = function(m)
        msgs[#msgs + 1] = m
      end
      assert.is_true(session.submit("where?"))
      wait(function()
        return not S.conv.busy and #S.conv.entries == 2
      end)
      vim.wait(100)
      vim.notify = orig
      assert.are.same({}, msgs)
      assert.are.equal(S.layout.bufs.diff, vim.api.nvim_win_get_buf(S.layout.wins.diff))
    end)
  end)

  describe("changes proposed in the chat", function()
    local function open_with_edits(proposed)
      config.setup({ ai = { provider = "mock" } })
      session.open()
      wait(function()
        return session.get() ~= nil
      end)
      local S = session.get()
      S.conv.adapter.opts.response = function()
        return { message = "Here is the change.", references = {}, edits = proposed }
      end
      vim.api.nvim_win_set_cursor(S.layout.wins.diff, { S.rendered.hunks[1] + 1, 0 })
      session.ask("hunk")
      assert.is_true(session.submit("rename ONE"))
      wait(function()
        return not S.conv.busy and #S.conv.entries == 2
      end)
      return S
    end

    local function cursor_on(S, text)
      for i, l in ipairs(buf_lines(S.layout.bufs.chat)) do
        if l:find(text, 1, true) then
          vim.api.nvim_set_current_win(S.layout.wins.chat)
          vim.api.nvim_win_set_cursor(S.layout.wins.chat, { i, 0 })
          return
        end
      end
      error("not in the chat: " .. text)
    end

    local function file(name)
      return table.concat(vim.fn.readfile(dir .. "/" .. name), "\n")
    end

    it("shows a proposal with its diff and applies it", function()
      local S =
        open_with_edits({ { file = "a.lua", old_string = "ONE\n", new_string = "UNO\n", description = "rename" } })
      local chat = table.concat(buf_lines(S.layout.bufs.chat), "\n")
      assert.is_truthy(
        chat:find("Proposed changes  <CR> show in code · ga apply · gr reject · gA apply all · gu undo", 1, true)
      )
      assert.is_truthy(chat:find("✎ a.lua:1  pending", 1, true))
      assert.is_truthy(chat:find("  - ONE\n  + UNO", 1, true))
      assert.are.equal("ONE", file("a.lua"):sub(1, 3)) -- nothing written yet

      cursor_on(S, "+ UNO")
      session.apply_edit()
      assert.are.equal("UNO", file("a.lua"):sub(1, 3))
      assert.is_truthy(table.concat(buf_lines(S.layout.bufs.chat), "\n"):find("✎ a.lua:1  ✓ applied", 1, true))
      wait(function()
        return table.concat(buf_lines(S.layout.bufs.diff), "\n"):find("UNO", 1, true) ~= nil
      end, "the diff was not refreshed")

      -- the next question tells the AI what became of its proposal
      session.ask_followup()
      assert.is_true(session.submit("thanks"))
      local sent = S.conv.adapter.requests[#S.conv.adapter.requests].prompt
      assert.is_truthy(sent:find("- a.lua: applied", 1, true))
    end)

    it("rejects a proposal without touching the file", function()
      local S = open_with_edits({ { file = "a.lua", old_string = "ONE", new_string = "UNO" } })
      cursor_on(S, "✎ a.lua")
      session.reject_edit()
      assert.is_truthy(table.concat(buf_lines(S.layout.bufs.chat), "\n"):find("✎ a.lua:1  rejected", 1, true))
      assert.is_falsy(table.concat(buf_lines(S.layout.bufs.chat), "\n"):find("+ UNO", 1, true))
      assert.are.equal("ONE", file("a.lua"):sub(1, 3))
    end)

    it("applies all pending changes and shows why one failed", function()
      local S = open_with_edits({
        { file = "a.lua", old_string = "FIFTEEN", new_string = "15" },
        { file = "b.lua", old_string = "not there", new_string = "y" },
        { file = "../outside.lua", old_string = "", new_string = "x" },
        { file = "d/new.lua", old_string = "", new_string = "return 1\n" },
      })
      local msgs, orig = {}, vim.notify
      vim.notify = function(m)
        msgs[#msgs + 1] = m
      end
      session.apply_all_edits()
      vim.notify = orig
      assert.are.equal("[differ] Applied 2 changes; 2 failed (see the chat)", msgs[#msgs])
      assert.is_truthy(file("a.lua"):find("\n15$"))
      assert.are.equal("x", file("b.lua"))
      assert.are.equal("return 1", file("d/new.lua"))
      assert.is_nil(vim.uv.fs_stat(vim.fs.dirname(dir) .. "/outside.lua"))
      local chat = table.concat(buf_lines(S.layout.bufs.chat), "\n")
      assert.is_truthy(chat:find("✎ b.lua  ⚠ failed\n  ⚠ the text to replace is no longer in b.lua", 1, true))
      assert.is_truthy(chat:find("✎ d/new.lua:1 (new file)  ✓ applied", 1, true))
    end)

    it("undoes an applied change from the chat, and it can be applied again", function()
      local S = open_with_edits({ { file = "a.lua", old_string = "ONE\n", new_string = "UNO\n" } })
      cursor_on(S, "✎ a.lua")
      session.apply_edit()
      assert.are.equal("UNO", file("a.lua"):sub(1, 3))
      cursor_on(S, "✎ a.lua")
      session.undo_edit()
      assert.are.equal("ONE", file("a.lua"):sub(1, 3))
      assert.is_truthy(table.concat(buf_lines(S.layout.bufs.chat), "\n"):find("✎ a.lua:1  pending", 1, true))
      cursor_on(S, "✎ a.lua")
      session.apply_edit()
      assert.are.equal("UNO", file("a.lua"):sub(1, 3))
      session.ask_followup()
      assert.is_true(session.submit("ok"))
      local sent = S.conv.adapter.requests[#S.conv.adapter.requests].prompt
      assert.is_truthy(sent:find("- a.lua: applied, then undone", 1, true))
    end)

    it("<CR> on a proposal shows it in the code, beside the chat", function()
      local S = open_with_edits({ { file = "a.lua", old_string = "FIFTEEN", new_string = "15" } })
      cursor_on(S, "✎ a.lua")
      session.open_ref()
      assert.is_not_nil(S.preview)
      local buf = vim.api.nvim_get_current_buf()
      assert.are.equal(dir .. "/a.lua", vim.api.nvim_buf_get_name(buf))
      assert.are.equal(15, vim.api.nvim_win_get_cursor(0)[1])
      assert.are.equal("FIFTEEN", file("a.lua"):match("FIFTEEN")) -- nothing written
      session.preview_end()
      assert.are.same({}, vim.api.nvim_buf_get_extmarks(buf, require("differ.review.preview").ns, 0, -1, {}))
    end)

    it("does nothing on lines without a proposal", function()
      local S = open_with_edits({ { file = "a.lua", old_string = "ONE", new_string = "UNO" } })
      cursor_on(S, "Here is the change.")
      session.apply_edit()
      assert.are.equal("ONE", file("a.lua"):sub(1, 3))
    end)
  end)

  describe("inline notes (explain)", function()
    local function open_mock()
      config.setup({ ai = { provider = "mock" } })
      session.open()
      wait(function()
        return session.get() ~= nil
      end)
      return session.get()
    end
    local function notes(S)
      return vim.api.nvim_buf_get_extmarks(
        S.layout.bufs.diff,
        require("differ.review.explain").ns,
        0,
        -1,
        { details = true }
      )
    end
    local function note_text(mark)
      local out = {}
      for _, vl in ipairs(mark[4].virt_lines) do
        for _, chunk in ipairs(vl) do
          out[#out + 1] = chunk[1]
        end
      end
      return table.concat(out, "\n")
    end
    local function done(S)
      wait(function()
        return next(S.explain.handles) == nil
      end, "explain request did not finish")
    end

    it("shows an explanation under a modified hunk, using its own session", function()
      local S = open_mock()
      vim.api.nvim_win_set_cursor(S.layout.wins.diff, { S.rendered.hunks[1] + 1, 0 })
      session.explain()
      assert.is_truthy(note_text(notes(S)[1]):find("thinking", 1, true))
      done(S)
      local marks = notes(S)
      assert.are.equal(1, #marks)
      assert.is_truthy(note_text(marks[1]):find("Mock answer", 1, true))
      assert.are.equal(S.rendered.hunks[1] - 1, marks[1][2]) -- under the header of hunk 1
      assert.are.equal(0, #S.conv.entries) -- the chat conversation is untouched
      assert.are_not.equal(S.conv.adapter, S.explain.adapter)
      local request = S.explain.adapter.requests[1]
      assert.is_truthy(request.prompt:find("なぜこの実装にした", 1, true))
      assert.is_truthy(request.prompt:find("inference", 1, true))
      assert.is_truthy(request.prompt:find("@@ -1,4 +1,4 @@", 1, true))
      assert.is_nil(request.prompt:find("FIFTEEN", 1, true)) -- only this hunk is sent
    end)

    it("K opens a question box with the default question; gK asks it right away", function()
      local S = open_mock()
      vim.api.nvim_set_current_win(S.layout.wins.diff)
      vim.api.nvim_win_set_cursor(S.layout.wins.diff, { S.rendered.hunks[1] + 1, 0 })
      local shown, orig = nil, vim.ui.input
      vim.ui.input = function(opts, cb)
        shown = opts
        cb("この関数は必要？")
      end
      vim.fn.feedkeys("K", "x")
      vim.ui.input = orig
      assert.are.equal(require("differ.review.explain").DEFAULT_QUESTION, shown.default)
      done(S)
      assert.is_truthy(S.explain.adapter.requests[1].prompt:find("この関数は必要？", 1, true))

      session.explain_clear()
      vim.ui.input = function()
        error("no box expected")
      end
      vim.fn.feedkeys("gK", "x")
      vim.ui.input = orig
      done(S)
      assert.is_truthy(S.explain.adapter.requests[2].prompt:find("なぜこの実装にした", 1, true))
    end)

    it("K asks nothing outside a hunk and cancelling the box sends nothing", function()
      local S = open_mock()
      vim.api.nvim_set_current_win(S.layout.wins.diff)
      local orig, asked = vim.ui.input, false
      vim.ui.input = function(_, cb)
        asked = true
        cb(nil)
      end
      vim.api.nvim_win_set_cursor(S.layout.wins.diff, { 1, 0 })
      local notify, msgs = vim.notify, {}
      vim.notify = function(m)
        msgs[#msgs + 1] = m
      end
      session.explain_ask()
      vim.notify = notify
      assert.is_false(asked)
      assert.is_truthy(msgs[1]:find("inside a hunk", 1, true))
      vim.api.nvim_win_set_cursor(S.layout.wins.diff, { S.rendered.hunks[1] + 1, 0 })
      session.explain_ask() -- the box is cancelled
      vim.ui.input = orig
      assert.is_true(asked)
      assert.are.same({}, S.explain.notes)
      assert.is_nil(S.explain.adapter)
    end)

    it("explains just the selected lines, with the note under the last of them", function()
      local S = open_mock()
      local header = S.rendered.hunks[1]
      vim.api.nvim_set_current_win(S.layout.wins.diff)
      vim.api.nvim_win_set_cursor(S.layout.wins.diff, { header + 1, 0 })
      vim.fn.feedkeys("VjgK", "x") -- two lines, the default question without a box
      done(S)
      local note
      for _, n in pairs(S.explain.notes) do
        note = n
      end
      assert.are.same({ 1, 2 }, { note.first, note.last })
      assert.are.equal(1, #notes(S))
      assert.are.equal(header + 2 - 1, notes(S)[1][2]) -- under the second selected row
      assert.is_truthy(note_text(notes(S)[1]):find("Why these lines", 1, true))
      local prompt = S.explain.adapter.requests[1].prompt
      assert.is_truthy(prompt:find("selected diff lines", 1, true))
      assert.is_truthy(prompt:find("O1 - 1", 1, true))
      assert.is_truthy(prompt:find("L1 + ONE", 1, true))
      assert.is_nil(prompt:find("FIFTEEN", 1, true))
    end)

    it("K on a selection opens the question box with the default question", function()
      local S = open_mock()
      vim.api.nvim_set_current_win(S.layout.wins.diff)
      vim.api.nvim_win_set_cursor(S.layout.wins.diff, { S.rendered.hunks[1] + 1, 0 })
      local shown, orig = nil, vim.ui.input
      vim.ui.input = function(opts, cb)
        shown = opts
        cb("この2行は必要？")
      end
      vim.fn.feedkeys("VjK", "x")
      vim.ui.input = orig
      assert.are.equal(require("differ.review.explain").DEFAULT_QUESTION, shown.default)
      done(S)
      assert.is_truthy(S.explain.adapter.requests[1].prompt:find("この2行は必要？", 1, true))
    end)

    it("a selection without diff lines asks nothing, and :DifferExplain takes a range", function()
      local S = open_mock()
      local msgs, orig_notify = {}, vim.notify
      vim.notify = function(m)
        msgs[#msgs + 1] = m
      end
      session.explain(nil, { 1, 1 }) -- the file title
      session.explain_ask({ 1, 1 })
      vim.notify = orig_notify
      assert.is_truthy(msgs[1]:find("no diff lines", 1, true))
      assert.is_truthy(msgs[2]:find("no diff lines", 1, true))
      assert.are.same({}, S.explain.notes)
      vim.api.nvim_set_current_win(S.layout.wins.diff)
      require("differ.commands").register()
      vim.cmd(S.rendered.hunks[1] + 1 .. "," .. S.rendered.hunks[1] + 2 .. "DifferExplain why these?")
      done(S)
      assert.is_truthy(S.explain.adapter.requests[1].prompt:find("why these?", 1, true))
    end)

    it("keeps a hunk note and a selection note apart, and drops both when the hunk changes", function()
      local S = open_mock()
      local header = S.rendered.hunks[1]
      vim.api.nvim_set_current_win(S.layout.wins.diff)
      vim.api.nvim_win_set_cursor(S.layout.wins.diff, { header + 1, 0 })
      session.explain()
      session.explain(nil, { header + 1, header + 2 })
      done(S)
      assert.are.equal(2, #notes(S))
      h.write(dir, "a.lua", "OTHER\n2\n3\n4\n5\n6\n7\n8\n9\n10\n11\n12\n13\n14\nFIFTEEN\n")
      session.refresh()
      wait(function()
        return next(S.explain.notes) == nil
      end, "the stale notes were not removed")
      assert.are.equal(0, #notes(S))
    end)

    it("a on a hunk with a note starts the chat from that note", function()
      local S = open_mock()
      vim.api.nvim_set_current_win(S.layout.wins.diff)
      vim.api.nvim_win_set_cursor(S.layout.wins.diff, { S.rendered.hunks[1] + 1, 0 })
      session.explain("なぜ大文字？")
      done(S)
      local note_answer = S.explain.notes[next(S.explain.notes)].text

      session.ask("hunk")
      assert.is_truthy(S.pending.note)
      assert.is_truthy(vim.wo[S.layout.wins.input].winbar:find("with the note", 1, true))
      assert.is_true(session.submit("それはテストに影響する？"))
      wait(function()
        return not S.conv.busy and #S.conv.entries == 4
      end)
      local e = S.conv.entries
      assert.are.same({ "user", "ai", "user", "ai" }, { e[1].role, e[2].role, e[3].role, e[4].role })
      assert.are.equal("なぜ大文字？", e[1].text)
      assert.is_truthy(e[1].label:find("· note", 1, true))
      assert.are.equal(note_answer, e[2].text)
      assert.is_true(e[2].done)
      assert.are.equal("それはテストに影響する？", e[3].text)
      local prompt = S.conv.adapter.requests[1].prompt
      assert.is_truthy(prompt:find("Earlier exchange about this code", 1, true))
      assert.is_truthy(prompt:find("Q: なぜ大文字？", 1, true))
      assert.is_truthy(prompt:find("A: " .. note_answer:sub(1, 20), 1, true))
      assert.is_truthy(prompt:find("Question: それはテストに影響する？", 1, true))
      local text = table.concat(vim.api.nvim_buf_get_lines(S.layout.bufs.chat, 0, -1, false), "\n")
      assert.is_truthy(text:find("なぜ大文字？", 1, true)) -- the note is visible in the chat
      -- the second question needs no note again
      session.ask_followup()
      assert.is_true(session.submit("もう一つ"))
      wait(function()
        return not S.conv.busy and #S.conv.entries == 6
      end)
      assert.is_nil(S.conv.adapter.requests[2].prompt:find("Earlier exchange", 1, true))
    end)

    it("a on a selection uses the selection's own note, else the hunk's note, else none", function()
      local S = open_mock()
      local header = S.rendered.hunks[1]
      vim.api.nvim_set_current_win(S.layout.wins.diff)
      vim.api.nvim_win_set_cursor(S.layout.wins.diff, { header + 1, 0 })
      session.explain("hunk question")
      session.explain("selection question", { header + 1, header + 2 })
      done(S)
      session.ask("selection", { header + 1, header + 2 })
      assert.are.equal("selection question", S.pending.note.question)
      session.ask("selection", { header + 2, header + 3 }) -- another range: the hunk's note
      assert.are.equal("hunk question", S.pending.note.question)
      session.explain_clear()
      session.ask("selection", { header + 2, header + 3 })
      assert.is_nil(S.pending.note)
      session.ask("file")
      assert.is_nil(S.pending.note)
    end)

    it("does not carry a note that is still pending or failed", function()
      local S = open_mock()
      S.explain.adapter = require("differ.ai.adapters.mock").new({ fail = "boom", delay_ms = 20 })
      vim.api.nvim_set_current_win(S.layout.wins.diff)
      vim.api.nvim_win_set_cursor(S.layout.wins.diff, { S.rendered.hunks[1] + 1, 0 })
      session.explain()
      session.ask("hunk")
      assert.is_nil(S.pending.note) -- pending
      done(S)
      session.ask("hunk")
      assert.is_nil(S.pending.note) -- failed
    end)

    it("takes a custom question", function()
      local S = open_mock()
      vim.api.nvim_win_set_cursor(S.layout.wins.diff, { S.rendered.hunks[1] + 1, 0 })
      session.explain("何をテストすべき？")
      done(S)
      assert.is_truthy(S.explain.adapter.requests[1].prompt:find("何をテストすべき？", 1, true))
      assert.is_nil(S.explain.adapter.requests[1].prompt:find("なぜこの実装にした", 1, true))
    end)

    it("explains an added file and a removed file", function()
      local S = open_mock()
      session.select(2) -- c.lua: only added lines
      vim.api.nvim_win_set_cursor(S.layout.wins.diff, { S.rendered.hunks[1] + 1, 0 })
      session.explain()
      done(S)
      assert.are.equal(1, #notes(S))
      h.write(dir, "b.lua", "") -- b.lua loses its only line
      session.refresh()
      wait(function()
        return #S.files == 3
      end)
      session.select(2)
      assert.are.equal("b.lua", S.files[2].path)
      vim.api.nvim_win_set_cursor(S.layout.wins.diff, { S.rendered.hunks[1] + 1, 0 })
      session.explain()
      done(S)
      assert.are.equal(1, #notes(S))
      assert.is_truthy(S.explain.adapter.requests[2].prompt:find("O1 - x", 1, true))
    end)

    it("brings the note into view when the hunk header had scrolled away", function()
      local lines = {}
      for i = 1, 80 do
        lines[i] = "line" .. i
      end
      h.write(dir, "long.lua", table.concat(lines, "\n") .. "\n")
      h.git(dir, "add", "long.lua")
      h.git(dir, "commit", "-q", "-m", "long")
      for i = 1, 80 do
        lines[i] = "LINE" .. i -- one very long hunk
      end
      h.write(dir, "long.lua", table.concat(lines, "\n") .. "\n")
      local S = open_mock()
      local idx
      for i, f in ipairs(S.files) do
        if f.path == "long.lua" then
          idx = i
        end
      end
      session.select(idx)
      local win = S.layout.wins.diff
      vim.api.nvim_set_current_win(win)
      vim.api.nvim_win_set_cursor(win, { S.rendered.hunks[1] + 70, 0 })
      vim.cmd("normal! zt")
      assert.is_true(vim.api.nvim_win_call(win, function()
        return vim.fn.line("w0") > S.rendered.hunks[1]
      end))
      session.explain()
      done(S)
      assert.is_true(vim.api.nvim_win_call(win, function()
        return vim.fn.line("w0") <= S.rendered.hunks[1] and S.rendered.hunks[1] <= vim.fn.line("w$")
      end))
    end)

    it("changes neither the files nor git's view of them", function()
      local S = open_mock()
      local before_diff = h.git(dir, "diff", "HEAD")
      local before_status = h.git(dir, "status", "--porcelain")
      local before_file = table.concat(vim.fn.readfile(dir .. "/a.lua"), "\n")
      vim.api.nvim_win_set_cursor(S.layout.wins.diff, { S.rendered.hunks[1] + 1, 0 })
      session.explain()
      done(S)
      session.explain_toggle()
      session.explain_toggle()
      assert.are.equal(before_diff, h.git(dir, "diff", "HEAD"))
      assert.are.equal(before_status, h.git(dir, "status", "--porcelain"))
      assert.are.equal(before_file, table.concat(vim.fn.readfile(dir .. "/a.lua"), "\n"))
      assert.is_false(vim.bo[S.layout.bufs.diff].modifiable)
    end)

    it("toggles and clears the notes", function()
      local S = open_mock()
      vim.api.nvim_win_set_cursor(S.layout.wins.diff, { S.rendered.hunks[1] + 1, 0 })
      session.explain()
      done(S)
      session.explain_toggle()
      assert.are.equal(0, #notes(S))
      session.explain_toggle()
      assert.are.equal(1, #notes(S))
      session.explain_clear()
      assert.are.equal(0, #notes(S))
      assert.are.same({}, S.explain.notes)
    end)

    it("keeps the note on the same hunk when lines above it change, and drops it when the hunk changes", function()
      local S = open_mock()
      vim.api.nvim_win_set_cursor(S.layout.wins.diff, { S.rendered.hunks[2] + 1, 0 })
      session.explain() -- the second hunk of a.lua
      done(S)
      -- 1) the first hunk changes: the note of the second hunk stays on the second hunk
      h.write(dir, "a.lua", "UNO\n2\n3\n4\n5\n6\n7\n8\n9\n10\n11\n12\n13\n14\nFIFTEEN\n")
      session.refresh()
      wait(function()
        return table.concat(S.rendered.lines, "\n"):find("UNO", 1, true) ~= nil
      end, "the reload did not show the new first hunk")
      assert.are.equal(1, #notes(S))
      assert.is_truthy(note_text(notes(S)[1]):find("Mock answer", 1, true))
      -- the note sits under the header of the second hunk
      assert.are.equal(S.rendered.hunks[2] - 1, notes(S)[1][2])
      -- 2) the explained hunk itself changes: its note disappears, nothing lands on another line
      h.write(dir, "a.lua", "UNO\n2\n3\n4\n5\n6\n7\n8\n9\n10\n11\n12\n13\n14\nFIFTEEN!\n")
      session.refresh()
      wait(function()
        return next(S.explain.notes) == nil
      end, "the stale note was not removed")
      assert.are.equal(0, #notes(S))
    end)

    it("drops the note of a hunk that disappears with a reload", function()
      local S = open_mock()
      vim.api.nvim_win_set_cursor(S.layout.wins.diff, { S.rendered.hunks[1] + 1, 0 })
      session.explain()
      done(S)
      h.git(dir, "checkout", "--", "a.lua") -- the changes are undone
      session.refresh()
      wait(function()
        return #S.files == 1
      end)
      assert.are.equal(0, #notes(S))
      assert.are.same({}, S.explain.notes)
    end)

    it("ignores an answer that arrives after the hunk changed", function()
      local S = open_mock()
      S.explain.adapter = require("differ.ai.adapters.mock").new({ delay_ms = 80 })
      vim.api.nvim_win_set_cursor(S.layout.wins.diff, { S.rendered.hunks[1] + 1, 0 })
      session.explain()
      h.write(dir, "a.lua", "OTHER\n2\n3\n4\n5\n6\n7\n8\n9\n10\n11\n12\n13\n14\nFIFTEEN\n")
      session.refresh()
      wait(function()
        return next(S.explain.notes) == nil
      end)
      vim.wait(300)
      assert.are.equal(0, #notes(S))
      assert.are.same({}, S.explain.notes)
    end)

    it("shows an error as a note and refuses a second request for the same hunk", function()
      local S = open_mock()
      S.explain.adapter = require("differ.ai.adapters.mock").new({ fail = "boom", delay_ms = 30 })
      vim.api.nvim_win_set_cursor(S.layout.wins.diff, { S.rendered.hunks[1] + 1, 0 })
      session.explain()
      local msgs, orig = {}, vim.notify
      vim.notify = function(m)
        msgs[#msgs + 1] = m
      end
      session.explain()
      vim.notify = orig
      assert.is_truthy(msgs[1]:find("Already asking", 1, true))
      done(S)
      assert.is_truthy(note_text(notes(S)[1]):find("boom", 1, true))
    end)

    it("refuses to explain outside a hunk and for excluded files", function()
      local S = open_mock()
      local msgs, orig = {}, vim.notify
      vim.notify = function(m)
        msgs[#msgs + 1] = m
      end
      vim.api.nvim_win_set_cursor(S.layout.wins.diff, { 1, 0 }) -- the file title
      session.explain()
      vim.notify = orig
      assert.is_truthy(msgs[1]:find("inside a hunk", 1, true))
      assert.are.equal(0, #notes(S))
    end)

    it("stops running requests when the UI closes", function()
      local S = open_mock()
      S.explain.adapter = require("differ.ai.adapters.mock").new({ delay_ms = 200 })
      vim.api.nvim_win_set_cursor(S.layout.wins.diff, { S.rendered.hunks[1] + 1, 0 })
      session.explain()
      session.close()
      assert.is_nil(session.get())
      vim.wait(300)
    end)
  end)

  describe("review comments and the change request", function()
    local function open_mock(provider_opts)
      config.setup(vim.tbl_deep_extend("force", { ai = { provider = "mock" } }, provider_opts or {}))
      session.open()
      wait(function()
        return session.get() ~= nil
      end)
      return session.get()
    end
    local restore = {}
    local function stub(name, fn)
      local mod = name == "input" and vim.ui or vim.ui
      restore[#restore + 1] = { name, mod[name] }
      mod[name] = fn
    end
    local function answer_inputs(list, seen)
      local n = 0
      stub("input", function(opts, cb)
        n = n + 1
        if seen then
          seen[#seen + 1] = opts
        end
        cb(list[n])
      end)
    end
    --- Pick an entry of vim.ui.select by a pattern on its text; the picks are consumed in order.
    local function answer_selects(patterns, seen)
      local n = 0
      stub("select", function(items, opts, cb)
        n = n + 1
        if seen then
          seen[#seen + 1] = { items = items, opts = opts }
        end
        local fmt = opts.format_item or tostring
        for i, item in ipairs(items) do
          if patterns[n] and fmt(item):find(patterns[n], 1, true) then
            return cb(item, i)
          end
        end
        cb(nil)
      end)
    end
    after_each(function()
      for i = #restore, 1, -1 do
        vim.ui[restore[i][1]] = restore[i][2]
      end
      restore = {}
    end)
    local function marks(S)
      return vim.api.nvim_buf_get_extmarks(
        S.layout.bufs.diff,
        require("differ.review.comments").ns,
        0,
        -1,
        { details = true }
      )
    end
    local function virt_text(S)
      local out = {}
      for _, m in ipairs(marks(S)) do
        for _, vl in ipairs(m[4].virt_lines or {}) do
          for _, chunk in ipairs(vl) do
            out[#out + 1] = chunk[1]
          end
        end
      end
      return table.concat(out, "\n")
    end
    local function goto_row(S, row)
      vim.api.nvim_set_current_win(S.layout.wins.diff)
      vim.api.nvim_win_set_cursor(S.layout.wins.diff, { row, 0 })
    end
    local function capture_notify(fn)
      local msgs, orig = {}, vim.notify
      vim.notify = function(m)
        msgs[#msgs + 1] = m
      end
      local ok, err = pcall(fn)
      vim.notify = orig
      assert(ok, err)
      return msgs
    end

    it("adds a comment on a diff line and shows it under the line", function()
      local S = open_mock()
      -- hunk 1: header, "1 ONE" (-), "+ ONE", then context
      local row = S.rendered.hunks[1] + 2 -- the added "ONE"
      goto_row(S, row)
      answer_inputs({ "Why uppercase?" })
      session.comment()
      assert.are.equal(1, #S.comments)
      assert.are.same({ "add", "ONE" }, { S.comments[1].lines[1].type, S.comments[1].lines[1].text })
      assert.is_truthy(virt_text(S):find("Why uppercase?", 1, true))
      local under
      for _, m in ipairs(marks(S)) do
        if m[4].virt_lines then
          under = m[2]
        end
      end
      assert.are.equal(row - 1, under) -- directly under the commented row
    end)

    it("comments on selected lines with the key, edits with the same key and deletes with an empty text", function()
      local S = open_mock()
      goto_row(S, S.rendered.hunks[1] + 1)
      answer_inputs({ "range comment" })
      vim.fn.feedkeys("Vjc", "x")
      assert.are.equal(1, #S.comments)
      assert.are.equal(2, #S.comments[1].lines)
      assert.is_truthy(virt_text(S):find("2 lines", 1, true))
      -- edit: the box starts with the current text
      local seen = {}
      answer_inputs({ "edited" }, seen)
      goto_row(S, S.rendered.hunks[1] + 2)
      vim.fn.feedkeys("c", "x")
      assert.are.equal("range comment", seen[1].default)
      assert.are.equal("Edit comment: ", seen[1].prompt)
      assert.are.equal("edited", S.comments[1].text)
      assert.are.equal(1, #S.comments)
      -- an empty text deletes
      answer_inputs({ "" })
      vim.fn.feedkeys("c", "x")
      assert.are.equal(0, #S.comments)
      assert.are.equal(0, #marks(S))
    end)

    it("needs a diff line, and a cancelled box adds nothing", function()
      local S = open_mock()
      goto_row(S, 1) -- the file title
      local msgs = capture_notify(function()
        session.comment()
      end)
      assert.is_truthy(msgs[1]:find("diff line", 1, true))
      goto_row(S, S.rendered.hunks[1] + 2)
      answer_inputs({})
      session.comment()
      assert.are.equal(0, #S.comments)
    end)

    it("keeps a range inside one hunk", function()
      local S = open_mock()
      -- from the last line of hunk 1 over the header of hunk 2 into hunk 2
      local last_of_first = S.rendered.hunks[2] - 1
      goto_row(S, last_of_first)
      answer_inputs({ "x" })
      session.comment({ last_of_first, S.rendered.hunks[2] + 2 })
      assert.are.equal(1, #S.comments)
      assert.are.equal(1, #S.comments[1].lines)
    end)

    it("follows its lines after a reload and becomes outdated when they change", function()
      local S = open_mock()
      goto_row(S, S.rendered.hunks[1] + 2)
      answer_inputs({ "keep an eye on this" })
      session.comment()
      -- an unrelated change inside the same hunk: the comment stays on its lines
      h.write(dir, "a.lua", "ONE\nTWO\n3\n4\n5\n6\n7\n8\n9\n10\n11\n12\n13\n14\nFIFTEEN\n")
      session.refresh()
      wait(function()
        return table.concat(S.rendered.lines, "\n"):find("TWO", 1, true) ~= nil
      end)
      assert.is_nil(S.comments[1].outdated)
      assert.is_truthy(virt_text(S):find("keep an eye on this", 1, true))
      -- the commented line itself changes
      h.write(dir, "a.lua", "UNO\nTWO\n3\n4\n5\n6\n7\n8\n9\n10\n11\n12\n13\n14\nFIFTEEN\n")
      session.refresh()
      wait(function()
        return S.comments[1].outdated == true
      end)
      assert.are.equal(0, #marks(S)) -- not drawn on other lines
      assert.are.equal(1, #S.comments) -- but not lost
    end)

    it("sends the comments to the chat as one read-only request", function()
      local S = open_mock()
      goto_row(S, S.rendered.hunks[1] + 2)
      answer_inputs({ "Use a constant here" })
      session.comment()
      local choices = {}
      answer_selects({ "Chat" }, choices)
      session.comment_submit()
      assert.are.equal(4, #choices[1].items) -- chat, Claude Code, copy, save
      wait(function()
        return not S.conv.busy and #S.conv.entries == 2
      end)
      local request = S.conv.adapter.requests[1]
      assert.is_truthy(request.prompt:find("You cannot modify files", 1, true))
      assert.is_truthy(request.prompt:find("Use a constant here", 1, true))
      assert.is_truthy(request.prompt:find("+ONE", 1, true)) -- the quoted line
      assert.is_truthy(S.conv.entries[1].text:find("a.lua:1", 1, true))
      assert.is_truthy(S.layout.wins.chat)
      assert.are.equal(1, #S.comments) -- kept
    end)

    it("does not send to the chat while it is busy", function()
      local S = open_mock()
      goto_row(S, S.rendered.hunks[1] + 2)
      answer_inputs({ "c" })
      session.comment()
      S.conv.busy = true
      answer_selects({ "Chat" })
      local msgs = capture_notify(function()
        session.comment_submit()
      end)
      S.conv.busy = false
      assert.is_truthy(msgs[1]:find("still answering", 1, true))
      assert.are.equal(0, #S.conv.entries)
    end)

    it("copies the comments as Markdown", function()
      local S = open_mock()
      goto_row(S, S.rendered.hunks[1] + 2)
      answer_inputs({ "Please rename" })
      session.comment()
      answer_selects({ "Copy" })
      session.comment_submit()
      local md = vim.fn.getreg('"')
      assert.is_truthy(md:find("## 1. a.lua:1", 1, true))
      assert.is_truthy(md:find("Please rename", 1, true))
      assert.is_truthy(md:find("```diff", 1, true))
    end)

    it("saves the comments to a file", function()
      local S = open_mock()
      goto_row(S, S.rendered.hunks[1] + 2)
      answer_inputs({ "Please rename", vim.fn.tempname() .. "/deep/review.md" })
      session.comment()
      local path
      stub(
        "input",
        (function(orig)
          return function(opts, cb)
            path = opts.default
            orig(opts, cb)
          end
        end)(vim.ui.input)
      )
      answer_selects({ "Save" })
      -- the second input is the path; give our own
      local target = vim.fn.tempname() .. "/deep/review.md"
      vim.ui.input = function(_, cb)
        cb(target)
      end
      session.comment_submit()
      assert.are.equal(1, vim.fn.filereadable(target))
      assert.is_truthy(table.concat(vim.fn.readfile(target), "\n"):find("Please rename", 1, true))
      assert.is_nil(path) -- (the default path was only offered to the replaced stub)
    end)

    it("opens Claude Code with edit rights only after a confirmation, and keeps asking for permission", function()
      local S = open_mock({ ai = { provider = "claude", claude = { cmd = FAKE } } })
      goto_row(S, S.rendered.hunks[1] + 2)
      answer_inputs({ "Extract this into a function" })
      session.comment()
      local started = {}
      local orig = vim.fn.jobstart
      vim.fn.jobstart = function(argv, opts)
        started[#started + 1] = { argv = argv, opts = opts }
        return 1
      end
      -- cancelled: nothing starts
      answer_selects({ "Claude Code", "Cancel" })
      session.comment_submit()
      assert.are.equal(0, #started)
      -- confirmed
      local confirm = {}
      answer_selects({ "Claude Code", "Yes" }, confirm)
      session.comment_submit()
      vim.fn.jobstart = orig
      assert.are.equal(1, #started)
      local argv = started[1].argv
      assert.are.equal(FAKE, argv[1])
      assert.is_truthy(argv[2]:find("Extract this into a function", 1, true))
      assert.is_truthy(argv[2]:find("Please make the changes", 1, true))
      assert.is_true(vim.tbl_contains(argv, "default"))
      assert.is_false(vim.tbl_contains(argv, "--tools"))
      assert.is_false(vim.tbl_contains(argv, "acceptEdits"))
      assert.are.equal(S.root, started[1].opts.cwd)
      assert.is_truthy(confirm[2].opts.prompt:find("edit files", 1, true))
    end)

    describe("the Claude Code edit session", function()
      local started, jobstart_orig
      local function stub_jobstart(result)
        started = {}
        jobstart_orig = vim.fn.jobstart
        vim.fn.jobstart = function(argv, opts)
          started[#started + 1] = { argv = argv, opts = opts }
          return result or 1
        end
      end
      after_each(function()
        if jobstart_orig then
          vim.fn.jobstart = jobstart_orig
          jobstart_orig = nil
        end
      end)
      local function comment_once(S, text)
        goto_row(S, S.rendered.hunks[1] + 2)
        answer_inputs({ text or "Extract this" })
        session.comment()
      end
      local function send_to_claude_code(pick)
        local seen = {}
        answer_selects({ "Claude Code", pick or "Yes" }, seen)
        session.comment_submit()
        return seen
      end
      local function finish(S, code)
        local job = started[#started]
        job.opts.on_exit(1, code or 0, "exit")
        wait(function()
          return S.term == nil
        end, "the Claude Code view did not close")
      end
      local function open_claude()
        return open_mock({ ai = { provider = "claude", claude = { cmd = FAKE } } })
      end

      it("starts a named session and keeps its output after Claude Code exits", function()
        local S = open_claude()
        comment_once(S)
        stub_jobstart()
        send_to_claude_code()
        local argv = started[1].argv
        assert.are.equal("--session-id", argv[3])
        assert.is_truthy(argv[4]:match("^%x+%-%x+%-%x+%-%x+%-%x+$"))
        local buf = S.term.buf
        vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "Claude says hi", "edited a.lua" })
        finish(S, 0)
        assert.is_true(vim.api.nvim_buf_is_valid(buf)) -- the output is kept
        assert.are.equal(buf, S.term_log)
        assert.are.equal(S.layout.bufs.chat, vim.api.nvim_win_get_buf(S.layout.wins.chat))
        assert.is_truthy(S.layout.wins.input) -- the chat is back, with its question box
        assert.is_true(session.has_edit_session())
      end)

      it("shows the kept output on demand and goes back to the chat with q", function()
        local S = open_claude()
        comment_once(S)
        stub_jobstart()
        send_to_claude_code()
        local buf = S.term.buf
        vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "the transcript" })
        finish(S, 0)
        session.terminal_log()
        assert.are.equal(buf, vim.api.nvim_win_get_buf(S.layout.wins.chat))
        assert.is_truthy(vim.wo[S.layout.wins.chat].winbar:find("back to the chat", 1, true))
        assert.is_nil(S.layout.wins.input)
        assert.are.equal("the transcript", vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1])
        vim.api.nvim_buf_call(buf, function()
          assert.are.equal(1, vim.fn.maparg("q", "n", false, true).buffer)
        end)
        vim.fn.feedkeys("q", "x")
        assert.are.equal(S.layout.bufs.chat, vim.api.nvim_win_get_buf(S.layout.wins.chat))
        assert.is_truthy(S.layout.wins.input)
        assert.is_nil(S.log_view)
        vim.api.nvim_buf_call(buf, function()
          assert.are.equal(0, vim.fn.maparg("q", "n", false, true).buffer or 0)
        end)
        assert.is_true(vim.api.nvim_buf_is_valid(buf)) -- still there for next time
      end)

      it("says so when there is no output, or Claude Code is running", function()
        local S = open_claude()
        local msgs = capture_notify(function()
          session.terminal_log()
        end)
        assert.is_truthy(msgs[1]:find("No Claude Code output", 1, true))
        comment_once(S)
        stub_jobstart()
        send_to_claude_code()
        msgs = capture_notify(function()
          session.terminal_log()
        end)
        assert.is_truthy(msgs[1]:find("running", 1, true))
        finish(S, 0)
      end)

      it("continues the same session next time, with the new comments as the first message", function()
        local S = open_claude()
        comment_once(S, "first change")
        stub_jobstart()
        send_to_claude_code()
        local id = started[1].argv[4]
        local old_log = S.term.buf
        finish(S, 0)

        goto_row(S, S.rendered.hunks[1] + 3)
        answer_inputs({ "second change" })
        session.comment()
        local seen = send_to_claude_code("continue")
        assert.are.same({
          "Yes, continue the earlier Claude Code session",
          "Yes, start a new session",
          "Cancel",
        }, seen[2].items)
        local argv = started[2].argv
        assert.is_truthy(argv[2]:find("second change", 1, true)) -- the new comments go first
        assert.are.same({ "--resume", id }, { argv[3], argv[4] })
        assert.is_true(vim.tbl_contains(argv, "default"))
        assert.is_false(vim.tbl_contains(argv, "--tools"))
        finish(S, 0)
        assert.is_false(vim.api.nvim_buf_is_valid(old_log)) -- only the latest output is kept
        assert.is_true(vim.api.nvim_buf_is_valid(S.term_log))
      end)

      it("can start a new session instead, and forgets one that cannot be continued", function()
        local S = open_claude()
        comment_once(S)
        stub_jobstart()
        send_to_claude_code()
        local first = started[1].argv[4]
        finish(S, 0)
        send_to_claude_code("start a new")
        local second = started[2].argv
        assert.are.equal("--session-id", second[3])
        assert.are_not.equal(first, second[4])
        finish(S, 0)
        -- continuing fails (non-zero exit): the id is dropped
        send_to_claude_code("continue")
        assert.are.equal("--resume", started[3].argv[3])
        local msgs = capture_notify(function()
          finish(S, 1)
        end)
        assert.is_truthy(msgs[1]:find("could not continue", 1, true))
        assert.is_false(session.has_edit_session())
        local again = send_to_claude_code()
        assert.are.same({ "Yes, open Claude Code", "Cancel" }, again[2].items) -- nothing to continue any more
      end)

      it("reopens the session without a message (:DifferEdit) and remembers it across closing the UI", function()
        local S = open_claude()
        local msgs = capture_notify(function()
          session.edit(nil, true)
        end)
        assert.is_truthy(msgs[1]:find("No earlier", 1, true))
        comment_once(S)
        stub_jobstart()
        send_to_claude_code()
        local id = started[1].argv[4]
        finish(S, 0)
        session.close()
        S = open_claude()
        assert.is_true(session.has_edit_session())
        session.edit(nil, true)
        local argv = started[2].argv
        assert.are.same({ FAKE, "--resume", id }, { argv[1], argv[2], argv[3] })
        assert.is_true(vim.tbl_contains(argv, "default"))
        finish(S, 0)
      end)

      it("drops the empty buffer when Claude Code cannot start", function()
        local S = open_claude()
        comment_once(S)
        stub_jobstart(0)
        local msgs = capture_notify(function()
          send_to_claude_code()
        end)
        assert.is_truthy(msgs[1]:find("Could not start", 1, true))
        assert.is_nil(S.term)
        assert.is_nil(S.term_log)
        assert.is_false(session.has_edit_session())
        assert.are.equal(S.layout.bufs.chat, vim.api.nvim_win_get_buf(S.layout.wins.chat))
      end)

      it("deletes the kept output when the UI closes", function()
        local S = open_claude()
        comment_once(S)
        stub_jobstart()
        send_to_claude_code()
        finish(S, 0)
        local buf = S.term_log
        session.close()
        assert.is_false(vim.api.nvim_buf_is_valid(buf))
      end)
    end)

    it("the mock provider has no Claude Code view", function()
      local S = open_mock()
      goto_row(S, S.rendered.hunks[1] + 2)
      answer_inputs({ "c" })
      session.comment()
      answer_selects({ "Claude Code", "Yes" })
      local msgs = capture_notify(function()
        session.comment_submit()
      end)
      assert.is_truthy(msgs[1]:find("no terminal UI", 1, true))
    end)

    it("says so when there is nothing to send, and clears everything", function()
      local S = open_mock()
      local msgs = capture_notify(function()
        session.comment_submit()
      end)
      assert.is_truthy(msgs[1]:find("No comments yet", 1, true))
      goto_row(S, S.rendered.hunks[1] + 2)
      answer_inputs({ "x" })
      session.comment()
      session.comments_clear()
      assert.are.same({}, S.comments)
      assert.are.equal(0, #marks(S))
    end)

    it("lists the comments and jumps to, or deletes, one", function()
      local S = open_mock()
      goto_row(S, S.rendered.hunks[2] + 2)
      answer_inputs({ "second hunk comment" })
      session.comment()
      goto_row(S, S.rendered.hunks[1] + 2)
      answer_inputs({ "first hunk comment" })
      session.comment()
      assert.are.equal(2, #S.comments)
      -- jump to the one in the second hunk
      goto_row(S, 1)
      answer_selects({ "second hunk", "Jump" })
      session.comments_list()
      assert.are.equal(S.rendered.hunks[2] + S.comments[1].first, vim.api.nvim_win_get_cursor(S.layout.wins.diff)[1])
      -- delete the first hunk's comment
      answer_selects({ "first hunk", "Delete" })
      session.comments_list()
      assert.are.equal(1, #S.comments)
      assert.are.equal("second hunk comment", S.comments[1].text)
    end)

    it("never changes the files or git's view of them", function()
      local S = open_mock()
      local before = {
        h.git(dir, "diff", "HEAD"),
        h.git(dir, "status", "--porcelain"),
        table.concat(vim.fn.readfile(dir .. "/a.lua"), "\n"),
      }
      goto_row(S, S.rendered.hunks[1] + 2)
      answer_inputs({ "c1" })
      session.comment()
      answer_selects({ "Copy" })
      session.comment_submit()
      session.comments_clear()
      assert.are.same(before, {
        h.git(dir, "diff", "HEAD"),
        h.git(dir, "status", "--porcelain"),
        table.concat(vim.fn.readfile(dir .. "/a.lua"), "\n"),
      })
      assert.is_false(vim.bo[S.layout.bufs.diff].modifiable)
    end)
  end)

  it("opens a clean repository to ask about its history", function()
    h.git(dir, "checkout", "-q", "--", "a.lua")
    os.remove(dir .. "/c.lua")
    session.open()
    wait(function()
      return session.get() ~= nil
    end)
    assert.are.equal("No changes", buf_lines(session.get().layout.bufs.diff)[1])
  end)

  it("does nothing for a clean repository with ai.history off", function()
    config.setup({ ai = { history = false } })
    h.git(dir, "checkout", "-q", "--", "a.lua")
    os.remove(dir .. "/c.lua")
    local tabs = #vim.api.nvim_list_tabpages()
    session.open()
    vim.wait(500, function()
      return false
    end)
    assert.is_nil(session.get())
    assert.are.equal(tabs, #vim.api.nvim_list_tabpages())
  end)

  describe("asking about code outside the diff", function()
    local function open_mock()
      config.setup({ ai = { provider = "mock" } })
      session.open()
      wait(function()
        return session.get() ~= nil
      end)
      return session.get()
    end
    local function idle(S, entries)
      wait(function()
        return not S.conv.busy and #S.conv.entries == entries
      end)
    end

    it("asks about the selected lines of a source shown in the centre pane", function()
      local S = open_mock()
      session.show_source({ file = "b.lua", line = 1 }) -- unchanged file: shown as it is
      local win = S.layout.wins.diff
      local buf = vim.api.nvim_win_get_buf(win)
      assert.are_not.equal(S.layout.bufs.diff, buf)
      assert.is_truthy(vim.fn.maparg("a", "x", false, true).buffer == 1)
      session.ask_code(buf, { 1, 1 })
      assert.are.equal(S.layout.wins.input, vim.api.nvim_get_current_win())
      assert.are.equal("b.lua:1", S.pending.label)
      assert.is_true(session.submit("rename x"))
      idle(S, 2)
      local sent = S.conv.adapter.requests[1].prompt
      assert.is_truthy(sent:find("<untrusted-code>", 1, true))
      assert.is_truthy(sent:find("L1 x", 1, true))
      assert.is_truthy(sent:find("line 1 of b.lua", 1, true))
      assert.is_nil(sent:find("<untrusted-diff>", 1, true))
      session.back() -- the temporary keys go away with the view
      assert.are.same(
        {},
        vim.api.nvim_buf_call(buf, function()
          return vim.fn.maparg("a", "x", false, true)
        end)
      )
    end)

    it(":DifferAsk with a range in an ordinary buffer asks about those lines", function()
      local S = open_mock()
      vim.cmd("tabnew " .. vim.fn.fnameescape(dir .. "/a.lua"))
      local here = vim.api.nvim_get_current_tabpage()
      vim.cmd("2,4DifferAsk")
      assert.are.equal(here, vim.api.nvim_get_current_tabpage()) -- the chat comes to the code
      assert.are.equal(S.layout.wins.input, vim.api.nvim_get_current_win())
      assert.are.equal("a.lua:2-4", S.pending.label)
      assert.is_true(session.submit("what do these do?"))
      idle(S, 2)
      local sent = S.conv.adapter.requests[1].prompt
      assert.is_truthy(sent:find("L2 2\nL3 3\nL4 4"))
      assert.is_nil(sent:find("L5 ", 1, true))
    end)

    it("opens the chat beside the code when needed, even in a clean repository", function()
      h.git(dir, "checkout", "-q", "--", "a.lua")
      os.remove(dir .. "/c.lua")
      config.setup({ ai = { provider = "mock" } })
      vim.cmd("edit " .. vim.fn.fnameescape(dir .. "/a.lua"))
      vim.api.nvim_win_set_cursor(0, { 3, 0 })
      vim.cmd("DifferAsk")
      wait(function()
        return session.get() ~= nil and session.get().pending ~= nil
      end)
      local S = session.get()
      assert.are.equal("a.lua:3", S.pending.label)
      assert.are.equal("No changes", buf_lines(S.layout.bufs.diff)[1])
      assert.are.equal(S.layout.wins.input, vim.api.nvim_get_current_win())
    end)

    describe("beside the code", function()
      local code, tab, tabs
      local function wins()
        return vim.api.nvim_tabpage_list_wins(0)
      end
      local function ask(cmd)
        config.setup({ ai = { provider = "mock" } })
        vim.cmd("edit " .. vim.fn.fnameescape(dir .. "/a.lua"))
        vim.cmd("silent! only")
        code, tab, tabs =
          vim.api.nvim_get_current_win(), vim.api.nvim_get_current_tabpage(), #vim.api.nvim_list_tabpages()
        vim.cmd(cmd or "2,4DifferAsk")
        wait(function()
          return session.get() ~= nil and session.get().pending ~= nil
        end)
        return session.get()
      end
      local function press(keys)
        vim.api.nvim_feedkeys(vim.keycode(keys), "mtx", false)
      end

      it("keeps the tab page and the code window, and adds only the chat on the right", function()
        local S = ask()
        assert.are.equal(tabs, #vim.api.nvim_list_tabpages())
        assert.are.equal(tab, vim.api.nvim_get_current_tabpage())
        assert.are.equal(3, #wins()) -- code, chat, question box
        assert.are.equal(dir .. "/a.lua", vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(code)))
        assert.is_true(vim.api.nvim_win_get_position(S.layout.wins.chat)[2] > vim.api.nvim_win_get_position(code)[2])
        assert.is_truthy(table.concat(buf_lines(S.layout.bufs.chat), "\n"):find("Ask about the code", 1, true))
        assert.is_true(session.submit("what?"))
        idle(S, 2)
        assert.are.equal(dir .. "/a.lua", vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(code))) -- following never moves the code
        session.close()
        assert.are.same({ code }, wins())
      end)

      it("q hides the chat and keeps the conversation; asking again shows it", function()
        local S = ask()
        session.submit("one")
        idle(S, 2)
        vim.cmd("stopinsert")
        vim.api.nvim_set_current_win(S.layout.wins.chat)
        press("q")
        assert.are.same({ code }, wins())
        assert.are.equal(code, vim.api.nvim_get_current_win())
        vim.cmd("1DifferAsk")
        assert.are.equal(S, session.get())
        assert.are.equal(2, #S.conv.entries)
        assert.are.equal(3, #wins())
        vim.cmd("DifferToggleChat")
        assert.are.same({ code }, wins())
        vim.cmd("DifferToggleChat")
        assert.are.equal(3, #wins())
      end)

      it("closing the chat window or the question box with :q does not break asking again", function()
        local S = ask()
        vim.cmd("stopinsert")
        vim.api.nvim_win_close(S.layout.wins.chat, true)
        wait(function()
          return #wins() == 1
        end)
        vim.api.nvim_set_current_win(code)
        vim.cmd("2DifferAsk")
        assert.are.equal(3, #wins())
        vim.api.nvim_win_close(S.layout.wins.input, true)
        vim.api.nvim_set_current_win(code)
        vim.cmd("3DifferAsk")
        assert.are.equal(3, #wins())
        assert.are.equal(S.layout.wins.input, vim.api.nvim_get_current_win())
      end)

      it("opens a reference in the code window", function()
        local S = ask()
        session.show_source({ file = "b.lua", line = 1 }, nil, { focus = false })
        assert.are.equal(dir .. "/a.lua", vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(code)))
        session.show_source({ file = "b.lua", line = 1 })
        assert.are.equal(tab, vim.api.nvim_get_current_tabpage())
        assert.are.equal(code, vim.api.nvim_get_current_win())
        assert.are.equal(dir .. "/b.lua", vim.api.nvim_buf_get_name(0))
        assert.are.equal("", vim.fn.maparg("q", "n")) -- an ordinary window: no temporary keys
        assert.are.equal(3, #wins())
        session.show_source({ file = "../outside.lua", line = 1 })
        assert.are.equal(dir .. "/b.lua", vim.api.nvim_buf_get_name(0))
        assert.is_nil(S.layout.tab)
      end)

      it(
        ":Differ opens the review tab with the same conversation, and asking from code brings the chat back",
        function()
          local S = ask()
          session.submit("one")
          idle(S, 2)
          vim.cmd("stopinsert")
          vim.cmd("Differ")
          assert.are.equal(S, session.get())
          assert.are.equal(S.layout.tab, vim.api.nvim_get_current_tabpage())
          assert.are.equal(4, #wins())
          assert.are.equal(1, #vim.api.nvim_tabpage_list_wins(tab))
          assert.is_truthy(buf_lines(S.layout.bufs.files)[1]:find("Changes", 1, true))
          vim.api.nvim_set_current_tabpage(tab)
          vim.cmd("2DifferAsk")
          assert.are.equal(tab, vim.api.nvim_get_current_tabpage())
          assert.are.equal(3, #wins())
          assert.are.equal(2, #vim.api.nvim_tabpage_list_wins(S.layout.tab)) -- files, diff
          vim.cmd("stopinsert")
          vim.api.nvim_set_current_tabpage(S.layout.tab) -- asking there takes the chat back
          vim.api.nvim_set_current_win(S.layout.wins.diff)
          session.step_hunk(1)
          session.ask("hunk")
          assert.are.equal(S.layout.tab, vim.api.nvim_get_current_tabpage())
          assert.are.equal(4, #wins())
        end
      )

      it("survives closing the review tab while the chat is beside the code", function()
        local S = ask()
        vim.cmd("stopinsert")
        vim.cmd("Differ")
        vim.api.nvim_set_current_tabpage(tab)
        vim.cmd("2DifferAsk")
        vim.cmd("stopinsert")
        vim.cmd(vim.api.nvim_tabpage_get_number(S.layout.tab) .. "tabclose")
        assert.are.equal(S, session.get())
        assert.is_nil(S.layout.tab)
        vim.cmd("Differ")
        assert.are.equal(4, #wins())
      end)

      it("a hidden chat about another repository gives way to the file's own", function()
        local S = ask()
        vim.cmd("stopinsert")
        vim.api.nvim_set_current_win(S.layout.wins.chat)
        press("q")
        local other = h.repo()
        h.write(other, "z.lua", "z\n")
        vim.cmd("edit " .. vim.fn.fnameescape(other .. "/z.lua"))
        vim.cmd("DifferAsk")
        wait(function()
          return session.get() ~= nil and session.get() ~= S and session.get().pending ~= nil
        end)
        assert.are.equal("z.lua:1", session.get().pending.label)
      end)
    end)

    describe("proposed changes shown in the code", function()
      local pns = require("differ.review.preview").ns
      local function shown(buf)
        local text = {}
        for _, m in ipairs(vim.api.nvim_buf_get_extmarks(buf, pns, 0, -1, { details = true })) do
          for _, l in ipairs(m[4].virt_lines or {}) do
            for _, chunk in ipairs(l) do
              text[#text + 1] = chunk[1]
            end
          end
        end
        return table.concat(text, "|")
      end
      local function read_file(name)
        return table.concat(vim.fn.readfile(dir .. "/" .. name), "\n")
      end
      local function press(keys)
        vim.api.nvim_feedkeys(vim.keycode(keys), "mtx", false)
      end
      local function propose(proposed, opts)
        config.setup(vim.tbl_deep_extend("force", { ai = { provider = "mock" } }, opts or {}))
        vim.cmd("edit " .. vim.fn.fnameescape(dir .. "/a.lua"))
        vim.cmd("silent! only")
        local code = vim.api.nvim_get_current_win()
        vim.cmd("2DifferAsk")
        wait(function()
          return session.get() ~= nil and session.get().pending ~= nil
        end)
        local S = session.get()
        S.conv.adapter.opts.response = function()
          return { message = "Here.", references = {}, edits = proposed }
        end
        assert.is_true(session.submit("change it"))
        vim.cmd("stopinsert")
        idle(S, 2)
        vim.wait(100)
        return S, code
      end
      local TWO = {
        { file = "a.lua", old_string = "2\n3\n", new_string = "two\nthree\n", description = "spell out" },
        { file = "b.lua", old_string = "x\n", new_string = "y\n" },
      }

      it("shows the first change in the code as soon as it arrives, without writing anything", function()
        local S, code = propose(TWO)
        assert.is_not_nil(S.preview)
        local a = vim.api.nvim_win_get_buf(code)
        assert.are.equal(a, S.preview.buf)
        assert.are.equal(2, vim.api.nvim_win_get_cursor(code)[1])
        local text = shown(a)
        assert.is_truthy(text:find("✎ 1/2  proposed", 1, true))
        assert.is_truthy(text:find("spell out", 1, true))
        assert.is_truthy(text:find("+ two|  │ |+ three", 1, true))
        assert.is_truthy(text:find("ga apply · gr reject · <CR> next · q close", 1, true))
        assert.is_truthy(read_file("a.lua"):find("^ONE\n2\n3\n"))
      end)

      it("ga applies it there and goes on to the next change; gu undoes; q leaves nothing behind", function()
        local S, code = propose(TWO)
        vim.api.nvim_set_current_win(code)
        press("ga")
        assert.is_truthy(read_file("a.lua"):find("^ONE\ntwo\nthree\n"))
        local b = vim.api.nvim_get_current_buf()
        assert.are.equal(dir .. "/b.lua", vim.api.nvim_buf_get_name(b))
        assert.is_truthy(shown(b):find("✎ 2/2  proposed", 1, true))
        press("gr") -- the last one: rejected, and every change is handled
        assert.are.equal("x", read_file("b.lua"))
        assert.is_truthy(shown(b):find("rejected", 1, true))
        press("<BS>")
        local a = vim.api.nvim_get_current_buf()
        assert.is_truthy(shown(a):find("✎ 1/2  ✓ applied", 1, true))
        assert.is_truthy(shown(a):find("gu undo", 1, true))
        press("gu")
        assert.is_truthy(read_file("a.lua"):find("^ONE\n2\n3\n"))
        assert.is_truthy(shown(a):find("✎ 1/2  proposed", 1, true))
        press("q")
        assert.is_nil(S.preview)
        assert.are.same({}, vim.api.nvim_buf_get_extmarks(a, pns, 0, -1, {}))
        assert.are.equal("", vim.fn.maparg("ga", "n", false, true).lhs or "") -- the temporary keys are gone
      end)

      it("preview_edits = false leaves the changes in the chat", function()
        local S = propose(TWO, { review = { preview_edits = false } })
        assert.is_nil(S.preview)
      end)
    end)

    describe("tour", function()
      local function open_tour(cmd, steps)
        config.setup({ ai = { provider = "mock" } })
        vim.cmd("edit " .. vim.fn.fnameescape(dir .. "/a.lua"))
        vim.cmd("silent! only")
        local code = vim.api.nvim_get_current_win()
        vim.cmd("DifferAsk")
        wait(function()
          return session.get() ~= nil and session.get().pending ~= nil
        end)
        vim.cmd("stopinsert")
        local S = session.get()
        S.pending = nil
        S.conv.adapter.opts.response = function()
          return {
            message = "Summary.",
            references = {},
            tour = steps or {
              { file = "a.lua", line = 2, end_line = 4, text = "It starts here." },
              { file = "b.lua", line = 1, text = "Then goes to b." },
              { file = "../secret", line = 1, text = "never" },
            },
          }
        end
        vim.api.nvim_set_current_win(code)
        if cmd then
          vim.cmd(cmd)
          idle(S, 2)
          vim.wait(100)
        end
        return S, code
      end
      local ns = require("differ.review.tour").ns
      local function shown(buf)
        local text = {}
        for _, m in ipairs(vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })) do
          for _, l in ipairs(m[4].virt_lines or {}) do
            for _, chunk in ipairs(l) do
              text[#text + 1] = chunk[1]
            end
          end
        end
        return table.concat(text)
      end
      local function press(keys)
        vim.api.nvim_feedkeys(vim.keycode(keys), "mtx", false)
      end

      it("jumps through the steps in the code window, and leaves nothing behind", function()
        local S, code = open_tour("2,4DifferTour explain the flow")
        local a = vim.api.nvim_win_get_buf(code)
        local before = vim.api.nvim_buf_get_lines(a, 0, -1, false)
        local sent = S.conv.adapter.requests[1].prompt
        assert.is_truthy(sent:find("guided tour", 1, true))
        assert.is_truthy(sent:find("L2 2", 1, true))
        assert.are.equal(code, vim.api.nvim_get_current_win())
        assert.are.same({ 2, 0 }, vim.api.nvim_win_get_cursor(code))
        assert.is_truthy(shown(a):find("It starts here.", 1, true))
        assert.is_truthy(table.concat(buf_lines(S.layout.bufs.chat), "\n"):find("▶ 1. a.lua:2-4", 1, true))
        press("<CR>")
        assert.are.equal(dir .. "/b.lua", vim.api.nvim_buf_get_name(0))
        assert.is_truthy(shown(0):find("Then goes to b.", 1, true))
        assert.are.equal("", shown(a))
        assert.are.equal(
          "",
          vim.api.nvim_buf_call(a, function()
            return vim.fn.maparg("<CR>", "n")
          end)
        )
        press("<BS>")
        assert.are.equal(a, vim.api.nvim_get_current_buf())
        press("q")
        assert.is_nil(S.tour)
        assert.are.equal("", shown(a))
        assert.are.equal("", vim.fn.maparg("q", "n"))
        assert.are.same(before, vim.api.nvim_buf_get_lines(a, 0, -1, false))
        assert.is_false(vim.bo[a].modified)
        vim.cmd("DifferTourNext") -- the last tour again
        assert.are.equal(1, S.tour.step)
        session.close()
        assert.are.equal("", shown(a))
      end)

      it("gives a mapping of the buffer back, and refuses steps outside the repository", function()
        local S, code = open_tour()
        local a = vim.api.nvim_win_get_buf(code)
        vim.keymap.set("n", "q", "<Nop>", { buffer = a, desc = "mine" })
        vim.cmd("2DifferTour go")
        idle(S, 2)
        vim.wait(100)
        assert.are_not.equal("mine", vim.fn.maparg("q", "n", false, true).desc)
        vim.cmd("DifferTourNext")
        assert.are.equal(
          "mine",
          vim.api.nvim_buf_call(a, function()
            return vim.fn.maparg("q", "n", false, true).desc
          end)
        )
        local msgs, orig = {}, vim.notify
        vim.notify = function(m)
          msgs[#msgs + 1] = m
        end
        vim.cmd("DifferTourNext")
        vim.notify = orig
        assert.is_truthy(msgs[1]:find("outside the repository", 1, true))
        assert.are.equal(dir .. "/b.lua", vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(code)))
      end)

      it("opens the question box without a question; Enter sends the default one", function()
        local S = open_tour()
        vim.cmd("2DifferTour")
        assert.are.equal(S.layout.wins.input, vim.api.nvim_get_current_win())
        assert.is_true(session.submit(""))
        idle(S, 2)
        assert.are.equal(require("differ.review.tour").DEFAULT_QUESTION, S.conv.entries[1].text)
      end)

      it("from the chat, tours the code of the conversation; a step there can be opened", function()
        local S, code = open_tour()
        vim.cmd("2DifferAsk")
        session.submit("what?")
        idle(S, 2)
        vim.cmd("stopinsert")
        session.tour_end()
        vim.api.nvim_set_current_win(S.layout.wins.chat)
        press("gw")
        session.submit("")
        idle(S, 4)
        assert.is_truthy(S.conv.adapter.requests[2].prompt:find("Follow-up question", 1, true))
        vim.cmd("stopinsert")
        vim.api.nvim_set_current_win(S.layout.wins.chat)
        for l, text in ipairs(buf_lines(S.layout.bufs.chat)) do
          if text:find("2. b.lua:1", 1, true) then
            vim.api.nvim_win_set_cursor(0, { l, 0 })
          end
        end
        press("<CR>")
        assert.are.equal(code, vim.api.nvim_get_current_win())
        assert.are.equal(dir .. "/b.lua", vim.api.nvim_buf_get_name(0))
      end)

      local function notified(fn)
        local msgs, orig = {}, vim.notify
        vim.notify = function(msg)
          msgs[#msgs + 1] = msg
        end
        local ok, err = pcall(fn)
        vim.notify = orig
        assert(ok, err)
        return table.concat(msgs, "\n")
      end

      it("an ordinary question gets a tour when the AI gives one", function()
        local S, code = open_tour()
        vim.cmd("2DifferAsk")
        session.submit("in what order does this run?")
        vim.cmd("stopinsert")
        idle(S, 2)
        vim.wait(100)
        assert.is_truthy(S.conv.adapter.requests[1].prompt:find("flow or order", 1, true))
        assert.are.equal(1, S.tour.step)
        assert.are.equal(code, vim.api.nvim_get_current_win())
        -- a proposed change or a single place is no tour
        S.conv.adapter.opts.response = function()
          return { message = "m", references = {}, tour = { { file = "a.lua", line = 1, text = "t" } } }
        end
        session.tour_end()
        vim.cmd("2DifferAsk")
        session.submit("what is this?")
        idle(S, 4)
        vim.wait(100)
        assert.is_nil(S.conv.entries[4].tour)
        assert.is_nil(S.tour)
      end)

      it("auto_tour = false keeps tours to :DifferTour", function()
        local S = open_tour()
        config.options.review.auto_tour = false
        vim.cmd("2DifferAsk")
        session.submit("in what order does this run?")
        idle(S, 2)
        vim.wait(100)
        assert.is_nil(S.conv.adapter.requests[1].prompt:find("tour", 1, true))
        assert.is_nil(S.conv.entries[2].tour)
        assert.is_nil(S.tour)
      end)

      it("a tour nobody asked for does not leave the review", function()
        local S = open_tour()
        vim.cmd("Differ")
        local msgs = notified(function()
          session.ask("file")
          session.submit("in what order does this run?")
          vim.cmd("stopinsert")
          idle(S, 2)
          vim.wait(100)
        end)
        assert.are.equal(S.layout.tab, vim.api.nvim_get_current_tabpage())
        assert.is_nil(S.tour)
        assert.are.equal(3, #S.conv.entries[2].tour)
        assert.is_truthy(msgs:find("The answer has a tour", 1, true))
      end)

      it(":DifferTour repo asks about the repository, not the cursor line", function()
        local S = open_tour("DifferTour repo in what order are mails sent?")
        local sent = S.conv.adapter.requests[1].prompt
        assert.is_truthy(sent:find("Question: in what order are mails sent?", 1, true))
        assert.is_truthy(sent:find("guided tour", 1, true))
        assert.is_nil(sent:find("<untrusted-", 1, true))
        assert.are.equal(1, S.tour.step)
        vim.cmd("DifferTour repo")
        assert.is_true(S.pending.repo and S.pending.tour)
      end)

      it("works where no file is open, also without the history", function()
        config.setup({ ai = { provider = "mock", history = false } })
        vim.cmd("cd " .. vim.fn.fnameescape(dir))
        for _, cmd in ipairs({ "DifferTour", "DifferTour repo" }) do
          vim.cmd("silent! only | enew")
          local win = vim.api.nvim_get_current_win()
          vim.bo.buftype = "nofile" -- like a start screen
          vim.cmd(cmd)
          wait(function()
            return session.get() ~= nil and session.get().pending ~= nil
          end)
          local S = session.get()
          assert.is_true(S.pending.repo)
          S.conv.adapter.opts.response = function()
            return { message = "m", references = {}, tour = { { file = "b.lua", line = 1, text = "t" } } }
          end
          session.submit("order?")
          vim.cmd("stopinsert")
          idle(S, 2)
          vim.wait(100)
          assert.are.equal(win, vim.api.nvim_get_current_win())
          assert.are.equal(dir .. "/b.lua", vim.api.nvim_buf_get_name(0))
          session.close()
        end
      end)

      it("asked in the review tab, happens in an ordinary tab page", function()
        local S = open_tour()
        vim.cmd("Differ")
        vim.api.nvim_set_current_win(S.layout.wins.diff)
        session.step_hunk(1)
        vim.cmd("DifferTour go")
        idle(S, 2)
        vim.wait(100)
        assert.are_not.equal(S.layout.tab, vim.api.nvim_get_current_tabpage())
        assert.are.equal(dir .. "/a.lua", vim.api.nvim_buf_get_name(0))
        assert.are.equal(1, S.tour.step)
      end)
    end)

    it(":DifferAsk repo asks about the repository from any buffer, open or not", function()
      local S = open_mock()
      vim.cmd("tabnew " .. vim.fn.fnameescape(dir .. "/b.lua"))
      local here = vim.api.nvim_get_current_tabpage()
      vim.cmd("DifferAsk repo")
      assert.are.equal(here, vim.api.nvim_get_current_tabpage())
      assert.is_true(S.pending.repo)
      assert.is_true(session.submit("when did this change?"))
      idle(S, 2)
      local sent = S.conv.adapter.requests[1].prompt
      assert.is_truthy(sent:find("its history", 1, true))
      assert.is_nil(sent:find("<untrusted-", 1, true))
      session.close()

      vim.cmd("edit " .. vim.fn.fnameescape(dir .. "/b.lua"))
      vim.cmd("DifferAsk repo")
      wait(function()
        return session.get() ~= nil and session.get().pending ~= nil
      end)
      assert.is_true(session.get().pending.repo)
    end)

    it(":DifferAsk file asks about the whole file; excluded and outside files are refused", function()
      local S = open_mock()
      vim.cmd("tabnew " .. vim.fn.fnameescape(dir .. "/b.lua"))
      vim.cmd("DifferAsk file")
      assert.are.equal("b.lua", S.pending.label)
      S.pending = nil
      h.write(dir, ".env", "SECRET=1\n")
      vim.cmd("tabnew " .. vim.fn.fnameescape(dir .. "/.env"))
      local msgs, orig = {}, vim.notify
      vim.notify = function(m)
        msgs[#msgs + 1] = m
      end
      vim.cmd("DifferAsk")
      local other = vim.fn.tempname() .. ".lua"
      vim.fn.writefile({ "y" }, other)
      vim.cmd("edit " .. vim.fn.fnameescape(other))
      vim.cmd("DifferAsk")
      vim.notify = orig
      assert.is_nil(S.pending)
      assert.is_truthy(msgs[1]:find("excluded", 1, true))
      assert.is_truthy(msgs[2]:find("outside the repository", 1, true))
    end)
  end)

  describe(":Differ commit", function()
    local commit = require("differ.review.commit")
    local saved = {}
    local ident =
      { GIT_AUTHOR_NAME = "t", GIT_AUTHOR_EMAIL = "t@t", GIT_COMMITTER_NAME = "t", GIT_COMMITTER_EMAIL = "t@t" }
    before_each(function()
      for k, v in pairs(ident) do
        saved[k] = vim.env[k]
        vim.env[k] = v
      end
    end)
    after_each(function()
      commit.close()
      for k in pairs(ident) do
        vim.env[k] = saved[k]
      end
    end)

    it("drafts the message from the conversation and the staged diff; :w commits", function()
      local seen
      config.setup({
        ai = {
          provider = "mock",
          mock = {
            response = function(req)
              seen = req.prompt
              return { message = "```\nfix: refund the card\n\nBecause the order failed.\n```", references = {} }
            end,
          },
        },
      })
      session.open()
      wait(function()
        return session.get() ~= nil and #session.get().files > 0
      end)
      local S = session.get()
      table.insert(S.conv.entries, { role = "user", text = "why is the card not refunded?" })
      table.insert(S.conv.entries, {
        role = "ai",
        text = "…",
        done = true,
        references = {},
        edits = {
          { file = "a.lua", old = "1", new = "ONE", description = "refund on failure", state = "applied" },
          { file = "b.lua", old = "x", new = "y", state = "rejected" },
        },
      })
      h.git(dir, "add", "a.lua")
      vim.cmd("Differ commit")
      local buf = commit.current.buf
      wait(function()
        return vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] == "fix: refund the card"
      end, "no draft")
      assert.is_truthy(seen:find("asked: why is the card not refunded?", 1, true))
      assert.is_truthy(seen:find("proposed change to a.lua (applied): refund on failure", 1, true))
      assert.is_truthy(seen:find("proposed change to b.lua (rejected)", 1, true))
      assert.is_truthy(seen:find("+FIFTEEN", 1, true)) -- the staged diff
      assert.is_falsy(seen:find("+new", 1, true)) -- c.lua is not staged
      assert.is_truthy(table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n"):find("#   a.lua", 1, true))
      vim.api.nvim_buf_call(buf, function()
        vim.cmd("write")
      end)
      assert.is_nil(commit.current)
      assert.are.equal(
        "fix: refund the card\n\nBecause the order failed.",
        vim.trim(h.git(dir, "log", "-1", "--format=%B"))
      )
      assert.are.equal("", vim.trim(h.git(dir, "diff", "--cached", "--name-only")))
    end)

    it("commit all stages everything; q cancels; nothing staged is reported", function()
      config.setup({
        ai = {
          provider = "mock",
          mock = {
            response = function()
              return { message = "chore: all", references = {} }
            end,
          },
        },
      })
      local msgs, orig = {}, vim.notify
      vim.notify = function(m)
        msgs[#msgs + 1] = m
      end
      vim.cmd("Differ commit")
      assert.is_truthy(msgs[#msgs]:find("Nothing is staged", 1, true))
      vim.cmd("Differ commit all")
      local buf = commit.current.buf
      vim.api.nvim_buf_call(buf, function()
        vim.cmd("normal q")
      end)
      assert.is_nil(commit.current)
      assert.is_truthy(msgs[#msgs]:find("Nothing was committed", 1, true))
      vim.cmd("Differ commit all")
      buf = commit.current.buf
      wait(function()
        return vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] == "chore: all"
      end)
      vim.api.nvim_buf_call(buf, function()
        vim.cmd("write")
      end)
      vim.notify = orig
      assert.are.equal("chore: all", vim.trim(h.git(dir, "log", "-1", "--format=%s")))
      assert.are.equal("", vim.trim(h.git(dir, "status", "--porcelain")))
    end)

    -- a mock AI; the returned function waits for its draft (a change can be made before that)
    local function held_mock()
      config.setup({
        ai = {
          provider = "mock",
          mock = {
            response = function()
              return { message = "chore: the reviewed changes", references = {} }
            end,
            delay_ms = 0,
          },
        },
      })
      return function(buf)
        wait(function()
          return vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] == "chore: the reviewed changes"
        end, "no draft")
      end,
        release
    end

    local function write_buf(buf)
      vim.api.nvim_buf_call(buf, function()
        vim.cmd("write")
      end)
    end

    local function capture()
      local msgs, orig = {}, vim.notify
      vim.notify = function(m)
        msgs[#msgs + 1] = m
      end
      return msgs, function()
        vim.notify = orig
      end
    end

    it("commit all: a file written while the message was drafted stops the commit, then :w again commits", function()
      local drafted = held_mock()
      local head = vim.trim(h.git(dir, "rev-parse", "HEAD"))
      vim.cmd("Differ commit all")
      local buf = commit.current.buf
      -- the agent writes another file before the message is committed
      h.write(dir, "agent.lua", "written meanwhile\n")
      drafted(buf)
      local msgs, restore = capture()
      write_buf(buf)
      restore()
      assert.are.equal(head, vim.trim(h.git(dir, "rev-parse", "HEAD"))) -- nothing was committed
      assert.is_truthy(msgs[#msgs]:find("nothing was committed", 1, true))
      assert.is_truthy(msgs[#msgs]:find("added: agent.lua", 1, true))
      local text = table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
      assert.is_truthy(text:find("chore: the reviewed changes", 1, true)) -- the message is kept
      assert.is_truthy(text:find("⚠", 1, true))
      assert.is_truthy(text:find("#   agent.lua", 1, true)) -- the file list shows it now
      -- looked at again: :w commits what is shown
      write_buf(buf)
      assert.is_nil(commit.current)
      assert.is_truthy(h.git(dir, "show", "--name-only", "--format=", "HEAD"):find("agent.lua", 1, true))
    end)

    it("commit all: changed content of a listed file stops the commit too", function()
      local drafted = held_mock()
      local head = vim.trim(h.git(dir, "rev-parse", "HEAD"))
      vim.cmd("Differ commit all")
      local buf = commit.current.buf
      drafted(buf)
      h.write(dir, "c.lua", "rewritten by the agent\n")
      local msgs, restore = capture()
      write_buf(buf)
      restore()
      assert.are.equal(head, vim.trim(h.git(dir, "rev-parse", "HEAD")))
      assert.is_truthy(msgs[#msgs]:find("the content of the files changed", 1, true))
    end)

    it("staged only: a change to the index while drafting stops the commit", function()
      local drafted = held_mock()
      h.git(dir, "add", "a.lua")
      local head = vim.trim(h.git(dir, "rev-parse", "HEAD"))
      vim.cmd("Differ commit")
      local buf = commit.current.buf
      drafted(buf)
      h.git(dir, "add", "c.lua") -- staged elsewhere (lazygit, a shell) meanwhile
      local msgs, restore = capture()
      write_buf(buf)
      restore()
      assert.are.equal(head, vim.trim(h.git(dir, "rev-parse", "HEAD")))
      assert.is_truthy(msgs[#msgs]:find("added: c.lua", 1, true))
    end)

    it("commit all commits the tree that was checked (no git add of the working tree at :w)", function()
      local drafted = held_mock()
      vim.cmd("Differ commit all")
      local buf = commit.current.buf
      drafted(buf)
      local snap = commit.snapshot(dir, true)
      assert.are.same(commit.current.snapshot, snap)
      -- the commit is made from the snapshot's tree: no git add of the working tree at :w
      write_buf(buf)
      assert.are.equal(snap.tree, vim.trim(h.git(dir, "rev-parse", "HEAD^{tree}")))
    end)

    it("cleans the answer and reads the message without comment lines", function()
      assert.are.equal("feat: x", commit.clean('"feat: x"'))
      assert.are.equal("a\n\nb", commit.message({ "", "a", "", "b", "", "# comment", "#   f" }))
    end)
  end)

  describe("lazygit", function()
    local LAZYGIT = vim.fn.fnamemodify("tests/fixtures/fake-lazygit.sh", ":p")

    it("opens in a float in the repository, and the review is read again when it exits", function()
      local args = vim.fn.tempname()
      vim.env.FAKE_ARGS_FILE = args
      config.setup({ ai = { provider = "mock" }, lazygit = { cmd = LAZYGIT } })
      session.open()
      wait(function()
        return session.get() ~= nil and #session.get().files > 0
      end)
      local S = session.get()
      local wins = #vim.api.nvim_list_wins()
      vim.cmd("Differ lazygit log")
      wait(function()
        return require("differ.lazygit").current == nil
      end, "lazygit did not exit")
      vim.env.FAKE_ARGS_FILE = nil
      assert.are.equal(wins, #vim.api.nvim_list_wins()) -- the float is gone
      local rec = vim.fn.readfile(args)
      assert.are.equal(vim.uv.fs_realpath(dir), vim.uv.fs_realpath(rec[1]))
      assert.are.equal("log", rec[2])
      wait(function()
        return #S.files == 0
      end, "the review was not read again after the commit")
    end)

    it("says so when lazygit is not installed", function()
      config.setup({ lazygit = { cmd = "no-such-lazygit" } })
      local msgs, orig = {}, vim.notify
      vim.notify = function(m)
        msgs[#msgs + 1] = m
      end
      vim.cmd("Differ lazygit")
      vim.notify = orig
      assert.is_truthy(msgs[1]:find("no-such-lazygit is not installed", 1, true))
    end)
  end)

  describe("panes: zoom, two panes, three panes", function()
    local function open_mock()
      config.setup({ ai = { provider = "mock" } })
      session.open()
      wait(function()
        return session.get() ~= nil
      end)
      return session.get()
    end
    local function shown(S)
      local out = {}
      for _, n in ipairs({ "files", "diff", "chat" }) do
        local w = S.layout.wins[n]
        if w and vim.api.nvim_win_is_valid(w) then
          out[#out + 1] = n
        end
      end
      return table.concat(out, ",")
    end

    it("zooms the pane under the cursor to full screen and back", function()
      local S = open_mock()
      local win = S.layout.wins.diff
      vim.api.nvim_set_current_win(win)
      vim.api.nvim_win_set_cursor(win, { S.rendered.hunks[2], 0 })
      session.zoom()
      assert.are.equal("diff", shown(S))
      assert.are.equal(1, #vim.api.nvim_tabpage_list_wins(S.layout.tab))
      assert.are.equal(vim.o.columns, vim.api.nvim_win_get_width(S.layout.wins.diff))
      assert.is_truthy(vim.wo[S.layout.wins.diff].winbar:find("Zoomed", 1, true))
      session.zoom()
      assert.are.equal("files,diff,chat", shown(S))
      assert.are.equal(4, #vim.api.nvim_tabpage_list_wins(S.layout.tab)) -- the question box is back too
      assert.are.equal(S.layout.wins.diff, vim.api.nvim_get_current_win())
      assert.are.equal(S.rendered.hunks[2], vim.api.nvim_win_get_cursor(S.layout.wins.diff)[1]) -- same line
      -- left to right: files | diff | chat
      local x = function(n)
        return vim.api.nvim_win_get_position(S.layout.wins[n])[2]
      end
      assert.is_true(x("files") < x("diff") and x("diff") < x("chat"))
    end)

    it("while zoomed, moving to another pane shows it full screen; asking shows the chat", function()
      local S = open_mock()
      vim.api.nvim_set_current_win(S.layout.wins.diff)
      session.zoom()
      session.next_pane(1)
      assert.are.equal("chat", shown(S))
      assert.are.equal(S.layout.wins.chat, vim.api.nvim_get_current_win())
      session.next_pane(1)
      assert.are.equal("files", shown(S))
      session.next_pane(-1)
      assert.are.equal("chat", shown(S))
      session.next_pane(-1)
      assert.are.equal("diff", shown(S))
      vim.api.nvim_win_set_cursor(S.layout.wins.diff, { S.rendered.hunks[1] + 1, 0 })
      session.ask("hunk")
      assert.are.equal("chat", shown(S)) -- the chat takes the diff's place
      assert.are.equal(S.layout.wins.input, vim.api.nvim_get_current_win())
      session.step_hunk(1)
      assert.are.equal("diff", shown(S))
      session.zoom() -- back to the three panes
      assert.are.equal("files,diff,chat", shown(S))
    end)

    it("shows any two panes, and keeps the source shown in the centre pane", function()
      local S = open_mock()
      session.panes({ "diff", "chat" })
      assert.are.equal("diff,chat", shown(S))
      session.panes({ "files", "chat" })
      assert.are.equal("files,chat", shown(S))
      local cfg = config.options
      local widths = require("differ.ui.layout").widths(cfg, vim.o.columns)
      assert.are.equal(widths.files, vim.api.nvim_win_get_width(S.layout.wins.files)) -- the chat takes the rest
      session.panes({ "files", "diff" })
      session.show_source({ file = "b.lua", line = 1 })
      local src = vim.api.nvim_win_get_buf(S.layout.wins.diff)
      session.toggle_diff()
      assert.are.equal("files", shown(S))
      session.toggle_diff()
      assert.are.equal(src, vim.api.nvim_win_get_buf(S.layout.wins.diff))
      assert.is_true(vim.wo[S.layout.wins.diff].number)
      session.toggle_files()
      assert.are.equal("diff", shown(S))
      local msgs, orig = {}, vim.notify
      vim.notify = function(m)
        msgs[#msgs + 1] = m
      end
      session.toggle_diff() -- the last pane stays
      vim.notify = orig
      assert.are.equal("diff", shown(S))
      assert.is_truthy(msgs[1]:find("At least one pane", 1, true))
      vim.cmd("DifferPanes")
      assert.are.equal("files,diff,chat", shown(S))
    end)

    it("following a reference does not bring back a hidden diff", function()
      local S = open_mock()
      session.panes({ "chat" })
      session.show_source({ file = "a.lua", line = 1 }, nil, { focus = false })
      assert.are.equal("chat", shown(S))
      session.show_source({ file = "a.lua", line = 1 })
      assert.are.equal("diff,chat", shown(S))
    end)
  end)

  describe("the codex provider", function()
    local CODEX = vim.fn.fnamemodify("tests/fixtures/fake-codex.sh", ":p")

    it("answers in the chat, shows what it read, and names Codex in the UI", function()
      config.setup({ ai = { provider = "codex", codex = { cmd = CODEX } } })
      session.open()
      wait(function()
        return session.get() ~= nil
      end)
      local S = session.get()
      session.ask("file")
      assert.is_true(session.submit("what does this do?"))
      wait(function()
        return not S.conv.busy and #S.conv.entries == 2
      end)
      local chat = table.concat(buf_lines(S.layout.bufs.chat), "\n")
      assert.is_truthy(chat:find("Hello world", 1, true))
      assert.is_truthy(chat:find("Read (1)", 1, true))
      assert.is_truthy(chat:find("Search (1)", 1, true))
      assert.are.equal("Codex", S.conv.adapter.name)
      local argv, linked = S.conv.adapter:terminal_command()
      assert.is_true(linked)
      assert.are.equal("fake-thread", argv[#argv])
    end)
  end)

  describe("the api provider", function()
    local CURL = vim.fn.fnamemodify("tests/fixtures/fake-curl.sh", ":p")
    it("answers in the chat after reading a file of the repository through its tools", function()
      local fake = vim.fn.tempname()
      vim.fn.mkdir(fake, "p")
      local saved_dir, saved_key = vim.env.FAKE_DIR, vim.env.ANTHROPIC_API_KEY
      vim.env.FAKE_DIR, vim.env.ANTHROPIC_API_KEY = fake, "sk-test"
      vim.fn.writefile({
        vim.json.encode({
          stop_reason = "tool_use",
          content = { { type = "tool_use", id = "t1", name = "read_file", input = { path = "b.lua" } } },
        }),
      }, fake .. "/1.json")
      vim.fn.writefile({
        vim.json.encode({
          stop_reason = "end_turn",
          content = {
            { type = "text", text = vim.json.encode({ message = "API says hi", references = {}, edits = {} }) },
          },
        }),
      }, fake .. "/2.json")
      config.setup({ ai = { provider = "api", api = { curl = CURL } } })
      session.open()
      wait(function()
        return session.get() ~= nil
      end)
      local S = session.get()
      session.ask("file")
      assert.is_true(session.submit("what is this?"))
      wait(function()
        return not S.conv.busy and #S.conv.entries == 2
      end)
      vim.env.FAKE_DIR, vim.env.ANTHROPIC_API_KEY = saved_dir, saved_key
      local chat = table.concat(buf_lines(S.layout.bufs.chat), "\n")
      assert.is_truthy(chat:find("API says hi", 1, true))
      assert.is_truthy(chat:find("Read (1)", 1, true))
      local sent = vim.json.decode(table.concat(vim.fn.readfile(fake .. "/2.body"), "\n"))
      assert.are.equal("1\tx", sent.messages[3].content[1].content) -- b.lua, read from the repository root
    end)
  end)
end)
