#!/usr/bin/env bats
# Unit tests for lib/nvim-popup.sh: picker candidates, snapshots and diffs.

load helpers

setup() {
  make_repo
  # shellcheck source=../lib/nvim-popup.sh
  source "$LIB"
}

# ---------------------------------------------------------------- candidates

@test "when the AI passes candidates, they should be listed first in the order given" {
  # Arrange
  local ai=(src/mid.ts src/old.ts)

  # Act
  run np_candidates "$REPO" 25 "${ai[@]}"

  # Assert
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = $'ai\tsrc/mid.ts' ]
  [ "${lines[1]}" = $'ai\tsrc/old.ts' ]
}

@test "when no files come from the conversation, it should list the most recently edited files first" {
  # Arrange
  # (setup made src/new.ts newest, then src/mid.ts)

  # Act
  run np_candidates "$REPO" 25

  # Assert
  [ "${lines[0]}" = $'recent\tsrc/new.ts' ]
  [ "${lines[1]}" = $'recent\tsrc/mid.ts' ]
}

@test "when a file was passed by the AI, it should not appear again under recent" {
  # Arrange
  local ai_file=src/new.ts

  # Act
  run np_candidates "$REPO" 25 "$ai_file"

  # Assert
  [ "$(printf '%s\n' "$output" | grep -c 'src/new.ts')" -eq 1 ]
  [ "${lines[0]}" = $'ai\tsrc/new.ts' ]
}

@test "when the repo has git-ignored files, they should be left out" {
  # Arrange
  # (setup made debug.log, ignored by *.log)

  # Act
  run np_candidates "$REPO" 25

  # Assert
  refute_contains "$output" "debug.log"
}

@test "when there are more files than the limit, it should stop at the limit" {
  # Arrange
  for i in $(seq 1 30); do printf 'x\n' >"$REPO/src/f$i.ts"; done

  # Act
  run np_candidates "$REPO" 25 src/old.ts

  # Assert
  [ "${#lines[@]}" -eq 25 ]
  [ "${lines[0]}" = $'ai\tsrc/old.ts' ]
}

@test "when the AI passes an absolute path inside the working dir, it should be shown relative" {
  # Arrange
  local abs="$REPO/src/mid.ts"

  # Act
  run np_candidates "$REPO" 25 "$abs"

  # Assert
  [ "${lines[0]}" = $'ai\tsrc/mid.ts' ]
}

@test "when the AI passes a file that does not exist, it should be dropped" {
  # Arrange
  local missing=src/missing.ts

  # Act
  run np_candidates "$REPO" 25 "$missing" src/mid.ts

  # Assert
  refute_contains "$output" "missing.ts"
  [ "${lines[0]}" = $'ai\tsrc/mid.ts' ]
}

@test "when the working dir is not a git repo, it should still list files newest first" {
  # Arrange
  local plain="$BATS_TEST_TMPDIR/plain"
  mkdir -p "$plain"
  printf 'a\n' >"$plain/a.md"
  printf 'b\n' >"$plain/b.md"
  touch -t 202601010000 "$plain/a.md"
  touch -t 202602010000 "$plain/b.md"

  # Act
  run np_candidates "$plain" 25

  # Assert
  [ "${lines[0]}" = $'recent\tb.md' ]
  [ "${lines[1]}" = $'recent\ta.md' ]
}

# ---------------------------------------------------------- snapshot + diff

