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
