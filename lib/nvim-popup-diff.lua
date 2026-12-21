-- nvim-popup diff view. Loaded inside the popup by bin/nvim-popup-inner:
--
--   nvim -c 'lua dofile(vim.env.NVIM_POPUP_DIFF_LUA)'
--
-- Reads what to show from the launcher's state dir ($NVIM_POPUP_STATE):
--   diff_rev    diffview rev arg, e.g. "<sha>..<sha>"; empty = working tree
--   diff_paths  paths to limit the diff to, one per line (may be empty)
--   diff_opts   extra diffview options, one per line (may be empty)
--   diff.patch  the same diff as a unified patch, for the built-in view
--
-- $NVIM_POPUP_DIFF_UI picks the view: "auto" (default; diffview.nvim when it
-- can be loaded, else built-in), "diffview" or "builtin".
--
-- diffview: side-by-side, file-by-file, with a file panel. Closing it
-- (:DiffviewClose) quits nvim so the popup closes; :qa works too.
-- built-in: the patch, read-only, ft=diff; the quickfix list holds one entry
-- per file (]q / :cnext to jump, :copen for the list); :q closes.
--
-- Fires `User NvimPopupDiffOpened` once the view is open, with
-- vim.g.nvim_popup_diff_ui set to "diffview" or "builtin" (tests hook it).
-- Paths and revs never go into Lua or Vim source: they are read from files.

local state = vim.env.NVIM_POPUP_STATE

local function read_lines(name)
  local ok, lines = pcall(vim.fn.readfile, state .. "/" .. name)
  if not ok then
    return {}
  end
  return vim.tbl_filter(function(l)
    return l ~= ""
  end, lines)
end

local function opened(ui)
  vim.g.nvim_popup_diff_ui = ui
  vim.api.nvim_exec_autocmds("User", { pattern = "NvimPopupDiffOpened", modeline = false })
end

local function open_diffview()
  local ok, diffview = pcall(require, "diffview")
  if not ok then
    return false
  end
  local args = {}
  local rev = read_lines("diff_rev")[1]
  if rev then
    table.insert(args, rev)
  end
  vim.list_extend(args, read_lines("diff_opts"))
  local paths = read_lines("diff_paths")
  if #paths > 0 then
    table.insert(args, "--")
    vim.list_extend(args, paths)
  end
  -- Closing the diff view is closing the popup.
  vim.api.nvim_create_autocmd("User", {
    pattern = "DiffviewViewClosed",
    once = true,
    callback = function()
      vim.schedule(function()
        local quit_ok, err = pcall(vim.cmd, "qa")
        if not quit_ok then
          vim.notify(tostring(err), vim.log.levels.WARN)
        end
      end)
    end,
  })
  diffview.open(args)
  opened("diffview")
  return true
end

-- One quickfix entry per file in the patch, at its `diff --git` line.
local function patch_files(buf)
  local items, pending = {}, nil
  local function flush(name)
    if pending then
      table.insert(items, { bufnr = buf, lnum = pending.lnum, col = 1, text = name or pending.header })
      pending = nil
    end
  end
  for lnum, line in ipairs(vim.api.nvim_buf_get_lines(buf, 0, -1, false)) do
    if line:match("^diff %-%-git ") then
      flush()
      pending = { lnum = lnum, header = line:sub(12) }
    elseif pending and line:match("^%-%-%- a/") then
      pending.old = line:sub(7)
    elseif pending and line:match("^%+%+%+ ") then
      local new = line:match("^%+%+%+ b/(.*)$")
      flush(new or pending.old)
    end
  end
  flush()
  return items
end

local function open_builtin()
  vim.cmd("edit " .. vim.fn.fnameescape(state .. "/diff.patch"))
  local buf = vim.api.nvim_get_current_buf()
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].bufhidden = "hide"
  vim.bo[buf].filetype = "diff"
  vim.bo[buf].modifiable = false
  vim.bo[buf].readonly = true
  local items = patch_files(buf)
  vim.fn.setqflist({}, " ", { title = "nvim-popup diff", items = items })
  -- Headless (tests) would print this to stdout, so only show it on a UI.
  if #vim.api.nvim_list_uis() > 0 then
    vim.api.nvim_echo({
      { string.format("%d file(s) changed: ]q / :cnext next file, :copen list, :q close", #items) },
    }, false, {})
  end
  opened("builtin")
end

local ui = vim.env.NVIM_POPUP_DIFF_UI or "auto"
if ui ~= "builtin" then
  local ok, res = pcall(open_diffview)
  if ok and res then
    return
  end
  if not ok then
    vim.notify("nvim-popup: diffview failed, showing the plain diff: " .. tostring(res), vim.log.levels.WARN)
  elseif ui == "diffview" then
    vim.notify("nvim-popup: diffview.nvim is not installed, showing the plain diff", vim.log.levels.WARN)
  end
end
open_builtin()
