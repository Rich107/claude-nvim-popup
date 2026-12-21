#!/usr/bin/env bats
# Launcher tests with a fake tmux that runs the popup command inline, and a
# headless nvim that performs the "user" edits. No real tmux server needed.

load helpers

setup() {
  make_repo
  FAKE_BIN="$BATS_TEST_TMPDIR/bin"
  mkdir -p "$FAKE_BIN"
  TMUX_LOG="$BATS_TEST_TMPDIR/tmux.log"
  export TMUX_LOG

  # Fake tmux: answers the session / client lookups and runs display-popup's
  # command in the foreground with its -e env vars and -d dir applied.
  cat >"$FAKE_BIN/tmux" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$TMUX_LOG"
case "$1" in
  display-message)
    case "$*" in
      *client_width*) printf '158\t43\ton\ttop\n' ;;
      *) printf 'fake-session\t\n' ;;
    esac
    ;;
  list-clients) [ -n "${FAKE_NO_CLIENT:-}" ] || printf '100\tfake-session\t\t/dev/fake-tty\n' ;;
  display-popup)
    shift
    dir=.
    while [ $# -gt 1 ]; do
      case "$1" in
        -e) export "$2"; shift 2 ;;
        -d) dir="$2"; shift 2 ;;
        -E) shift ;;
        *) shift 2 ;;
      esac
    done
    cd "$dir" && sh -c "$1"
    ;;
esac
EOF
  chmod +x "$FAKE_BIN/tmux"
  export NVIM_POPUP_TMUX="$FAKE_BIN/tmux"
  export NVIM_POPUP_PANE="%1"
}

@test "when the user edits and writes the file, it should print the diff" {
  # Arrange
  export NVIM_POPUP_NVIM="nvim --clean -n --headless -c 'normal! Goadded line' -c wq"

  # Act
  run "$LAUNCHER" -C "$REPO" src/old.ts

  # Assert
  [ "$status" -eq 0 ]
  assert_contains "$output" "+++ b/src/old.ts"
  assert_contains "$output" "+added line"
  [ "$(cat "$REPO/src/old.ts")" = $'old\nadded line' ]
}

@test "when the user quits without writing, it should print nothing" {
  # Arrange
  export NVIM_POPUP_NVIM="nvim --clean -n --headless -c 'normal! Goadded line' -c 'q!'"

  # Act
  run "$LAUNCHER" -C "$REPO" src/old.ts

  # Assert
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ "$(cat "$REPO/src/old.ts")" = "old" ]
}

@test "when the popup opens, it should be centred below the status bar on the client of the Claude pane" {
  # Arrange
  export NVIM_POPUP_NVIM="nvim --clean -n --headless -c q"

  # Act
  run "$LAUNCHER" -C "$REPO" src/old.ts

  # Assert
  local popup_call
  popup_call="$(grep '^display-popup' "$TMUX_LOG")"
  assert_contains "$popup_call" "-E"
  assert_contains "$popup_call" "-w 154 -h 40 -x 2 -y 42"
  assert_contains "$popup_call" "-c /dev/fake-tty"
  assert_contains "$popup_call" "-d $REPO"
}

@test "when the screen size cannot be read, the popup should fall back to 98% centred by tmux" {
  # Arrange
  export NVIM_POPUP_NVIM="nvim --clean -n --headless -c q"
  sed -i '' 's/\*client_width\*) printf .*;;/*client_width*) ;;/' "$FAKE_BIN/tmux"

  # Act
  run "$LAUNCHER" -C "$REPO" src/old.ts

  # Assert
  assert_contains "$(grep '^display-popup' "$TMUX_LOG")" "-w 98% -h 98%"
}

@test "when no tmux pane is known, it should fail with a clear message" {
  # Arrange
  unset NVIM_POPUP_PANE TMUX_PANE

  # Act
  run "$LAUNCHER" -C "$REPO" src/old.ts

  # Assert
  [ "$status" -eq 2 ]
  assert_contains "$output" "not running inside tmux"
}

@test "when no client is attached to the session, it should fail with a clear message" {
  # Arrange
  export FAKE_NO_CLIENT=1

  # Act
  run "$LAUNCHER" -C "$REPO" src/old.ts

  # Assert
  [ "$status" -eq 2 ]
  assert_contains "$output" "no tmux client"
}

@test "when the working dir does not exist, it should fail with a clear message" {
  # Arrange
  local missing="$BATS_TEST_TMPDIR/nope"

  # Act
  run "$LAUNCHER" -C "$missing" src/old.ts

  # Assert
  [ "$status" -eq 2 ]
  assert_contains "$output" "working dir"
}

