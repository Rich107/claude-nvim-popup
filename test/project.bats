#!/usr/bin/env bats
# Project mode: whole-project snapshots (git tree via a throwaway index),
# the --project launcher flag, the per-pane inbox, and the prompt hook.

load helpers

setup() {
  make_repo
  # shellcheck source=../lib/nvim-popup.sh
  source "$LIB"
  HOOK="$SKILL_DIR/bin/nvim-popup-hook"
  export NVIM_POPUP_INBOX="$BATS_TEST_TMPDIR/inbox"

  FAKE_BIN="$BATS_TEST_TMPDIR/bin"
  mkdir -p "$FAKE_BIN"
  TMUX_LOG="$BATS_TEST_TMPDIR/tmux.log"
  export TMUX_LOG
  cat >"$FAKE_BIN/tmux" <<'FAKE'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$TMUX_LOG"
case "$1" in
  display-message) [ "$2" = "-p" ] && printf 'fake-session\t\n' ;;
  list-clients) printf '100\tfake-session\t\t/dev/fake-tty\n' ;;
  display-popup)
    shift
    while [ $# -gt 1 ]; do
      case "$1" in
        -e) export "$2"; shift 2 ;;
        -E) shift ;;
        *) shift 2 ;;
      esac
    done
    sh -c "$1"
    ;;
esac
FAKE
  chmod +x "$FAKE_BIN/tmux"
  export NVIM_POPUP_TMUX="$FAKE_BIN/tmux"
  export NVIM_POPUP_PANE="%42"
}

# ------------------------------------------------------------ snapshots