@test "when the user saves no changes, the diff should be empty" {
  # Arrange
  local state="$BATS_TEST_TMPDIR/state"
  np_snapshot "$state" "$REPO" src/old.ts

  # Act
  run np_diff "$state"

  # Assert
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "when the user writes the file without changing it, the diff should be empty" {
  # Arrange
  local state="$BATS_TEST_TMPDIR/state"
  np_snapshot "$state" "$REPO" src/old.ts
  printf 'old\n' >"$REPO/src/old.ts"

  # Act
  run np_diff "$state"

  # Assert
  [ -z "$output" ]
}

@test "when the user changes a file, it should return a unified diff with repo-relative labels" {
  # Arrange
  local state="$BATS_TEST_TMPDIR/state"
  np_snapshot "$state" "$REPO" src/old.ts
  printf 'old\nadded by user\n' >"$REPO/src/old.ts"

  # Act
  run np_diff "$state"

  # Assert
  assert_contains "$output" "--- a/src/old.ts"
  assert_contains "$output" "+++ b/src/old.ts"
  assert_contains "$output" "+added by user"
}

@test "when only one of two files changes, the diff should mention only that file" {
  # Arrange
  local state="$BATS_TEST_TMPDIR/state"
  np_snapshot "$state" "$REPO" src/old.ts src/mid.ts
  printf 'changed\n' >"$REPO/src/mid.ts"

  # Act
  run np_diff "$state"

  # Assert
  assert_contains "$output" "src/mid.ts"
  refute_contains "$output" "src/old.ts"
}

@test "when the user creates a file that did not exist, the diff should show it as new" {
  # Arrange
  local state="$BATS_TEST_TMPDIR/state"
  np_snapshot "$state" "$REPO" src/brand-new.ts
  printf 'hello\n' >"$REPO/src/brand-new.ts"

  # Act
  run np_diff "$state"

  # Assert
  assert_contains "$output" "--- /dev/null"
  assert_contains "$output" "+++ b/src/brand-new.ts"
  assert_contains "$output" "+hello"
}

@test "when the file path has spaces, the snapshot and diff should still work" {
  # Arrange
  local state="$BATS_TEST_TMPDIR/state"
  printf 'one\n' >"$REPO/src/with space.ts"
  np_snapshot "$state" "$REPO" "src/with space.ts"
  printf 'two\n' >"$REPO/src/with space.ts"

  # Act
  run np_diff "$state"

  # Assert
  assert_contains "$output" "+two"
}

# --------------------------------------------------------------- nvim args

@test "when one file is opened, nvim should not touch harpoon" {
  # Arrange
  local file=src/old.ts

  # Act
  run np_nvim_args "$file"

  # Assert
  [ -z "$output" ]
}

@test "when several files are opened, they should go to the front of the harpoon list so slots 1-4 reach them" {
  # Arrange
  local first=src/old.ts second=src/mid.ts

  # Act
  run np_nvim_args "$first" "$second"

  # Assert
  assert_contains "$output" "harpoon"
  assert_contains "$output" "prepend"
  refute_contains "$output" "list:add"
}

@test "when a file name contains Lua syntax, it should never be spliced into the nvim command" {
  # Arrange
  local hostile="x]==]}) os.exit(1) --.ts"

  # Act
  run np_nvim_args src/old.ts "$hostile"

  # Assert
  refute_contains "$output" "os.exit"
  refute_contains "$output" "src/old.ts"
}

@test "when several files are opened by absolute path, harpoon should get paths relative to the working dir" {
  # Arrange
  local abs="$REPO/src/old.ts"

  # Act
  run np_harpoon_list "$REPO" "$abs" ./src/mid.ts

  # Assert
  [ "${lines[0]}" = "src/old.ts" ]
  [ "${lines[1]}" = "src/mid.ts" ]
}

@test "when the user has uncommitted changes, those files should be listed before other recent files" {
  # Arrange
  git -C "$REPO" add -A
  git -C "$REPO" -c user.email=t@t -c user.name=t commit -qm all
  printf 'dirty\n' >>"$REPO/src/old.ts"
  touch -t 202501010000 "$REPO/src/old.ts"

  # Act
  run np_candidates "$REPO" 25

  # Assert
  [ "${lines[0]}" = $'recent\tsrc/old.ts' ]
  [ "${lines[1]}" = $'recent\tsrc/new.ts' ]
}

@test "when the repo holds a nested git repo, the picker should not offer its directory" {
  # Arrange
  mkdir -p "$REPO/nested"
  git -C "$REPO/nested" init -q

  # Act
  run np_candidates "$REPO" 25

  # Assert
  refute_contains "$output" "nested"
}

@test "when CDPATH is set, the recent file list should still come from the working dir" {
  # Arrange
  export CDPATH="$BATS_TEST_TMPDIR"

  # Act
  run np_candidates "$REPO" 25

  # Assert
  [ "${lines[0]}" = $'recent\tsrc/new.ts' ]
}

@test "when the conversation names more than 25 files, it should show exactly the first 25 of them" {
  # Arrange
  local ai=() i
  for i in $(seq 1 30); do printf 'x\n' >"$REPO/src/ai$i.ts"; ai+=("src/ai$i.ts"); done

  # Act
  run np_candidates "$REPO" 25 "${ai[@]}"

  # Assert
  [ "${#lines[@]}" -eq 25 ]
  [ "${lines[24]}" = $'ai\tsrc/ai25.ts' ]
}

@test "when listing files, it should show conversation files then every other file newest first" {
  # Arrange
  local ai_file=src/mid.ts

  # Act
  run np_candidates "$REPO" 25 "$ai_file"

  # Assert
  [ "$output" = $'ai\tsrc/mid.ts\nrecent\tsrc/new.ts\nrecent\tsrc/old.ts\nrecent\t.gitignore' ]
}

@test "when the user deletes the file, the diff should show it as removed" {
  # Arrange
  local state="$BATS_TEST_TMPDIR/state"
  np_snapshot "$state" "$REPO" src/old.ts
  rm "$REPO/src/old.ts"

  # Act
  run np_diff "$state"

  # Assert
  assert_contains "$output" "--- a/src/old.ts"
  assert_contains "$output" "+++ /dev/null"
}

# --------------------------------------------------------- popup geometry

@test "when the status bar is at the top, the popup should sit centred in the space below it" {
  # Arrange
  local width=158 height=43 status=on position=top

  # Act
  run np_popup_geometry "$width" "$height" "$status" "$position" 98

  # Assert
  [ "$output" = "154 40 2 42" ]
}

@test "when the status bar is at the bottom, the popup should sit centred in the space above it" {
  # Arrange
  local width=158 height=43 status=on position=bottom

  # Act
  run np_popup_geometry "$width" "$height" "$status" "$position" 98

  # Assert
  [ "$output" = "154 40 2 41" ]
}

@test "when there is no status bar, the popup should be centred on the whole terminal with a margin" {
  # Arrange
  local width=100 height=30 status=off position=top

  # Act
  run np_popup_geometry "$width" "$height" "$status" "$position" 98

  # Assert
  [ "$output" = "98 28 1 29" ]
}

@test "when the status bar is two lines tall, the popup should leave both lines visible" {
  # Arrange
  local width=100 height=40 status=2 position=top

  # Act
  run np_popup_geometry "$width" "$height" "$status" "$position" 90

  # Assert
  [ "$output" = "90 34 5 38" ]
}
