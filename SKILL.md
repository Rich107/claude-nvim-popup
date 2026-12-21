---
name: nvim-popup
description: Open a file in nvim in a 98% tmux popup so the USER can read or edit it themselves; you get back a diff of any edits they saved. Use when the user wants to see or edit a file themselves — "show me that file", "open it in nvim", "pop it up", "let me edit it", "open that in a popup" — or invokes /nvim-popup. Not for requests where the user wants you to review or explain a file. Usually the file just discussed; with no clear file, shows an fzf picker of conversation files then recently edited files.
argument-hint: "[file...]"
allowed-tools: Bash(~/.claude/skills/nvim-popup/bin/nvim-popup:*)
---

# nvim-popup

Opens nvim in a tmux popup (98% of the screen) over the user's Claude Code pane.
The popup closes only when the user quits nvim (`:q`, `:wq`, `:x`, ...); `Esc`
belongs to nvim. When it closes, the tool prints a unified diff of everything
the user changed and saved, or **nothing** if they changed nothing.

The user always runs Claude Code inside tmux, so this is always available.

## How to call it

Run it with the Bash tool and **`run_in_background: true`** — the user may keep
the file open for a long time, and you are notified when they close nvim.
Always pass `-C` with the absolute project root (your primary working
directory), not the shell's current dir.

**Known file** (the file just discussed, or the one named):

```bash
~/.claude/skills/nvim-popup/bin/nvim-popup -C "/abs/project/root" path/to/file.ts
```

**No clear file** → no file args; pass the files mentioned in this conversation
as picker candidates with `-c`, most relevant first (up to ~10). The user gets
a searchable fzf picker (with preview): your candidates first, then files with
uncommitted changes (incl. untracked), then recently edited files, 25 rows max. Single select;
`Esc` cancels.

```bash
~/.claude/skills/nvim-popup/bin/nvim-popup -C "/abs/project/root" -c src/a.ts -c src/b.ts
```

**Several files** only when the user asks for more than one: pass them all as
file args. nvim shows the first, and every file is put at the front of the
user's harpoon list for this cwd (`<A-h/j/k/l>` = slots 1–4), so `:q` still
closes the popup. The diff covers all of them. Harpoon saves this, so the
files stay at the front of the user's harpoon list after the popup closes.

**Whole project** when the user wants to edit "the project", "anything", or
several files of their own choosing:

```bash
~/.claude/skills/nvim-popup/bin/nvim-popup --project -C "/abs/project/root"
```

nvim opens on the project root (`nvim .`). When it closes, the output is the
full diff of every file changed anywhere in the project (tracked and
untracked, git-ignored files excluded), measured against a snapshot taken just
before nvim opened. Needs a git repo (exit 2 otherwise).

Paths may be relative to `-C` or absolute. A path that does not exist yet opens
as a new file.

Launch once, then end your turn with one line such as "Opened src/foo.ts in
nvim — quit nvim to come back." Do not poll, sleep or read the task output
early. Never start a second popup while one is still open.

## Arguments ($ARGUMENTS)

When invoked as `/nvim-popup <args>`, `$ARGUMENTS` holds the user's text.
- Paths → pass each as a file arg.
- A loose name ("the service", "foo.ts") → resolve it from the conversation or
  with a quick Glob. Exactly one match → pass it; several → pass them as `-c`
  candidates so the picker opens.
- Empty → the file just discussed; if none is clear, use the picker.

## Edits arriving through the prompt hook

The user can also open project mode themselves with tmux `prefix+e`. Those
edits arrive as hook context on their next prompt, starting "Since your last
turn the user edited files in this project themselves". Treat them like a diff
from this tool: authoritative, already on disk, never revert, re-read before
editing. If the context gives a file path instead (big diffs), Read that file
in full before replying.

## While the popup is open

Do not edit the opened file(s) yourself until the background task finishes —
the user is editing them.

## When the background task finishes

Read the task's output (stdout + stderr) and exit code:
- **Exit 0, empty output** → no saved changes, or the picker was cancelled.
  Reply in one short line at most. Do not re-read the file or diff it yourself.
- **Exit 0, a unified diff** → the user's saved edits, already on disk and
  authoritative. Never revert them; re-read the file before your next edit.
  Act on the change, and say in 1–2 lines what changed and what you'll do.
- **Exit 2** (`nvim-popup: ...`) → environment problem: not in tmux, no client
  attached, popup did not open (another popup already open, terminal too
  small), bad dir. Relay the message; do not retry unless asked. If it says
  the pane was not found and the Bash sandbox is on, rerun with the sandbox
  disabled (it needs the tmux socket).
- **Exit 1** → the popup, picker or nvim failed (fzf missing or erroring,
  nvim failed to start). Relay the message. (nvim missing from PATH entirely
  is caught earlier and exits 2.)
- **Exit 143** → the task was stopped; the popup was closed with it, and any
  edits the user saved are on disk but were not diffed. Say so.

The diff covers only the files the popup opened. Edits to other files the user
opens from inside nvim (`:e`, telescope) are not reported. Anything else that
writes those files while the popup is open (a formatter, git) shows up in the
diff too, including a deletion (`+++ /dev/null`). Picker ordering uses BSD
`stat`, so this is macOS-only.

## Tests

`bats ~/.claude/skills/nvim-popup/test` — unit tests, launcher tests with a
fake tmux, and e2e tests that drive a real isolated tmux server (keys typed
into a real pty client). Requires `bats-core`, `tmux`, `nvim`, `fzf`.
