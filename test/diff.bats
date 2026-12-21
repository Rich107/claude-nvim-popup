#!/usr/bin/env bats
# Diff mode: resolving what to diff (uncommitted, branch, commit/range, PR),
# the launcher's --diff/--branch/--base/--rev/--pr flags with a fake tmux
# that runs the popup inline, and both views (built-in patch, diffview.nvim).
# A headless nvim with test/diff-probe.lua records what the view shows.

load helpers

setup() {
  make_repo
  git -C "$REPO" branch -M main
  # shellcheck source=../lib/nvim-popup.sh
  source "$LIB"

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
FAKE
  chmod +x "$FAKE_BIN/tmux"
  export NVIM_POPUP_TMUX="$FAKE_BIN/tmux"
  export NVIM_POPUP_PANE="%1"

  PROBE_OUT="$BATS_TEST_TMPDIR/probe.out"
  export PROBE_OUT
  export NVIM_POPUP_NVIM="nvim --clean -n --headless --cmd 'luafile $SKILL_DIR/test/diff-probe.lua'"
  export NVIM_POPUP_DIFF_UI=builtin
}

commit_all() { # commit_all MESSAGE — commit everything in $REPO
  git -C "$REPO" add -A
  git -C "$REPO" -c user.email=t@t -c user.name=t commit -qm "$1"
}

# A feature branch off main with one commit that changes src/old.ts.
make_feature_branch() {
  git -C "$REPO" checkout -q -b feature
  printf 'old\nfeature work\n' >"$REPO/src/old.ts"
  commit_all "feature work"
}

# A GitHub-like remote "upstream" (acme/widgets) holding PR 7 as
# refs/pull/7/head, with a fake gh that knows about it. The PR head is NOT in
# $REPO until fetched.
make_pr_remote() {
  UPSTREAM="$BATS_TEST_TMPDIR/remotes/acme/widgets.git"
  mkdir -p "$(dirname "$UPSTREAM")"
  commit_all "base"
  git clone -q --bare "$REPO" "$UPSTREAM"
  local work="$BATS_TEST_TMPDIR/pr-author"
  git clone -q "$UPSTREAM" "$work"
  printf 'from the pr\n' >"$work/src/pr-file.ts"
  git -C "$work" add -A
  git -C "$work" -c user.email=t@t -c user.name=t commit -qm "pr commit"
  git -C "$work" push -q origin "HEAD:refs/pull/7/head"
  PR_HEAD="$(git -C "$work" rev-parse HEAD)"
  PR_BASE="$(git -C "$UPSTREAM" rev-parse main)"
  git -C "$REPO" remote add upstream "$UPSTREAM"

  cat >"$FAKE_BIN/gh" <<FAKE
#!/usr/bin/env bash
printf '%s\n' "\$*" >>"$BATS_TEST_TMPDIR/gh.log"
case "\$1 \$2" in
  "auth status") [ -z "\${FAKE_GH_LOGGED_OUT:-}" ] || { echo "You are not logged into any GitHub hosts" >&2; exit 1; } ;;
  "pr view")
    [ "\$3" = 7 ] || { echo "GraphQL: Could not resolve to a PullRequest with the number of \$3." >&2; exit 1; }
    printf '%s\t%s\t%s\t%s\t%s\n' "$PR_HEAD" "$PR_BASE" main https://github.com/acme/widgets/pull/7 "Add the pr file"
    ;;
esac
FAKE
  chmod +x "$FAKE_BIN/gh"
  export NVIM_POPUP_GH="$FAKE_BIN/gh"
}

diffview_dir() { printf '%s' "$HOME/.local/share/nvim/lazy"; }

# ------------------------------------------------------------ resolving

@test "when the branch has commits since main, the branch diff should start at the merge-base" {
  # Arrange
  local base
  base="$(git -C "$REPO" rev-parse main)"
  make_feature_branch

  # Act
  np_diff_branch "$REPO"

  # Assert
  [ "$NP_LEFT" = "$base" ]
  [ "$NP_RIGHT" = "$(git -C "$REPO" rev-parse HEAD)" ]
  [ "$NP_LABEL" = "feature vs main" ]
}

