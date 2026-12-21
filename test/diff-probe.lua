-- Test probe for diff mode, loaded with `nvim --cmd 'luafile test/diff-probe.lua'`.
-- When nvim-popup's diff view has opened (User NvimPopupDiffOpened), write
-- what it shows to $PROBE_OUT, then act as the user:
--   PROBE_EDIT=FILE   append "edited in diff view" to FILE and write it
--   PROBE_CLOSE=diffview  close with :DiffviewClose (nvim should then quit)
-- and otherwise quit with :qa!.
local out = {}
local function add(s)
  table.insert(out, s)
end

local function dump_diffview()
  local lib = require("diffview.lib")
  local view
  vim.wait(10000, function()
    view = lib.get_current_view()
    return view ~= nil and view.files ~= nil and view.files:len() > 0
  end, 50)
  if not view then
    add("NO_VIEW")
    return
  end
  add("LEFT=" .. tostring(view.left.commit or view.left.type))
  add("RIGHT=" .. tostring(view.right.commit or view.right.type))
  for _, f in view.files:iter() do
    add("FILE=" .. f.path)
  end
end

local function dump_builtin()
  for _, l in ipairs(vim.api.nvim_buf_get_lines(0, 0, -1, false)) do
    add("PATCH:" .. l)
  end
  for _, item in ipairs(vim.fn.getqflist()) do
    add("QF=" .. item.text .. "@" .. item.lnum)
  end
  add("MODIFIABLE=" .. tostring(vim.bo.modifiable))
end

vim.api.nvim_create_autocmd("User", {
  pattern = "NvimPopupDiffOpened",
  once = true,
  callback = function()
    vim.schedule(function()
      add("UI=" .. tostring(vim.g.nvim_popup_diff_ui))
      if vim.g.nvim_popup_diff_ui == "diffview" then
        dump_diffview()
      else
        dump_builtin()
      end
      vim.fn.writefile(out, vim.env.PROBE_OUT)
      if vim.env.PROBE_EDIT and vim.env.PROBE_EDIT ~= "" then
        vim.cmd("tabnew " .. vim.fn.fnameescape(vim.env.PROBE_EDIT))
        vim.api.nvim_buf_set_lines(0, -1, -1, false, { "edited in diff view" })
        vim.cmd("write")
        vim.cmd("tabclose")
      end
      if vim.env.PROBE_CLOSE == "diffview" then
        vim.cmd("DiffviewClose")
      else
        vim.cmd("qa!")
      end
    end)
  end,
})
