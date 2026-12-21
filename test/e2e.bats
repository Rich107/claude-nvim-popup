#!/usr/bin/env bats
# End-to-end: a real, isolated tmux server (-L) with a real pty client, so
# keystrokes reach the popup exactly as if typed. Keys are appended to a file
# that `tail -f` pipes into the client (`script` rejects fifos on macOS).
# Real nvim (--clean) and real fzf run inside the popup.

load helpers

setup() {
  make_repo
  unset TMUX
  SOCK="nvim-popup-e2e-$$-$BATS_TEST_NUMBER"
  export NVIM_POPUP_TMUX="tmux -L $SOCK"
  export TMPDIR="$BATS_TEST_TMPDIR/tmp"
  mkdir -p "$TMPDIR"
  tmux -L "$SOCK" -f /dev/null new -d -s e2e -x 160 -y 48
  tmux -L "$SOCK" set -g escape-time 0
  export NVIM_POPUP_PANE="$(tmux -L "$SOCK" display -p -t e2e '#{pane_id}')"

  KEYS="$BATS_TEST_TMPDIR/keys"
  : >"$KEYS"
  tail -n +1 -f "$KEYS" 3>&- |
    TERM=xterm-256color script -q /dev/null tmux -L "$SOCK" attach -t e2e \
      >"$BATS_TEST_TMPDIR/client.log" 2>&1 3>&- &
  wait_for 'tmux -L "$SOCK" list-clients | grep -q attached'

  OUT="$BATS_TEST_TMPDIR/out"
  # nvim drops this file once it has started, so keys are only typed when
  # nvim can receive them.
  READY="$BATS_TEST_TMPDIR/nvim-ready"
  export NVIM_POPUP_NVIM="nvim --clean -n --cmd \"au VimEnter * call writefile([], '$READY')\""
}

teardown() {
  [ -n "${LAUNCHER_PID:-}" ] && kill "$LAUNCHER_PID" 2>/dev/null
  tmux -L "$SOCK" kill-server 2>/dev/null || true
  pkill -f "tail -n \+1 -f $KEYS" 2>/dev/null || true
}

# wait_for <shell condition> — poll up to E2E_WAIT_SECONDS (default 10s).
wait_for() {
  local i
  for i in $(seq 1 $((${E2E_WAIT_SECONDS:-10} * 10))); do
    eval "$1" && return 0
    sleep 0.1
  done
  echo "timed out waiting for: $1" >&2
  return 1
}

type_keys() { printf '%b' "$1" >>"$KEYS"; sleep 0.4; }

# Start the launcher in the background and wait until nvim (file given) or
# fzf (picker) is actually running inside the popup.
start_launcher() {
  "$LAUNCHER" "$@" >"$OUT" 2>&1 3>&- &
  LAUNCHER_PID=$!
  wait_for '[ -e "$READY" ] || pgrep -f "fzf --delimiter" >/dev/null'
  sleep 0.3
}

wait_nvim_ready() {
  wait_for '[ -e "$READY" ]'
  sleep 0.3
}

launcher_running() { kill -0 "$LAUNCHER_PID" 2>/dev/null; }

wait_launcher_done() {
  wait_for '! launcher_running'
  wait "$LAUNCHER_PID" || true
  LAUNCHER_PID=
}

@test "when the user presses esc in nvim, the popup should stay open" {
  # Arrange
  start_launcher -C "$REPO" src/old.ts

  # Act
  type_keys '\033'
  type_keys 'i\033'
  sleep 0.5

  # Assert
  launcher_running
}

@test "when the user edits and saves with :wq, the popup should close and print the diff" {
  # Arrange
  start_launcher -C "$REPO" src/old.ts

  # Act
  type_keys 'Gofrom the user\033'
  type_keys ':wq\r'
  wait_launcher_done

  # Assert
  run cat "$OUT"
  assert_contains "$output" "+++ b/src/old.ts"
  assert_contains "$output" "+from the user"
}

@test "when the user closes with :q and no changes, it should print nothing" {
  # Arrange
  start_launcher -C "$REPO" src/old.ts

  # Act
  type_keys ':q\r'
  wait_launcher_done

  # Assert
  [ ! -s "$OUT" ]
}

