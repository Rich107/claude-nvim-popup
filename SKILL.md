---
name: nvim-popup
description: Open a file, the whole project, or a git diff in nvim in a 98% tmux popup so the USER can read, review or edit it themselves; you get back a diff of any edits they saved. Use when the user wants to see or edit a file themselves — "show me that file", "open it in nvim", "pop it up", "let me edit it", "open that in a popup" — or to look at a diff themselves — "show me the diff in nvim", "pop up the diff", "let me look at the changes", "open the PR diff", "diff this file against main", "what changed in <commit>" — or invokes /nvim-popup. Not for requests where the user wants you to review or explain a file or diff. Usually the file just discussed; with no clear file, shows an fzf picker of conversation files then recently edited files.
argument-hint: "[file...] | diff [what]"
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

## Diff

When the user wants to look at changes themselves ("show me the diff in nvim",
"pop up the diff", "let me look at the changes", "open the PR diff", "diff
this file against main", "what changed in abc123"), open a diff instead of a
file. It shows in diffview.nvim (side by side, file by file, with a file
panel) when the user's nvim has it, else a read-only patch with one quickfix
entry per file (`]q` next file). Needs a git repo. Pick by what they asked:

| The user wants                                    | Command (after `nvim-popup -C "/abs/project/root"`) |
| ------------------------------------------------- | --------------------------------------------------- |
| their uncommitted work ("the changes", "my diff") | `--diff`                                            |
| this branch / "the PR" for the current branch     | `--branch`                                          |
| this branch against a named base                  | `--branch --base release/2.1`                       |
| one commit ("what changed in abc123")             | `--rev abc123`                                      |
| a range of commits                                | `--rev main..HEAD` or `--rev v1.2...v1.3`           |
| a GitHub PR by number ("open PR 1338")            | `--pr 1338`                                         |
| any of the above for some files only              | add the paths at the end: `--branch src/a.ts`       |

```bash
~/.claude/skills/nvim-popup/bin/nvim-popup -C "/abs/project/root" --diff
~/.claude/skills/nvim-popup/bin/nvim-popup -C "/abs/project/root" --branch
~/.claude/skills/nvim-popup/bin/nvim-popup -C "/abs/project/root" --branch --base origin/release
~/.claude/skills/nvim-popup/bin/nvim-popup -C "/abs/project/root" --rev abc123
~/.claude/skills/nvim-popup/bin/nvim-popup -C "/abs/project/root" --rev main...feature
~/.claude/skills/nvim-popup/bin/nvim-popup -C "/abs/project/root" --pr 1338
~/.claude/skills/nvim-popup/bin/nvim-popup -C "/abs/project/root" --branch -- src/a.ts src/b.ts
```

- `--diff`: staged, unstaged and untracked changes against HEAD.
- `--branch`: the commits on this branch since it left its base, i.e.
  `merge-base(base, HEAD)..HEAD`, committed work only (use `--diff` for the
  uncommitted part). The base defaults to origin's default branch, then
  `origin/main`, `origin/master`, `origin/production`, `main`, `master`.
- `--rev`: one commit (against its first parent), `A..B`, or `A...B` (B against
  the merge-base, like GitHub). An empty side means HEAD.
- `--pr`: the PR as GitHub shows it (head against its merge-base with the
  base branch). Uses `gh`. When the PR head is not local it is fetched into the
  object store only: no checkout, no new branch, no FETCH_HEAD, so the user's
  uncommitted work is never touched. "The PR" with no number means the current
  branch's PR: use `--branch`, unless they mean someone else's PR.
- "Diff this file against main" → `--branch --base main path/to/file`: what
  this branch has committed to that file. Its uncommitted changes are a
  separate `--diff path/to/file`.

Paths are relative to `-C`. With diffview, untracked files ignore the path
limit when one of them is inside the paths (a diffview limitation).

The popup title says what is shown and that `:qa` closes it; closing diffview
(`:DiffviewClose`) also closes the popup. Run it like the other modes
(`run_in_background: true`, one popup at a time) and end your turn with one
line, e.g. "Opened the PR #1338 diff in nvim — quit nvim to come back."

Viewing is read-only, so the output is normally **empty**. If the user edits
and saves working-tree files from the diff view, the output is a diff of those
edits (measured like `--project`), which you treat like any other diff from
this tool. If nothing differs, no popup opens: exit 3 with
`nvim-popup: no differences to show: ...` — tell the user there is nothing to
show.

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
- `diff ...` (e.g. `/nvim-popup diff`, `/nvim-popup diff pr 1338`,
  `/nvim-popup diff abc123`) → the matching command from **Diff**.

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
  small), bad dir; in diff mode also not a git repo, unknown ref or commit,
  PR not found, `gh` missing or not logged in (tell the user to run
  `gh auth login`), PR fetch failed. Relay the message; do not retry unless asked. If it says
  the pane was not found and the Bash sandbox is on, rerun with the sandbox
  disabled (it needs the tmux socket).
- **Exit 1** → the popup, picker or nvim failed (fzf missing or erroring,
  nvim failed to start). Relay the message. (nvim missing from PATH entirely
  is caught earlier and exits 2.)
- **Exit 3** (diff mode) → nothing to show; no popup opened. Say so in one
  line, naming what was compared.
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
