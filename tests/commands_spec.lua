local commands = require("differ.commands")

describe(":Differ subcommands", function()
  before_each(function()
    commands.register()
  end)

  it("completes the subcommands, then their arguments", function()
    local subs = vim.fn.getcompletion("Differ ", "cmdline")
    for _, name in ipairs({ "ask", "tour", "changes", "comment", "submit", "panes", "help" }) do
      assert.is_true(vim.tbl_contains(subs, name), name)
    end
    assert.are.same({ "tour" }, vim.fn.getcompletion("Differ to", "cmdline"))
    assert.are.same({ "hunk", "file", "all", "repo" }, vim.fn.getcompletion("Differ ask ", "cmdline"))
    assert.are.same({ "repo" }, vim.fn.getcompletion("Differ tour r", "cmdline"))
    assert.are.same({ "list", "tree" }, vim.fn.getcompletion("Differ files ", "cmdline"))
    assert.are.same({ "repo" }, vim.fn.getcompletion("DifferTour r", "cmdline")) -- the old command too
  end)

  it("runs a subcommand with its arguments and range", function()
    local session = require("differ.review.session")
    local seen = {}
    local orig = {
      ask = session.ask_command,
      tour = session.tour,
      step = session.tour_step,
      toggle = session.toggle_files,
      view = session.files_view,
    }
    seen.ask = {}
    session.ask_command = function(scope, r)
      table.insert(seen.ask, { scope, r })
    end
    session.tour = function(q, r, scope)
      seen.tour = { q, r, scope }
    end
    session.tour_step = function(d)
      seen.step = d
    end
    session.toggle_files = function()
      seen.toggle = true
    end
    session.files_view = function(v)
      seen.view = v
    end
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "a", "b", "c" })
    vim.cmd("2,3Differ ask")
    vim.cmd("Differ ask file")
    vim.cmd("2Differ tour how does it start?")
    local tour1 = seen.tour
    vim.cmd("Differ tour repo in what order?")
    vim.cmd("Differ tour next")
    vim.cmd("Differ files")
    vim.cmd("Differ files tree")
    session.ask_command, session.tour, session.tour_step, session.toggle_files, session.files_view =
      orig.ask, orig.tour, orig.step, orig.toggle, orig.view
    assert.are.same({ { nil, { 2, 3 } }, { "file", nil } }, seen.ask)
    assert.are.same({ "how does it start?", { 2, 2 } }, tour1)
    assert.are.same({ "in what order?", nil, "repo" }, seen.tour)
    assert.are.equal(1, seen.step)
    assert.is_true(seen.toggle)
    assert.are.equal("tree", seen.view)
  end)

  it("says so for an unknown subcommand, and help lists them all", function()
    local msgs, orig = {}, vim.notify
    vim.notify = function(m)
      msgs[#msgs + 1] = m
    end
    vim.cmd("Differ nope")
    vim.notify = orig
    assert.is_truthy(msgs[1]:find("unknown subcommand 'nope'", 1, true))
    local echoed
    local echo = vim.api.nvim_echo
    vim.api.nvim_echo = function(chunks)
      echoed = chunks[1][1]
    end
    vim.cmd("Differ help")
    vim.api.nvim_echo = echo
    for _, c in ipairs(commands.subcommands) do
      assert.is_truthy(echoed:find(":Differ " .. c.name, 1, true), c.name)
    end
  end)
end)
