# Security

differ.nvim sends code to an AI and can write files you approve, so security reports are welcome.

## Reporting a vulnerability

Please report privately, not in a public issue: open the repository's **Security** tab and choose
**Report a vulnerability** (<https://github.com/kzzis/differ.nvim/security/advisories/new>). Include what an attacker
controls (a file in the repository, an AI answer, a configuration), what they can make happen, and how to reproduce
it. You should get an answer within a week.

Fixes go into the latest release; older versions are not patched.

## What counts

Examples of what we treat as vulnerabilities:

- The AI, or text it reads (a file, a diff, a commit message), gets differ to **write a file** without your approval,
  or outside the repository, inside `.git`, or matching `ai.exclude`.
- A path returned by the AI (a reference, a tour step, a proposed change) reaches a file **outside the repository**,
  through `..`, an absolute path or a symlink.
- A file matching `ai.exclude` is **sent to the AI**, or shown to it through a tool.
- The AI gets tools beyond the read-only ones described in the README (*Safety*), for example on a resumed session.
- `:checkhealth differ` or an error message **shows a credential**.
- `:Differ commit` commits changes that were not shown to you.

Not vulnerabilities on their own: that your code is sent to the provider you configured (that is what the plugin
does — see *Safety* in the README for what is sent where), and that an AI answer can be wrong.

## What differ does to stay safe

The README's *Safety* section lists what is enforced: tool restrictions and sandboxes for each provider, checks on
every path the AI returns, `ai.exclude`, and the checks a proposed change must pass before it is written.
