# shellcheck shell=bash
# nvim-popup library: picker candidates, file snapshots, diffs, nvim args.
# Sourced by bin/nvim-popup and bin/nvim-popup-inner. Bash 3.2 compatible
# (macOS /bin/bash): no mapfile, no associative arrays.

# np_relpath DIR PATH — PATH relative to DIR when it lives inside DIR,
# otherwise unchanged.
np_relpath() {
  local dir="${1%/}" path="$2"
  case "$path" in
    "$dir"/*) printf '%s' "${path#"$dir"/}" ;;
    ./*) printf '%s' "${path#./}" ;;
    *) printf '%s' "$path" ;;
  esac
}

# np_abspath DIR PATH — absolute path for PATH resolved against DIR.
np_abspath() {
  case "$2" in
    /*) printf '%s' "$2" ;;
    *) printf '%s/%s' "${1%/}" "$2" ;;
  esac
}

# np_by_mtime — read NUL-separated paths on stdin, print existing ones
# newest first, one per line, without a leading ./
# Directories (e.g. nested repos that git lists as "dir/") are dropped.
np_by_mtime() {
  xargs -0 stat -L -f '%HT%t%m%t%N' 2>/dev/null |
    awk -F '\t' '$1 == "Regular File"' |
    cut -f2- |
    sort -t "$(printf '\t')" -k1,1rn |
    cut -f2- |
    sed 's|^\./||'
}

# np_recent_files DIR — files under DIR in "recently edited" order.
# Git repos: files with uncommitted changes first (newest first), then all
# tracked + untracked files, minus ignored, newest first. Callers de-dupe.
# Otherwise a bounded find, newest first.
np_recent_files() {
  local dir="$1"
  (
    CDPATH='' cd -- "$dir" || exit 0
    if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
      git ls-files -m -o --exclude-standard -z 2>/dev/null | np_by_mtime
      git ls-files -c -o --exclude-standard -z 2>/dev/null | np_by_mtime
    else
      find . -maxdepth 6 -type f \
        -not -path '*/.git/*' -not -path '*/node_modules/*' -print0 2>/dev/null |
        np_by_mtime
    fi
  )
}

# np_candidates DIR LIMIT [AI_FILE...] — picker rows "kind<TAB>path":
# AI files first (order kept, missing ones dropped), then recently edited
# files, de-duplicated, at most LIMIT rows.
np_candidates() {
  local dir="$1" limit="$2" seen=$'\n' count=0 f rel
  shift 2
  for f in "$@"; do
    [ "$count" -ge "$limit" ] && return 0
    rel="$(np_relpath "$dir" "$f")"
    [ -f "$(np_abspath "$dir" "$rel")" ] || continue
    case "$seen" in *$'\n'"$rel"$'\n'*) continue ;; esac
    seen="$seen$rel"$'\n'
    printf 'ai\t%s\n' "$rel"
    count=$((count + 1))
  done
  [ "$count" -ge "$limit" ] && return 0
  while IFS= read -r rel; do
    [ -n "$rel" ] || continue
    case "$seen" in *$'\n'"$rel"$'\n'*) continue ;; esac
    seen="$seen$rel"$'\n'
    printf 'recent\t%s\n' "$rel"
    count=$((count + 1))
    [ "$count" -ge "$limit" ] && break
  done <<EOF
$(np_recent_files "$dir")
EOF
  return 0
}

# np_snapshot STATE DIR FILE... — copy each file's current content so the
# user's edits can be diffed later. Manifest rows: idx<TAB>existed<TAB>rel<TAB>abs
np_snapshot() {
  local state="$1" dir="$2" idx=0 f rel abs existed
  shift 2
  mkdir -p "$state/snap"
  : >"$state/manifest"
  for f in "$@"; do
    idx=$((idx + 1))
    rel="$(np_relpath "$dir" "$f")"
    abs="$(np_abspath "$dir" "$rel")"
    existed=0
    if [ -f "$abs" ]; then
      cp -p "$abs" "$state/snap/$idx"
      existed=1
    fi
    printf '%s\t%s\t%s\t%s\n' "$idx" "$existed" "$rel" "$abs" >>"$state/manifest"
  done
}

# np_label PREFIX REL — diff label: a/rel for relative paths, abs path as-is.
np_label() {
  case "$2" in
    /*) printf '%s' "$2" ;;
    *) printf '%s/%s' "$1" "$2" ;;
  esac
}

# np_diff STATE — unified diff of every snapshotted file that changed.
# Prints nothing when the user changed nothing.
np_diff() {
  local state="$1" idx existed rel abs snap
  [ -f "$state/manifest" ] || return 0
  while IFS="$(printf '\t')" read -r idx existed rel abs; do
    snap="$state/snap/$idx"
    if [ "$existed" = 1 ]; then
      if [ -f "$abs" ]; then
        cmp -s "$snap" "$abs" && continue
        diff -u --label "$(np_label a "$rel")" --label "$(np_label b "$rel")" "$snap" "$abs"
      else
        diff -u --label "$(np_label a "$rel")" --label /dev/null "$snap" /dev/null
      fi
    elif [ -f "$abs" ]; then
      diff -u --label /dev/null --label "$(np_label b "$rel")" /dev/null "$abs"
    fi
  done <"$state/manifest"
  return 0
}

# np_harpoon_list DIR FILE... — FILEs relative to DIR, one per line, the
# way harpoon stores its own entries.
np_harpoon_list() {
  local dir="$1" f
  shift
  for f in "$@"; do
    printf '%s\n' "$(np_relpath "$dir" "$f")"
  done
}

# np_nvim_args FILE... — extra nvim args, one per line. With several files,
# nvim puts the files listed (one per line) in the file named by
# $NVIM_POPUP_HARPOON at the FRONT of the harpoon (harpoon2) list for the cwd,
# in order, so harpoon slots 1-4 reach them. File names never go into the Lua
# source. Harpoon errors are swallowed, so a missing plugin is fine.
np_nvim_args() {
  [ "$#" -gt 1 ] || return 0
  printf '%s\n' "-c"
  printf '%s\n' "lua pcall(function() local p = vim.env.NVIM_POPUP_HARPOON; if not p then return end; local fs = {}; for l in io.lines(p) do table.insert(fs, 1, l) end; local list = require('harpoon'):list(); for _, f in ipairs(fs) do list:prepend({ value = f, context = { row = 1, col = 0 } }) end end)"
}

# ---------------------------------------------------------------- project

# np_project_snapshot DIR — print a git tree id for everything under DIR as it
# is on disk right now (tracked + untracked, minus ignored). Uses a throwaway
# index, so the user's own index, staging and stash are never touched.
np_project_snapshot() {
  local dir="$1" idx rc tree
  idx="$(mktemp -d "${TMPDIR:-/tmp}/nvim-popup-idx.XXXXXX")" || return 1
  tree="$(
    CDPATH='' cd -- "$dir" &&
      GIT_INDEX_FILE="$idx/index" git -c core.safecrlf=false add -A -- . 2>/dev/null &&
      GIT_INDEX_FILE="$idx/index" git write-tree
  )"
  rc=$?
  rm -rf "$idx"
  [ "$rc" -eq 0 ] && [ -n "$tree" ] || return 1
  printf '%s\n' "$tree"
}

# np_project_diff DIR TREE_BEFORE TREE_AFTER — unified diff between two
# snapshots, paths relative to the repo root. Empty when nothing changed.
np_project_diff() {
  [ "$2" = "$3" ] && return 0
  git -C "$1" -c core.quotepath=off diff --no-color --no-ext-diff --no-renames "$2" "$3"
}

# np_inbox_dir — where diffs from tmux-key popups wait for the next prompt.
np_inbox_dir() {
  printf '%s' "${NVIM_POPUP_INBOX:-${XDG_STATE_HOME:-$HOME/.local/state}/nvim-popup/inbox}"
}

# ---------------------------------------------------------- popup geometry

# np_popup_geometry WIDTH HEIGHT STATUS STATUS_POSITION PERCENT — print
# "w h x y" for display-popup so the popup is PERCENT of the window area,
# centred with equal margins (at least 1) and never covering the status bar.
# STATUS is tmux's `status` option (off | on | 2..5 lines). tmux reads a
# numeric -y as the popup's BOTTOM edge, so y = top + h.
np_popup_geometry() {
  local width="$1" height="$2" status="$3" position="$4" pct="$5"
  local lines top avail w h mx my
  case "$status" in
    off) lines=0 ;;
    on) lines=1 ;;
    [0-9]) lines="$status" ;;
    *) lines=1 ;;
  esac
  top=0
  [ "$position" = top ] && top="$lines"
  avail=$((height - lines))

  w=$((width * pct / 100))
  mx=$(((width - w) / 2))
  [ "$mx" -lt 1 ] && mx=1
  w=$((width - 2 * mx))

  h=$((avail * pct / 100))
  my=$(((avail - h) / 2))
  [ "$my" -lt 1 ] && my=1
  h=$((avail - 2 * my))

  printf '%s %s %s %s\n' "$w" "$h" "$mx" "$((top + my + h))"
}

# -------------------------------------------------------------------- diff
# Diff mode resolves what to show into a pair LEFT → RIGHT of git objects.
# RIGHT empty means the working tree (diffview compares HEAD, index and
# working tree itself). The np_diff_* resolvers set globals instead of
# printing, so one call can return several values and a reason on failure:
#   NP_LEFT, NP_RIGHT, NP_LABEL (popup title), NP_ERR (message on failure).

# np_commit DIR REF — full sha of REF as a commit, or fail quietly.
np_commit() {
  git -C "$1" rev-parse --verify --quiet --end-of-options "$2^{commit}" 2>/dev/null
}

# np_empty_tree DIR — id of the empty tree (differs for sha256 repos).
np_empty_tree() {
  git -C "$1" hash-object -t tree /dev/null
}

# np_default_base DIR — the branch a feature branch is compared against:
# origin's default branch, then origin/main, origin/master,
# origin/production, main, master (first that exists).
np_default_base() {
  local dir="$1" ref origin_head
  origin_head="$(git -C "$dir" symbolic-ref --quiet --short refs/remotes/origin/HEAD 2>/dev/null)"
  for ref in ${origin_head:+"$origin_head"} origin/main origin/master origin/production main master; do
    if np_commit "$dir" "$ref" >/dev/null; then
      printf '%s' "$ref"
      return 0
    fi
  done
  return 1
}

# np_diff_reset — clear the resolver globals.
# shellcheck disable=SC2034 # NP_* are read by the caller
np_diff_reset() {
  NP_LEFT=
  NP_RIGHT=
  NP_LABEL=
  NP_ERR=
}

# np_diff_worktree DIR — uncommitted changes (staged, unstaged, untracked)
# against HEAD (the empty tree in a repo with no commits yet).
# shellcheck disable=SC2034 # NP_* are read by the caller
np_diff_worktree() {
  np_diff_reset
  NP_LEFT="$(np_commit "$1" HEAD)" || NP_LEFT="$(np_empty_tree "$1")"
  NP_LABEL="uncommitted changes"
}

# np_diff_branch DIR [BASE] — commits on the current branch since it left
# BASE (default: np_default_base), i.e. merge-base(BASE, HEAD)..HEAD.
# shellcheck disable=SC2034 # NP_* are read by the caller
np_diff_branch() {
  local dir="$1" base="${2:-}" head base_sha name
  np_diff_reset
  if [ -z "$base" ]; then
    base="$(np_default_base "$dir")" || {
      NP_ERR="no base branch found (tried origin/HEAD, origin/main, origin/master, origin/production, main, master); pass --base REF"
      return 1
    }
  fi
  head="$(np_commit "$dir" HEAD)" || { NP_ERR="the current branch has no commits yet"; return 1; }
  base_sha="$(np_commit "$dir" "$base")" || { NP_ERR="unknown ref: $base"; return 1; }
  NP_LEFT="$(git -C "$dir" merge-base "$base_sha" "$head" 2>/dev/null)" ||
    { NP_ERR="HEAD and $base have no common ancestor"; return 1; }
  NP_RIGHT="$head"
  name="$(git -C "$dir" symbolic-ref --quiet --short HEAD 2>/dev/null)" || name=HEAD
  NP_LABEL="$name vs $base"
}

# np_diff_rev DIR SPEC — one commit (against its first parent), A..B, or
# A...B (B against merge-base(A, B)). An empty side of a range is HEAD.
# shellcheck disable=SC2034 # NP_* are read by the caller
np_diff_rev() {
  local dir="$1" spec="$2" a b a_sha b_sha
  np_diff_reset
  [ -n "$spec" ] || { NP_ERR="--rev needs a commit or a range"; return 1; }
  case "$spec" in
    *...*) a="${spec%%...*}" b="${spec#*...}" ;;
    *..*) a="${spec%%..*}" b="${spec#*..}" ;;
    *)
      b_sha="$(np_commit "$dir" "$spec")" || { NP_ERR="unknown commit: $spec"; return 1; }
      NP_LEFT="$(np_commit "$dir" "$b_sha^")" || NP_LEFT="$(np_empty_tree "$dir")"
      NP_RIGHT="$b_sha"
      NP_LABEL="$(git -C "$dir" log -1 --format='%h %s' "$b_sha" 2>/dev/null)"
      return 0
      ;;
  esac
  a_sha="$(np_commit "$dir" "${a:-HEAD}")" || { NP_ERR="unknown ref: ${a:-HEAD}"; return 1; }
  b_sha="$(np_commit "$dir" "${b:-HEAD}")" || { NP_ERR="unknown ref: ${b:-HEAD}"; return 1; }
  case "$spec" in
    *...*)
      a_sha="$(git -C "$dir" merge-base "$a_sha" "$b_sha" 2>/dev/null)" ||
        { NP_ERR="${a:-HEAD} and ${b:-HEAD} have no common ancestor"; return 1; }
      ;;
  esac
  NP_LEFT="$a_sha"
  NP_RIGHT="$b_sha"
  NP_LABEL="$spec"
}

# np_pr_remote DIR OWNER/REPO — the git remote that points at OWNER/REPO on
# GitHub (where refs/pull/N/head lives), else origin.
np_pr_remote() {
  local dir="$1" repo="$2" r url
  for r in $(git -C "$dir" remote 2>/dev/null); do
    url="$(git -C "$dir" remote get-url "$r" 2>/dev/null)"
    case "${url%.git}" in
      *[:/]"$repo") printf '%s' "$r"; return 0 ;;
    esac
  done
  git -C "$dir" remote get-url origin >/dev/null 2>&1 || return 1
  printf 'origin'
}

# np_diff_pr DIR N — a GitHub PR as GitHub shows it: the PR head against its
# merge-base with the base branch. Fetches the PR head (and base branch) only
# when they are missing locally, into the object store with no local branch,
# no checkout and no FETCH_HEAD, so the working tree and index are untouched.
# shellcheck disable=SC2034 # NP_* are read by the caller
np_diff_pr() {
  local dir="$1" pr="${2#\#}" gh="${NVIM_POPUP_GH:-gh}" info head base base_ref url title repo remote err
  np_diff_reset
  case "$pr" in
    '' | *[!0-9]*) NP_ERR="--pr needs a PR number: $2"; return 1 ;;
  esac
  command -v "$gh" >/dev/null 2>&1 || { NP_ERR="gh (GitHub CLI) not found"; return 1; }
  (CDPATH='' cd -- "$dir" && GH_PROMPT_DISABLED=1 "$gh" auth status) >/dev/null 2>&1 ||
    { NP_ERR="gh is not authenticated; run: gh auth login"; return 1; }
  info="$(CDPATH='' cd -- "$dir" && GH_PROMPT_DISABLED=1 "$gh" pr view "$pr" \
    --json headRefOid,baseRefOid,baseRefName,url,title \
    --jq '[.headRefOid, .baseRefOid, .baseRefName, .url, .title] | @tsv' 2>&1)" ||
    { NP_ERR="PR #$pr not found: $(printf '%s' "$info" | head -n 1)"; return 1; }
  IFS="$(printf '\t')" read -r head base base_ref url title <<<"$info"
  [ -n "$head" ] && [ -n "$base" ] || { NP_ERR="unexpected gh output for PR #$pr: $info"; return 1; }

  if ! git -C "$dir" cat-file -e "$head^{commit}" 2>/dev/null ||
    ! git -C "$dir" cat-file -e "$base^{commit}" 2>/dev/null; then
    repo="${url#*://*/}"
    repo="${repo%%/pull/*}"
    remote="$(np_pr_remote "$dir" "$repo")" || { NP_ERR="no git remote for $repo to fetch PR #$pr from"; return 1; }
    err="$(GIT_TERMINAL_PROMPT=0 git -C "$dir" fetch --quiet --no-tags --no-write-fetch-head \
      "$remote" "refs/pull/$pr/head" "refs/heads/$base_ref" 2>&1)" ||
      { NP_ERR="could not fetch PR #$pr from $remote: $(printf '%s' "$err" | head -n 1)"; return 1; }
    git -C "$dir" cat-file -e "$head^{commit}" 2>/dev/null ||
      { NP_ERR="PR #$pr head $head is not on $remote (pushed to since?); try again"; return 1; }
    git -C "$dir" cat-file -e "$base^{commit}" 2>/dev/null ||
      { NP_ERR="PR #$pr base $base_ref moved while fetching; try again"; return 1; }
  fi
  NP_LEFT="$(git -C "$dir" merge-base "$base" "$head" 2>/dev/null)" ||
    { NP_ERR="PR #$pr head and $base_ref have no common ancestor"; return 1; }
  NP_RIGHT="$head"
  NP_LABEL="PR #$pr ${title}"
}

# np_diff_target DIR KIND ARG — dispatch: KIND is worktree | branch | rev | pr.
# shellcheck disable=SC2034 # NP_* are read by the caller
np_diff_target() {
  case "$2" in
    worktree) np_diff_worktree "$1" ;;
    branch) np_diff_branch "$1" "$3" ;;
    rev) np_diff_rev "$1" "$3" ;;
    pr) np_diff_pr "$1" "$3" ;;
    *) np_diff_reset; NP_ERR="unknown diff kind: $2"; return 1 ;;
  esac
}

# np_diff_patch DIR LEFT RIGHT [PATH...] — unified diff LEFT → RIGHT (commits
# or trees), limited to PATHs (relative to DIR). Empty when they match.
np_diff_patch() {
  local dir="$1" left="$2" right="$3"
  shift 3
  git -C "$dir" -c core.quotepath=off diff --no-color --no-ext-diff "$left" "$right" -- "$@"
}