@test "when no files are given and the user picks one in the picker, it should open that file" {
  # Arrange
  export NVIM_POPUP_FZF="$FAKE_BIN/fzf"
  printf '#!/usr/bin/env bash\ncat >"$BATS_TEST_TMPDIR/fzf.in"\nprintf "ai\\tsrc/mid.ts\\n"\n' >"$FAKE_BIN/fzf"
  chmod +x "$FAKE_BIN/fzf"
  export BATS_TEST_TMPDIR
  export NVIM_POPUP_NVIM="nvim --clean -n --headless -c 'normal! Goedited' -c wq"

  # Act
  run "$LAUNCHER" -C "$REPO" -c src/mid.ts

  # Assert
  [ "$status" -eq 0 ]
  [ "$(head -1 "$BATS_TEST_TMPDIR/fzf.in")" = $'ai\tsrc/mid.ts' ]
  assert_contains "$output" "+++ b/src/mid.ts"
  assert_contains "$output" "+edited"
}

@test "when no files are given and the user escapes the picker, it should print nothing" {
  # Arrange
  export NVIM_POPUP_FZF="$FAKE_BIN/fzf"
  printf '#!/usr/bin/env bash\ncat >/dev/null\nexit 130\n' >"$FAKE_BIN/fzf"
  chmod +x "$FAKE_BIN/fzf"
  export NVIM_POPUP_NVIM="false"

  # Act
  run "$LAUNCHER" -C "$REPO"

  # Assert
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "when the picker is shown, it should be single-select with a preview and esc to quit" {
  # Arrange
  export NVIM_POPUP_FZF="$FAKE_BIN/fzf"
  printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$@" >"$BATS_TEST_TMPDIR/fzf.args"\ncat >/dev/null\nexit 130\n' >"$FAKE_BIN/fzf"
  chmod +x "$FAKE_BIN/fzf"
  export BATS_TEST_TMPDIR

  # Act
  run "$LAUNCHER" -C "$REPO"

  # Assert
  local args
  args="$(cat "$BATS_TEST_TMPDIR/fzf.args")"
  assert_contains "$args" "--preview"
  refute_contains "$args" "--multi"
  assert_contains "$args" "esc:abort"
}

@test "when the popup never starts (e.g. another popup is already open), it should fail instead of reporting no changes" {
  # Arrange
  printf '#!/usr/bin/env bash\ncase "$1" in display-message) printf "s\\t\\n" ;; list-clients) printf "1\\ts\\t\\t/dev/x\\n" ;; esac\nexit 0\n' >"$FAKE_BIN/tmux"

  # Act
  run "$LAUNCHER" -C "$REPO" src/old.ts

  # Assert
  [ "$status" -eq 2 ]
  assert_contains "$output" "popup did not open"
}

@test "when several files are opened, nvim should hold only the first so :q closes the popup" {
  # Arrange
  export NVIM_POPUP_NVIM="nvim --clean -n --headless -c 'lua io.stdout:write(\"ARGC=\" .. vim.fn.argc() .. \"\\n\")' -c 'qa!'"

  # Act
  run "$LAUNCHER" -C "$REPO" src/old.ts src/mid.ts

  # Assert
  [ "$status" -eq 0 ]
  assert_contains "$output" "ARGC=1"
}

@test "when several files are opened and the user edits the second, the diff should include it" {
  # Arrange
  export NVIM_POPUP_NVIM="nvim --clean -n --headless -c 'e src/mid.ts' -c 'normal! Gosecond file' -c wq -c 'qa!'"

  # Act
  run "$LAUNCHER" -C "$REPO" src/old.ts src/mid.ts

  # Assert
  assert_contains "$output" "+++ b/src/mid.ts"
  assert_contains "$output" "+second file"
}

@test "when a file name contains tmux format characters, the popup title should not run them" {
  # Arrange
  export NVIM_POPUP_NVIM="nvim --clean -n --headless -c q"

  # Act
  run "$LAUNCHER" -C "$REPO" '#(touch pwned).md'

  # Assert
  assert_contains "$(grep '^display-popup' "$TMUX_LOG")" "##(touch pwned).md"
}

@test "when the working dir contains tmux format characters, the popup should still start in it" {
  # Arrange
  local odd="$BATS_TEST_TMPDIR/C#Sharp"
  mkdir -p "$odd"
  printf 'x\n' >"$odd/a.cs"
  export NVIM_POPUP_NVIM="nvim --clean -n --headless -c 'normal! Goy' -c wq"
  # Fake tmux ignores -d here, like real tmux would when it mangles the path.
  sed -i '' 's/-d) dir="\$2"; shift 2 ;;/-d) shift 2 ;;/' "$FAKE_BIN/tmux"

  # Act
  run "$LAUNCHER" -C "$odd" a.cs

  # Assert
  [ "$status" -eq 0 ]
  assert_contains "$output" "--- a/a.cs"
  assert_contains "$output" "+y"
}

@test "when nvim cannot start, it should fail instead of reporting no changes" {
  # Arrange
  export NVIM_POPUP_NVIM="$BATS_TEST_TMPDIR/no-such-nvim"

  # Act
  run "$LAUNCHER" -C "$REPO" src/old.ts

  # Assert
  [ "$status" -eq 1 ]
  assert_contains "$output" "nvim failed to start"
}

@test "when the nvim path has a space, it should still open nvim" {
  # Arrange
  mkdir -p "$BATS_TEST_TMPDIR/my bin"
  local real_nvim
  real_nvim="$(command -v nvim)"
  printf '#!/usr/bin/env bash\nexec "%s" --clean -n --headless -c "normal! Goz" -c wq "$@"\n' "$real_nvim" >"$BATS_TEST_TMPDIR/my bin/nvim"
  chmod +x "$BATS_TEST_TMPDIR/my bin/nvim"
  unset NVIM_POPUP_NVIM
  export PATH="$BATS_TEST_TMPDIR/my bin:$PATH"

  # Act
  run "$LAUNCHER" -C "$REPO" src/old.ts

  # Assert
  [ "$status" -eq 0 ]
  assert_contains "$output" "+z"
}

@test "when the Claude pane's session is grouped, it should find the client viewing the group" {
  # Arrange
  cat >"$FAKE_BIN/tmux" <<'FAKE'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$TMUX_LOG"
case "$1" in
  display-message) printf 'grp2\tgrp\n' ;;
  list-clients) printf '100\tother\t\t/dev/other\n200\tmain\tgrp\t/dev/grouped\n' ;;
  display-popup) exit 0 ;;