@test "when origin/main exists, the branch diff should compare against it before local main" {
  # Arrange
  local origin_base
  make_feature_branch
  git -C "$REPO" update-ref refs/remotes/origin/main "$(git -C "$REPO" rev-parse feature)"
  origin_base="$(git -C "$REPO" rev-parse origin/main)"

  # Act
  np_diff_branch "$REPO"

  # Assert
  [ "$NP_LEFT" = "$origin_base" ]
  assert_contains "$NP_LABEL" "vs origin/main"
}

@test "when the base branch is given and does not exist, it should say the ref is unknown" {
  # Arrange
  local base=no-such-branch

  # Act
  run np_diff_branch "$REPO" "$base"
  np_diff_branch "$REPO" "$base" || true

  # Assert
  [ "$status" -eq 1 ]
  [ "$NP_ERR" = "unknown ref: no-such-branch" ]
}

@test "when there is no main, master or origin branch, it should ask for --base" {
  # Arrange
  git -C "$REPO" branch -M trunk

  # Act
  np_diff_branch "$REPO" || true

  # Assert
  assert_contains "$NP_ERR" "pass --base REF"
}

@test "when a single commit is given, it should be compared with its parent" {
  # Arrange
  local parent
  parent="$(git -C "$REPO" rev-parse HEAD)"
  make_feature_branch

  # Act
  np_diff_rev "$REPO" HEAD

  # Assert
  [ "$NP_LEFT" = "$parent" ]
  [ "$NP_RIGHT" = "$(git -C "$REPO" rev-parse HEAD)" ]
  assert_contains "$NP_LABEL" "feature work"
}

@test "when a three-dot range is given, it should start at the merge-base of its ends" {
  # Arrange
  local base
  base="$(git -C "$REPO" rev-parse main)"
  make_feature_branch
  git -C "$REPO" checkout -q main
  printf 'main moved on\n' >"$REPO/src/mid.ts"
  commit_all "main work"

  # Act
  np_diff_rev "$REPO" "main...feature"

  # Assert
  [ "$NP_LEFT" = "$base" ]
  [ "$NP_RIGHT" = "$(git -C "$REPO" rev-parse feature)" ]
}

@test "when a two-dot range is given, it should compare its two ends" {
  # Arrange
  make_feature_branch

  # Act
  np_diff_rev "$REPO" "main..feature"

  # Assert
  [ "$NP_LEFT" = "$(git -C "$REPO" rev-parse main)" ]
  [ "$NP_RIGHT" = "$(git -C "$REPO" rev-parse feature)" ]
}

@test "when the commit does not exist, it should say so" {
  # Arrange
  local rev=deadbeef

  # Act
  np_diff_rev "$REPO" "$rev" || true

  # Assert
  [ "$NP_ERR" = "unknown commit: deadbeef" ]
}

@test "when one end of a range does not exist, it should name it" {
  # Arrange
  local spec="main..nope"

  # Act
  np_diff_rev "$REPO" "$spec" || true

  # Assert
  [ "$NP_ERR" = "unknown ref: nope" ]
}

@test "when the PR head is not in the local repo, it should be fetched without touching the working tree, index or branch" {
  # Arrange
  make_pr_remote
  printf 'my uncommitted work\n' >>"$REPO/src/old.ts"
  git -C "$REPO" add src/old.ts
  printf 'and unstaged\n' >>"$REPO/src/old.ts"
  local status_before branch_before
  status_before="$(git -C "$REPO" status --porcelain)"
  branch_before="$(git -C "$REPO" rev-parse HEAD)"

  # Act
  np_diff_pr "$REPO" 7

  # Assert
  [ -z "$NP_ERR" ]
  [ "$NP_RIGHT" = "$PR_HEAD" ]
  [ "$NP_LEFT" = "$PR_BASE" ]
  [ "$NP_LABEL" = "PR #7 Add the pr file" ]
  [ "$(git -C "$REPO" status --porcelain)" = "$status_before" ]
  [ "$(git -C "$REPO" rev-parse HEAD)" = "$branch_before" ]
  [ ! -e "$REPO/.git/FETCH_HEAD" ]
  [ ! -e "$REPO/src/pr-file.ts" ]
}

@test "when the PR is given as #7, it should treat it as PR 7" {
  # Arrange
  make_pr_remote

  # Act
  np_diff_pr "$REPO" "#7"

  # Assert
  [ "$NP_RIGHT" = "$PR_HEAD" ]
}

