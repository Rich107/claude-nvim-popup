skill_link := env_var('HOME') / ".claude/skills/nvim-popup"

# List recipes
default:
    @just --list

# Run every test suite
test:
    bats test

# Run the lib, launcher, project and diff tests
test-unit:
    bats test/lib.bats test/launcher.bats test/project.bats test/diff.bats

# Run the end-to-end tests (private tmux -L socket)
test-e2e:
    bats test/e2e.bats

# Symlink this clone into ~/.claude/skills/nvim-popup
install:
    #!/usr/bin/env sh
    set -eu
    link="{{skill_link}}"
    if [ -e "$link" ] && [ ! -L "$link" ]; then
      echo "$link exists and is not a symlink; move it aside first" >&2
      exit 1
    fi
    mkdir -p "$(dirname "$link")"
    ln -sfn "{{justfile_directory()}}" "$link"
    ls -ld "$link"

# Add the prompt hook that delivers tmux-key project edits to Claude
install-hook:
    #!/usr/bin/env python3
    import json, os
    path = os.path.expanduser("~/.claude/settings.json")
    data = json.load(open(path)) if os.path.exists(path) else {}
    cmd = os.path.expanduser("~/.claude/skills/nvim-popup/bin/nvim-popup-hook")
    groups = data.setdefault("hooks", {}).setdefault("UserPromptSubmit", [])
    if any(h.get("command") == cmd for g in groups for h in g.get("hooks", [])):
        print("hook already installed")
    else:
        groups.append({"hooks": [{"type": "command", "command": cmd, "timeout": 10}]})
        with open(path, "w") as f:
            json.dump(data, f, indent=2)
            f.write("\n")
        print("hook added to", path)
