# claude-nvim-popup

A Claude Code skill that opens a file in nvim in a 98% tmux popup over your Claude Code pane. Read or
edit the file, quit nvim, and Claude gets back a unified diff of the edits you saved (or nothing if you
changed nothing). With no file given, it shows an fzf picker of files from the conversation, then
recently edited files.

**Project mode** opens `nvim .` on the whole project instead. Edit any files; when you quit, Claude gets
one diff of everything that changed (git snapshot taken just before nvim opened; ignored files left out).
Open it by asking Claude, or yourself with tmux `prefix+e` — then the diff is added to your next prompt
in that Claude pane by the `nvim-popup-hook` prompt hook.

## Requirements

| Tool                   | Notes                                  |
| ---------------------- | -------------------------------------- |
| tmux ≥ 3.3             | Claude Code must run inside tmux       |
| nvim                   |                                        |
| fzf                    | file picker                            |
| git                    | project mode                           |
| bat                    | optional, picker preview               |
| harpoon2               | optional, nvim plugin                  |
| bats-core              | to run the tests                       |

## Install

```sh
git clone git@github.com:Rich107/claude-nvim-popup.git ~/Projects/claude-nvim-popup
ln -s ~/Projects/claude-nvim-popup ~/.claude/skills/nvim-popup
```

Or, from the clone: `just install`.

For project mode from the tmux key, also run `just install-hook` (adds the prompt hook to
`~/.claude/settings.json`) and add this to `~/.tmux.conf`:

```tmux
bind -N "edit project in nvim popup (changes go to Claude on next prompt)" e run-shell -b "NVIM_POPUP_PANE='#{pane_id}' ~/.claude/skills/nvim-popup/bin/nvim-popup --project --inbox -C '#{pane_current_path}'"
```

The skill calls `~/.claude/skills/nvim-popup/bin/nvim-popup`, so keep the symlink at that path.

## Use

In Claude Code, ask to see or edit a file ("open that in a popup", "let me edit it") or run
`/nvim-popup [file...]`. For the whole project, ask Claude to open the project, or press `prefix+e` in
the Claude pane.

Popup size: `NVIM_POPUP_SIZE` (percent of the window area, default 98). The popup is centred with equal
margins and never covers the tmux status bar.

## Test

```sh
bats test         # everything
just test-unit    # lib + launcher + project mode
just test-e2e     # real tmux popup on a private `tmux -L` socket
```

The e2e suite starts its own isolated tmux server and leaves your tmux session alone.