@test "when the PR head is already local, it should not fetch" {
  # Arrange
  make_pr_remote
  git -C "$REPO" fetch -q upstream refs/pull/7/head:refs/heads/pr-7
  rm -f "$REPO/.git/FETCH_HEAD"
  mv "$UPSTREAM" "$UPSTREAM.gone"

  # Act
  np_diff_pr "$REPO" 7

  # Assert
  [ -z "$NP_ERR" ]
  [ "$NP_RIGHT" = "$PR_HEAD" ]
}

@test "when the PR does not exist, it should say so with gh's reason" {
  # Arrange
  make_pr_remote

  # Act
  np_diff_pr "$REPO" 999 || true

  # Assert
  assert_contains "$NP_ERR" "PR #999 not found"
  assert_contains "$NP_ERR" "Could not resolve"
}

@test "when gh is not logged in, it should say how to log in" {
  # Arrange
  make_pr_remote
  export FAKE_GH_LOGGED_OUT=1

  # Act
  np_diff_pr "$REPO" 7 || true

  # Assert
  [ "$NP_ERR" = "gh is not authenticated; run: gh auth login" ]
}

@test "when gh is not installed, it should say so" {
  # Arrange
  export NVIM_POPUP_GH="$BATS_TEST_TMPDIR/no-such-gh"

  # Act
  np_diff_pr "$REPO" 7 || true

  # Assert
  [ "$NP_ERR" = "gh (GitHub CLI) not found" ]
}

@test "when the PR is not a number, it should fail before calling gh" {
  # Arrange
  make_pr_remote

  # Act
  np_diff_pr "$REPO" "feature" || true

  # Assert
  assert_contains "$NP_ERR" "needs a PR number"
  [ ! -e "$BATS_TEST_TMPDIR/gh.log" ]
}

# ------------------------------------------------------------ launcher

@test "when there are staged, unstaged and untracked changes, the diff view should show all three" {
  # Arrange
  printf 'old\nstaged\n' >"$REPO/src/old.ts"
  git -C "$REPO" add src/old.ts
  printf 'old\nstaged\nunstaged\n' >"$REPO/src/old.ts"

  # Act
  run "$LAUNCHER" --diff -C "$REPO"

  # Assert
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  local shown
  shown="$(cat "$PROBE_OUT")"
  assert_contains "$shown" "UI=builtin"
  assert_contains "$shown" "PATCH:+staged"
  assert_contains "$shown" "PATCH:+unstaged"
  assert_contains "$shown" "PATCH:+++ b/src/new.ts"
  refute_contains "$shown" "debug.log"
}

@test "when the plain diff view opens, it should be read-only with one quickfix entry per file" {
  # Arrange
  printf 'old\nchanged\n' >"$REPO/src/old.ts"

  # Act
  run "$LAUNCHER" --diff -C "$REPO"

  # Assert
  local shown
  shown="$(cat "$PROBE_OUT")"
  assert_contains "$shown" "MODIFIABLE=false"
  assert_contains "$shown" "QF=src/old.ts@1"
  assert_contains "$shown" "QF=src/mid.ts@"
  assert_contains "$shown" "QF=src/new.ts@"
}

@test "when paths are given, the diff should only cover them" {
  # Arrange
  printf 'old\nchanged\n' >"$REPO/src/old.ts"

  # Act
  run "$LAUNCHER" --diff -C "$REPO" src/old.ts

  # Assert
  [ "$status" -eq 0 ]
  local shown
  shown="$(cat "$PROBE_OUT")"
  assert_contains "$shown" "PATCH:+changed"
  refute_contains "$shown" "src/new.ts"
}

@test "when there is nothing to show, it should say so and not open a popup" {
  # Arrange
  commit_all "everything"

  # Act
  run "$LAUNCHER" --diff -C "$REPO"

  # Assert
  [ "$status" -eq 3 ]
  assert_contains "$output" "no differences to show: uncommitted changes"
  [ -z "$(grep '^display-popup' "$TMUX_LOG")" ]
}

@test "when the given paths have no changes, it should say so and name them" {
  # Arrange
  local path=src/old.ts

  # Act
  run "$LAUNCHER" --diff -C "$REPO" "$path"

  # Assert
  [ "$status" -eq 3 ]
  assert_contains "$output" "limited to src/old.ts"
}

