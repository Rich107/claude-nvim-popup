# Shared helpers for the nvim-popup bats suites.

SKILL_DIR="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
LIB="$SKILL_DIR/lib/nvim-popup.sh"
LAUNCHER="$SKILL_DIR/bin/nvim-popup"
INNER="$SKILL_DIR/bin/nvim-popup-inner"

# A throwaway git repo with a few files whose mtimes are set explicitly so the
# "recently edited" order is deterministic.
make_repo() {
  REPO="$BATS_TEST_TMPDIR/repo"
  mkdir -p "$REPO/src"
  git -C "$REPO" init -q
  printf 'old\n' >"$REPO/src/old.ts"
  printf 'mid\n' >"$REPO/src/mid.ts"
  printf 'new\n' >"$REPO/src/new.ts"
  printf 'ignored\n' >"$REPO/debug.log"
  printf '*.log\n' >"$REPO/.gitignore"
  touch -t 202512010000 "$REPO/.gitignore"
  touch -t 202601010000 "$REPO/src/old.ts"
  touch -t 202602010000 "$REPO/src/mid.ts"
  touch -t 202603010000 "$REPO/src/new.ts"
  git -C "$REPO" add src/old.ts .gitignore
  git -C "$REPO" -c user.email=t@t -c user.name=t commit -qm init
}

# A stuck headless nvim (e.g. waiting on an error prompt) fails one test
# instead of hanging the suite. Override for slow machines.
export BATS_TEST_TIMEOUT="${BATS_TEST_TIMEOUT:-30}"

# nvim that ignores the user's config and swap files, so tests are hermetic.
export NVIM_POPUP_NVIM="nvim --clean -n"

# Substring assertions. Use these instead of `[[ ... == *x* ]]`: on bash 3.2 a
# failing `[[ ]]` that is not the last line of a bats test does NOT fail it.
assert_contains() { # assert_contains HAYSTACK NEEDLE
  case "$1" in
    *"$2"*) return 0 ;;
  esac
  printf 'expected to contain: %s\nactual:\n%s\n' "$2" "$1" >&2
  return 1
}

refute_contains() { # refute_contains HAYSTACK NEEDLE
  case "$1" in
    *"$2"*)
      printf 'expected NOT to contain: %s\nactual:\n%s\n' "$2" "$1" >&2
      return 1
      ;;
  esac
  return 0
}