@test "when nothing in the project changes, the project diff should be empty" {
  # Arrange
  local before
  before="$(np_project_snapshot "$REPO")"

  # Act
  run np_project_diff "$REPO" "$before" "$(np_project_snapshot "$REPO")"

  # Assert
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "when the user edits a committed file, the project diff should show it" {
  # Arrange
  local before
  before="$(np_project_snapshot "$REPO")"
  printf 'old\nchanged\n' >"$REPO/src/old.ts"

  # Act
  run np_project_diff "$REPO" "$before" "$(np_project_snapshot "$REPO")"

  # Assert
  assert_contains "$output" "+++ b/src/old.ts"
  assert_contains "$output" "+changed"
}

@test "when the user creates a new file, the project diff should show it as new" {
  # Arrange
  local before
  before="$(np_project_snapshot "$REPO")"
  printf 'hi\n' >"$REPO/src/brand-new.ts"

  # Act
  run np_project_diff "$REPO" "$before" "$(np_project_snapshot "$REPO")"

  # Assert
  assert_contains "$output" "new file"
  assert_contains "$output" "+++ b/src/brand-new.ts"
}

@test "when the user edits a file that was already uncommitted, only the new edit should show" {
  # Arrange
  local before
  before="$(np_project_snapshot "$REPO")"
  printf 'mid\nuser line\n' >"$REPO/src/mid.ts"

  # Act
  run np_project_diff "$REPO" "$before" "$(np_project_snapshot "$REPO")"

  # Assert
  assert_contains "$output" "+user line"
  refute_contains "$output" "+mid"
}

@test "when the user deletes a file, the project diff should show it as deleted" {
  # Arrange
  local before
  before="$(np_project_snapshot "$REPO")"
  rm "$REPO/src/old.ts"

  # Act
  run np_project_diff "$REPO" "$before" "$(np_project_snapshot "$REPO")"

  # Assert
  assert_contains "$output" "deleted file"
}

@test "when the user changes a git-ignored file, the project diff should leave it out" {
  # Arrange
  local before
  before="$(np_project_snapshot "$REPO")"
  printf 'more\n' >>"$REPO/debug.log"

  # Act
  run np_project_diff "$REPO" "$before" "$(np_project_snapshot "$REPO")"

  # Assert
  [ -z "$output" ]
}

@test "when snapshots are taken, the user's own staged changes should be left exactly as they were" {
  # Arrange
  printf 'staged\n' >>"$REPO/src/old.ts"
  git -C "$REPO" add src/old.ts
  local staged_before
  staged_before="$(git -C "$REPO" diff --cached)"

  # Act
  np_project_snapshot "$REPO" >/dev/null

  # Assert
  [ "$(git -C "$REPO" diff --cached)" = "$staged_before" ]
  [ -z "$(git -C "$REPO" status --porcelain -- src/mid.ts | grep '^A')" ]
}

# ------------------------------------------------------------ launcher

@test "when opened in project mode, nvim should start on the project root" {
  # Arrange
  export NVIM_POPUP_NVIM="nvim --clean -n --headless -c 'lua io.stdout:write(\"ARGV=\" .. table.concat(vim.fn.argv(), \",\") .. \"\\n\")' -c 'qa!'"

  # Act
  run "$LAUNCHER" --project -C "$REPO"

  # Assert
  [ "$status" -eq 0 ]
  assert_contains "$output" "ARGV=."
}

@test "when the user edits several files in project mode, it should print one diff covering them all" {
  # Arrange
  export NVIM_POPUP_NVIM="nvim --clean -n --headless -c 'e src/old.ts' -c 'normal! Goone' -c w -c 'e src/mid.ts' -c 'normal! Gotwo' -c w -c 'qa!'"

  # Act
  run "$LAUNCHER" --project -C "$REPO"

  # Assert
  [ "$status" -eq 0 ]
  assert_contains "$output" "+one"
  assert_contains "$output" "+two"
}

@test "when the user changes nothing in project mode, it should print nothing" {
  # Arrange
  export NVIM_POPUP_NVIM="nvim --clean -n --headless -c 'qa!'"

  # Act
  run "$LAUNCHER" --project -C "$REPO"

  # Assert
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "when project mode is used outside a git repo, it should fail with a clear message" {
  # Arrange
  local plain="$BATS_TEST_TMPDIR/plain"
  mkdir -p "$plain"

  # Act
  run "$LAUNCHER" --project -C "$plain"

  # Assert
  [ "$status" -eq 2 ]
  assert_contains "$output" "git repo"
}

@test "when project mode is given file names too, it should fail with a clear message" {
  # Arrange
  local file=src/old.ts

  # Act
  run "$LAUNCHER" --project -C "$REPO" "$file"

  # Assert
  [ "$status" -eq 2 ]
  assert_contains "$output" "--project takes no files"
}

# ------------------------------------------------------------ inbox

@test "when opened from the tmux key and the user edits, the diff should be saved for that pane, not printed" {
  # Arrange
  export NVIM_POPUP_NVIM="nvim --clean -n --headless -c 'e src/old.ts' -c 'normal! Gokey edit' -c wq"

  # Act
  run "$LAUNCHER" --project --inbox -C "$REPO"

  # Assert
  [ "$status" -eq 0 ]
  refute_contains "$output" "+key edit"
  assert_contains "$(cat "$NVIM_POPUP_INBOX/42.diff")" "+key edit"
}

@test "when opened from the tmux key and nothing changes, nothing should be saved" {
  # Arrange
  export NVIM_POPUP_NVIM="nvim --clean -n --headless -c 'qa!'"

  # Act
  run "$LAUNCHER" --project --inbox -C "$REPO"

  # Assert
  [ "$status" -eq 0 ]
  [ ! -e "$NVIM_POPUP_INBOX/42.diff" ]
}

@test "when the tmux key is used twice before the next prompt, both diffs should be kept" {
  # Arrange
  export NVIM_POPUP_NVIM="nvim --clean -n --headless -c 'e src/old.ts' -c 'normal! Gofirst' -c wq"
  "$LAUNCHER" --project --inbox -C "$REPO"
  export NVIM_POPUP_NVIM="nvim --clean -n --headless -c 'e src/old.ts' -c 'normal! Gosecond' -c wq"

  # Act
  run "$LAUNCHER" --project --inbox -C "$REPO"

  # Assert
  assert_contains "$(cat "$NVIM_POPUP_INBOX/42.diff")" "+first"
  assert_contains "$(cat "$NVIM_POPUP_INBOX/42.diff")" "+second"
}

@test "when the tmux key run fails, it should tell the user in tmux since nobody reads its output" {
  # Arrange
  local plain="$BATS_TEST_TMPDIR/plain"
  mkdir -p "$plain"

  # Act
  run "$LAUNCHER" --project --inbox -C "$plain"

  # Assert
  [ "$status" -eq 2 ]
  assert_contains "$(grep '^display-message -d' "$TMUX_LOG")" "git repo"
}

# ------------------------------------------------------------ hook

@test "when the user sends a prompt and the pane has saved edits, the hook should add them to the context once" {
  # Arrange
  mkdir -p "$NVIM_POPUP_INBOX"
  printf -- '--- a/src/old.ts\n+++ b/src/old.ts\n+from popup\n' >"$NVIM_POPUP_INBOX/42.diff"
  export TMUX_PANE="%42"

  # Act
  run "$HOOK" </dev/null

  # Assert
  [ "$status" -eq 0 ]
  assert_contains "$output" "nvim"
  assert_contains "$output" "+from popup"
  [ ! -e "$NVIM_POPUP_INBOX/42.diff" ]
}

@test "when the user sends a prompt and the pane has no saved edits, the hook should add nothing" {
  # Arrange
  export TMUX_PANE="%42"

  # Act
  run "$HOOK" </dev/null

  # Assert
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "when the edits were saved for another pane, the hook should leave them alone" {
  # Arrange
  mkdir -p "$NVIM_POPUP_INBOX"
  printf '+other\n' >"$NVIM_POPUP_INBOX/7.diff"
  export TMUX_PANE="%42"

  # Act
  run "$HOOK" </dev/null

  # Assert
  [ -z "$output" ]
  [ -e "$NVIM_POPUP_INBOX/7.diff" ]
}

@test "when Claude is not running in tmux, the hook should add nothing" {
  # Arrange
  unset TMUX_PANE

  # Act
  run "$HOOK" </dev/null

  # Assert
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "when the saved edits are too big for a hook message, the hook should point Claude at the full diff file" {
  # Arrange
  mkdir -p "$NVIM_POPUP_INBOX"
  local i
  for i in $(seq 1 2000); do printf '+line %s of a big change\n' "$i"; done >"$NVIM_POPUP_INBOX/42.diff"
  export TMUX_PANE="%42"

  # Act
  run "$HOOK" </dev/null

  # Assert
  [ "$status" -eq 0 ]
  [ "${#output}" -lt 10000 ]
  assert_contains "$output" "Read it in full"
  local path
  path="$(printf '%s\n' "$output" | grep -o '/[^ ]*\.diff' | head -1)"
  [ -f "$path" ]
  assert_contains "$(cat "$path")" "+line 2000 of a big change"
}