@test "when the diff opens, the popup title should say what is shown and how to close it" {
  # Arrange
  make_feature_branch

  # Act
  run "$LAUNCHER" --branch -C "$REPO"

  # Assert
  [ "$status" -eq 0 ]
  assert_contains "$(grep '^display-popup' "$TMUX_LOG")" "diff: feature vs main · :qa closes"
  assert_contains "$(cat "$PROBE_OUT")" "PATCH:+feature work"
}

@test "when a commit is given, the diff should show only that commit" {
  # Arrange
  make_feature_branch
  printf 'later\n' >"$REPO/src/mid.ts"
  commit_all "later work"

  # Act
  run "$LAUNCHER" --rev HEAD~1 -C "$REPO"

  # Assert
  [ "$status" -eq 0 ]
  local shown
  shown="$(cat "$PROBE_OUT")"
  assert_contains "$shown" "PATCH:+feature work"
  refute_contains "$shown" "later"
}

@test "when a PR is given, the diff should show the PR's changes and leave the user's work alone" {
  # Arrange
  make_pr_remote
  printf 'my uncommitted work\n' >>"$REPO/src/old.ts"

  # Act
  run "$LAUNCHER" --pr 7 -C "$REPO"

  # Assert
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  local shown
  shown="$(cat "$PROBE_OUT")"
  assert_contains "$shown" "PATCH:+from the pr"
  refute_contains "$shown" "my uncommitted work"
  assert_contains "$(cat "$REPO/src/old.ts")" "my uncommitted work"
}

@test "when the user edits and saves a working-tree file from the diff view, it should print the diff of that edit" {
  # Arrange
  printf 'old\nchanged\n' >"$REPO/src/old.ts"
  export PROBE_EDIT="$REPO/src/mid.ts"

  # Act
  run "$LAUNCHER" --diff -C "$REPO"

  # Assert
  [ "$status" -eq 0 ]
  assert_contains "$output" "+++ b/src/mid.ts"
  assert_contains "$output" "+edited in diff view"
  refute_contains "$output" "+changed"
}

@test "when the PR is unknown, it should fail with exit 2 and not open a popup" {
  # Arrange
  make_pr_remote

  # Act
  run "$LAUNCHER" --pr 999 -C "$REPO"

  # Assert
  [ "$status" -eq 2 ]
  assert_contains "$output" "PR #999 not found"
  [ -z "$(grep '^display-popup' "$TMUX_LOG")" ]
}

@test "when the ref is unknown, it should fail with exit 2" {
  # Arrange
  local rev=nope

  # Act
  run "$LAUNCHER" --rev "$rev" -C "$REPO"

  # Assert
  [ "$status" -eq 2 ]
  assert_contains "$output" "unknown commit: nope"
}

@test "when diff mode is used outside a git repo, it should fail with a clear message" {
  # Arrange
  local plain="$BATS_TEST_TMPDIR/plain"
  mkdir -p "$plain"

  # Act
  run "$LAUNCHER" --diff -C "$plain"

  # Assert
  [ "$status" -eq 2 ]
  assert_contains "$output" "diff mode needs a git repo"
}

@test "when diff mode is used outside tmux, it should fail with a clear message" {
  # Arrange
  unset NVIM_POPUP_PANE TMUX_PANE
  printf 'old\nchanged\n' >"$REPO/src/old.ts"

  # Act
  run "$LAUNCHER" --diff -C "$REPO"

  # Assert
  [ "$status" -eq 2 ]
  assert_contains "$output" "not running inside tmux"
}

@test "when two kinds of diff are asked for at once, it should fail with a clear message" {
  # Arrange
  local rev=HEAD

  # Act
  run "$LAUNCHER" --rev "$rev" --pr 7 -C "$REPO"

  # Assert
  [ "$status" -eq 2 ]
  assert_contains "$output" "use only one of"
}

@test "when --diff is combined with --branch and --base, it should diff the branch against that base" {
  # Arrange
  make_feature_branch

  # Act
  run "$LAUNCHER" --diff --branch --base main -C "$REPO"

  # Assert
  [ "$status" -eq 0 ]
  assert_contains "$(grep '^display-popup' "$TMUX_LOG")" "feature vs main"
}

@test "when diff mode is combined with --project, it should fail with a clear message" {
  # Arrange
  local flag=--project

  # Act
  run "$LAUNCHER" "$flag" --diff -C "$REPO"

  # Assert
  [ "$status" -eq 2 ]
  assert_contains "$output" "cannot be combined"
}

# ------------------------------------------------------------ diffview

