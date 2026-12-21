# claude-nvim-popup

A Claude Code skill that opens a file in nvim in a 90% tmux popup over your Claude Code pane. Read or
edit the file, quit nvim, and Claude gets back a unified diff of the edits you saved (or nothing if you
changed nothing). With no file given, it shows an fzf picker of files from the conversation, then
recently edited files.

## Requirements

| Tool                   | Notes                                  |
| ---------------------- | -------------------------------------- |
| tmux ≥ 3.3             | Claude Code must run inside tmux       |
| nvim                   |                                        |
| fzf                    | file picker                            |
| bat                    | optional, picker preview               |
| harpoon2               | optional, nvim plugin                  |
| bats-core              | to run the tests                       |

## Install

```sh
git clone git@github.com:Rich107/claude-nvim-popup.git ~/Projects/claude-nvim-popup
ln -s ~/Projects/claude-nvim-popup ~/.claude/skills/nvim-popup
```

Or, from the clone: `just install`.

The skill calls `~/.claude/skills/nvim-popup/bin/nvim-popup`, so keep the symlink at that path.

## Use

In Claude Code, ask to see or edit a file ("open that in a popup", "let me edit it") or run
`/nvim-popup [file...]`.

## Test

```sh
bats test         # everything
just test-unit    # lib + launcher
just test-e2e     # real tmux popup on a private `tmux -L` socket
```

The e2e suite starts its own isolated tmux server and leaves your tmux session alone.
