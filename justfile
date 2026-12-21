skill_link := env_var('HOME') / ".claude/skills/nvim-popup"

# List recipes
default:
    @just --list

# Run every test suite
test:
    bats test

# Run the lib and launcher tests
test-unit:
    bats test/lib.bats test/launcher.bats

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