@test "when diffview.nvim is installed, the branch diff should open in it with the merge-base and HEAD" {
  # Arrange
  local lazy
  lazy="$(diffview_dir)"
  [ -d "$lazy/diffview.nvim" ] && [ -d "$lazy/plenary.nvim" ] || skip "diffview.nvim not installed"
  export NVIM_POPUP_NVIM="nvim --clean -n --headless --cmd 'set rtp^=$lazy/plenary.nvim,$lazy/diffview.nvim' --cmd 'luafile $SKILL_DIR/test/diff-probe.lua'"
  export NVIM_POPUP_DIFF_UI=auto
  local base
  base="$(git -C "$REPO" rev-parse main)"
  make_feature_branch

  # Act
  run "$LAUNCHER" --branch -C "$REPO"

  # Assert
  [ "$status" -eq 0 ]
  local shown
  shown="$(cat "$PROBE_OUT")"
  assert_contains "$shown" "UI=diffview"
  assert_contains "$shown" "LEFT=$base"
  assert_contains "$shown" "RIGHT=$(git -C "$REPO" rev-parse HEAD)"
  assert_contains "$shown" "FILE=src/old.ts"
}

@test "when diffview.nvim shows uncommitted changes limited to a path, it should list only that file" {
  # Arrange
  local lazy
  lazy="$(diffview_dir)"
  [ -d "$lazy/diffview.nvim" ] && [ -d "$lazy/plenary.nvim" ] || skip "diffview.nvim not installed"
  export NVIM_POPUP_NVIM="nvim --clean -n --headless --cmd 'set rtp^=$lazy/plenary.nvim,$lazy/diffview.nvim' --cmd 'luafile $SKILL_DIR/test/diff-probe.lua'"
  export NVIM_POPUP_DIFF_UI=auto
  printf 'old\nchanged\n' >"$REPO/src/old.ts"

  # Act
  run "$LAUNCHER" --diff -C "$REPO" src/old.ts

  # Assert
  [ "$status" -eq 0 ]
  local shown
  shown="$(cat "$PROBE_OUT")"
  assert_contains "$shown" "UI=diffview"
  assert_contains "$shown" "FILE=src/old.ts"
  refute_contains "$shown" "FILE=src/new.ts"
}

@test "when diffview.nvim is given the path of an untracked file, it should list that file" {
  # Arrange
  local lazy
  lazy="$(diffview_dir)"
  [ -d "$lazy/diffview.nvim" ] && [ -d "$lazy/plenary.nvim" ] || skip "diffview.nvim not installed"
  export NVIM_POPUP_NVIM="nvim --clean -n --headless --cmd 'set rtp^=$lazy/plenary.nvim,$lazy/diffview.nvim' --cmd 'luafile $SKILL_DIR/test/diff-probe.lua'"
  export NVIM_POPUP_DIFF_UI=auto

  # Act
  run "$LAUNCHER" --diff -C "$REPO" src/new.ts

  # Assert
  [ "$status" -eq 0 ]
  assert_contains "$(cat "$PROBE_OUT")" "FILE=src/new.ts"
}

@test "when the user closes diffview, nvim should quit so the popup closes" {
  # Arrange
  local lazy
  lazy="$(diffview_dir)"
  [ -d "$lazy/diffview.nvim" ] && [ -d "$lazy/plenary.nvim" ] || skip "diffview.nvim not installed"
  export NVIM_POPUP_NVIM="nvim --clean -n --headless --cmd 'set rtp^=$lazy/plenary.nvim,$lazy/diffview.nvim' --cmd 'luafile $SKILL_DIR/test/diff-probe.lua'"
  export NVIM_POPUP_DIFF_UI=auto
  export PROBE_CLOSE=diffview
  make_feature_branch

  # Act
  run "$LAUNCHER" --branch -C "$REPO"

  # Assert
  [ "$status" -eq 0 ]
  assert_contains "$(cat "$PROBE_OUT")" "UI=diffview"
}

@test "when diffview.nvim is not installed, auto should fall back to the plain diff" {
  # Arrange
  export NVIM_POPUP_DIFF_UI=auto
  printf 'old\nchanged\n' >"$REPO/src/old.ts"

  # Act
  run "$LAUNCHER" --diff -C "$REPO"

  # Assert
  [ "$status" -eq 0 ]
  assert_contains "$(cat "$PROBE_OUT")" "UI=builtin"
}