esac
FAKE

  # Act
  run "$LAUNCHER" -C "$REPO" src/old.ts

  # Assert
  assert_contains "$(grep '^display-popup' "$TMUX_LOG")" "-c /dev/grouped"
}

@test "when the working dir starts with a dash or CDPATH is set, it should still resolve it" {
  # Arrange
  mkdir -p "$BATS_TEST_TMPDIR/-dash"
  printf 'x\n' >"$BATS_TEST_TMPDIR/-dash/f.txt"
  export CDPATH="$BATS_TEST_TMPDIR"
  export NVIM_POPUP_NVIM="nvim --clean -n --headless -c 'normal! Gow' -c wq"
  cd "$BATS_TEST_TMPDIR"

  # Act
  run "$LAUNCHER" -C -dash f.txt

  # Assert
  [ "$status" -eq 0 ]
  assert_contains "$output" "+++ b/f.txt"
}

@test "when asked for help, it should print only the usage" {
  # Arrange
  local flag=-h

  # Act
  run "$LAUNCHER" "$flag"

  # Assert
  [ "$status" -eq 0 ]
  refute_contains "$output" "set -uo"
}

@test "when the picker itself errors, it should fail instead of looking like a cancel" {
  # Arrange
  export NVIM_POPUP_FZF="$FAKE_BIN/fzf"
  printf '#!/usr/bin/env bash\ncat >/dev/null\necho "fzf: bad option" >&2\nexit 2\n' >"$FAKE_BIN/fzf"
  chmod +x "$FAKE_BIN/fzf"

  # Act
  run "$LAUNCHER" -C "$REPO"

  # Assert
  [ "$status" -eq 1 ]
  assert_contains "$output" "picker failed"
}

@test "when several tmux clients view the session, it should open on the most recently used one" {
  # Arrange
  cat >"$FAKE_BIN/tmux" <<'FAKE'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$TMUX_LOG"
case "$1" in
  display-message) printf 'fake-session\t\n' ;;
  list-clients) printf '200\tfake-session\t\t/dev/a\n900\tfake-session\t\t/dev/b\n500\tfake-session\t\t/dev/c\n' ;;
  display-popup) exit 0 ;;
esac
FAKE

  # Act
  run "$LAUNCHER" -C "$REPO" src/old.ts

  # Assert
  assert_contains "$(grep '^display-popup' "$TMUX_LOG")" "-c /dev/b"
}

@test "when given an unknown option, it should fail with a clear message" {
  # Arrange
  local bad=--frobnicate

  # Act
  run "$LAUNCHER" "$bad"

  # Assert
  [ "$status" -eq 2 ]
  assert_contains "$output" "unknown option"
}

@test "when -c has no file after it, it should fail with a clear message" {
  # Arrange
  local dir="$REPO"

  # Act
  run "$LAUNCHER" -C "$dir" -c

  # Assert
  [ "$status" -eq 2 ]
  assert_contains "$output" "-c needs a file"
}

@test "when the popup closes, it should leave no temp files behind" {
  # Arrange
  export TMPDIR="$BATS_TEST_TMPDIR/tmp"
  mkdir -p "$TMPDIR"
  export NVIM_POPUP_NVIM="nvim --clean -n --headless -c q"

  # Act
  run "$LAUNCHER" -C "$REPO" src/old.ts

  # Assert
  [ "$status" -eq 0 ]
  [ -z "$(ls -d "$TMPDIR"/nvim-popup.* 2>/dev/null)" ]
}
