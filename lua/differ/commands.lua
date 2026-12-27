local M = {}

function M.register()
  local function session()
    return require("differ.review.session")
  end
  local cmd = vim.api.nvim_create_user_command
  cmd("Differ", function()
    session().open()
  end, { desc = "Open the AI review UI" })
  cmd("DifferClose", function()
    session().close()
  end, { desc = "Close the AI review UI" })
  cmd("DifferRefresh", function()
    session().refresh()
  end, { desc = "Reload changes from git" })
  cmd("DifferToggleChat", function()
    session().toggle_chat()
  end, { desc = "Show/hide the conversation pane" })
  cmd("DifferToggleFiles", function()
    session().toggle_files()
  end, { desc = "Show/hide the changed files pane" })
  cmd("DifferToggleDiff", function()
    session().toggle_diff()
  end, { desc = "Show/hide the diff pane" })
  cmd("DifferZoom", function()
    session().zoom()
  end, { desc = "Show the pane under the cursor full screen (again: the panes shown before)" })
  cmd("DifferPanes", function(o)
    session().panes(o.fargs)
  end, {
    nargs = "*",
    complete = function()
      return { "files", "diff", "chat" }
    end,
    desc = "Show these panes (files, diff, chat; none: all three)",
  })
  cmd("DifferFilesView", function(o)
    session().files_view(o.fargs[1])
  end, {
    nargs = "?",
    complete = function()
      return { "list", "tree" }
    end,
    desc = "Show the changed files as a list or a tree (no argument: switch)",
  })
  cmd("DifferExplain", function(o)
    session().explain(o.args ~= "" and o.args or nil, o.range > 0 and { o.line1, o.line2 } or nil)
  end, { nargs = "*", range = true, desc = "Explain why the hunk under the cursor was implemented this way (note under the hunk)" })
  cmd("DifferExplainToggle", function()
    session().explain_toggle()
  end, { desc = "Show/hide the notes under the hunks" })
  cmd("DifferExplainClear", function()
    session().explain_clear()
  end, { desc = "Remove all notes" })
  cmd("DifferComment", function(o)
    session().comment(o.range > 0 and { o.line1, o.line2 } or nil)
  end, { range = true, desc = "Comment on the diff line (or the selected lines)" })
  cmd("DifferComments", function()
    session().comments_list()
  end, { desc = "List the review comments" })
  cmd("DifferCommentsClear", function()
    session().comments_clear()
  end, { desc = "Remove all review comments" })
  cmd("DifferSubmit", function()
    session().comment_submit()
  end, { desc = "Send the review comments as a change request" })
  cmd("DifferAsk", function(o)
    session().ask_command(o.fargs[1], o.range > 0 and { o.line1, o.line2 } or nil)
  end, {
    nargs = "?",
    range = true,
    complete = function()
      return { "hunk", "file", "all", "repo" }
    end,
    desc = "Ask the AI about the hunk/file/all changes, the selected diff lines, or (repo) the repository and its history; in a file buffer: about the selected lines, the cursor line or (file) the whole file",
  })
  cmd("DifferTour", function(o)
    if o.fargs[1] == "repo" then
      return session().tour(o.args:match("^%s*repo%s*(.*)$"), nil, "repo")
    end
    session().tour(o.args, o.range > 0 and { o.line1, o.line2 } or nil)
  end, {
    nargs = "*",
    range = true,
    complete = function(lead, line)
      return line:match("DifferTour%s+%S*$") and vim.startswith("repo", lead) and { "repo" } or {}
    end,
    desc = "Walk through the code step by step, jumping in the code window (range: starting from these lines; repo: anywhere in the repository)",
  })
  cmd("DifferTourNext", function()
    session().tour_step(1)
  end, { desc = "Go to the next step of the tour (or start it)" })
  cmd("DifferTourPrev", function()
    session().tour_step(-1)
  end, { desc = "Go to the previous step of the tour" })
  cmd("DifferTourEnd", function()
    session().tour_end()
  end, { desc = "End the tour" })
  cmd("DifferCancel", function()
    session().cancel()
  end, { desc = "Cancel the running AI request" })
  cmd("DifferTerminal", function()
    session().terminal()
  end, { desc = "Continue the AI conversation in the AI tool's own UI (Claude Code or Codex)" })
  cmd("DifferEdit", function()
    session().edit(nil, true)
  end, { desc = "Continue the session that may edit files (Claude Code or Codex)" })
  cmd("DifferTerminalLog", function()
    session().terminal_log()
  end, { desc = "Show the output of the last Claude Code or Codex view" })
  cmd("DifferBack", function()
    session().back()
  end, { desc = "Return from a shown source to the diff" })
  cmd("DifferReset", function()
    session().reset_chat()
  end, { desc = "Start a new AI conversation" })
  cmd("DifferNextHunk", function()
    session().step_hunk(1)
  end, { desc = "Go to the next hunk" })
  cmd("DifferPrevHunk", function()
    session().step_hunk(-1)
  end, { desc = "Go to the previous hunk" })
end

return M