@test "when the user saves twice, the diff should cover both edits against the original" {
  # Arrange
  start_launcher -C "$REPO" src/old.ts

  # Act
  type_keys 'Gofirst\033:w\r'
  type_keys 'Gosecond\033:wq\r'
  wait_launcher_done

  # Assert
  run cat "$OUT"
  assert_contains "$output" "+first"
  assert_contains "$output" "+second"
}

@test "when no file is given and the user presses esc in the picker, the popup should close with nothing" {
  # Arrange
  start_launcher -C "$REPO" -c src/mid.ts

  # Act
  type_keys '\033'
  wait_launcher_done

  # Assert
  [ ! -s "$OUT" ]
}

@test "when no file is given and the user picks the AI file, it should open it in nvim" {
  # Arrange
  start_launcher -C "$REPO" -c src/mid.ts

  # Act
  type_keys '\r'
  wait_nvim_ready
  type_keys 'Gopicked\033:wq\r'
  wait_launcher_done

  # Assert
  run cat "$OUT"
  assert_contains "$output" "+++ b/src/mid.ts"
  assert_contains "$output" "+picked"
}

@test "when Claude stops the task while nvim is open, the popup should close too" {
  # Arrange
  start_launcher -C "$REPO" src/old.ts
  local state
  state="$(ls -d "$TMPDIR"/nvim-popup.*)"

  # Act
  kill -TERM "$LAUNCHER_PID"
  wait_launcher_done

  # Assert
  wait_for '! pgrep -f "NVIM_POPUP_STATE=$state" >/dev/null && ! pgrep -f "$READY" >/dev/null'
}

@test "when a popup is already open, a second launch should fail instead of reporting no changes" {
  # Arrange
  start_launcher -C "$REPO" src/old.ts
  local first_pid="$LAUNCHER_PID"

  # Act
  run "$LAUNCHER" -C "$REPO" src/mid.ts

  # Assert
  [ "$status" -eq 2 ]
  assert_contains "$output" "popup did not open"
  LAUNCHER_PID="$first_pid"
}

@test "when the user opens the project and edits two files, closing nvim should print both changes" {
  # Arrange
  start_launcher --project -C "$REPO"

  # Act
  type_keys ':e src/mid.ts\r'
  type_keys 'Gomid edit\033:w\r'
  type_keys ':e src/old.ts\r'
  type_keys 'Goold edit\033:w\r'
  type_keys ':qa\r'
  wait_launcher_done

  # Assert
  run cat "$OUT"
  assert_contains "$output" "+mid edit"
  assert_contains "$output" "+old edit"
}

@test "when the user edits the project from the tmux key, their next prompt in that pane should carry the change" {
  # Arrange
  export NVIM_POPUP_INBOX="$BATS_TEST_TMPDIR/inbox"
  start_launcher --project --inbox -C "$REPO"
  type_keys ':e src/old.ts\r'
  type_keys 'Gofrom the key\033:wq\r'
  wait_launcher_done

  # Act
  run env TMUX_PANE="$NVIM_POPUP_PANE" "$SKILL_DIR/bin/nvim-popup-hook" </dev/null

  # Assert
  assert_contains "$output" "+from the key"
  [ ! -s "$OUT" ]
}

@test "when the user reviews uncommitted changes in the plain diff view, :q should close the popup with nothing to report" {
  # Arrange
  export NVIM_POPUP_DIFF_UI=builtin
  printf 'old\nchanged\n' >"$REPO/src/old.ts"
  start_launcher --diff -C "$REPO"

  # Act
  type_keys ']q'
  type_keys ':q\r'
  wait_launcher_done

  # Assert
  [ ! -s "$OUT" ]
}

@test "when the user closes diffview in the popup, the popup should close" {
  # Arrange
  local lazy="$HOME/.local/share/nvim/lazy"
  [ -d "$lazy/diffview.nvim" ] && [ -d "$lazy/plenary.nvim" ] || skip "diffview.nvim not installed"
  export NVIM_POPUP_NVIM="$NVIM_POPUP_NVIM --cmd 'set rtp^=$lazy/plenary.nvim,$lazy/diffview.nvim'"
  export NVIM_POPUP_DIFF_UI=auto
  printf 'old\nchanged\n' >"$REPO/src/old.ts"
  start_launcher --diff -C "$REPO"
  sleep 1

  # Act
  type_keys ':DiffviewClose\r'
  wait_launcher_done

  # Assert
  [ ! -s "$OUT" ]
}
