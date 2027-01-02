-- Structured multi-line Capture with templates, Visual selection & draft recovery for Inkstone Org.
-- Adapted in part from xheisenbugx/org.nvim (MIT License) for safe static template placeholders.
-- Pure Lua, zero external dependencies, ZERO load/loadstring/%(sexp), strict DAG (uses injected ctx).
local platform = require("inkstone.core.platform")
local org_parser = require("inkstone.plugins.org_parser")

local M = {}

M.DEFAULT_TEMPLATES = {
  {
    key = "task",
    name = "Task",
    target = "inbox",
    template = "- [ ] %?",
  },
  {
    key = "heading",
    name = "Heading",
    target = "inbox",
    template = "## TODO %?\n\n- [ ] ",
  },
  {
    key = "journal",
    name = "Journal",
    target = "journal",
    section = "## 进展与记录",
    template = "### %H:%M %?\n\n",
  },
  {
    key = "meeting",
    name = "Meeting",
    target = "journal",
    section = "## 进展与记录",
    template = "### TODO 会议：%? @due(%t)\n\n- 参与人：\n- 议题：\n- 行动项：\n  - [ ] ",
  },
  {
    key = "code",
    name = "Code/Bug",
    target = "project",
    template = "## TODO [#B] %?\n\n来源：%l\n\n```%L\n%i\n```\n",
  },
}

local capture_state = {
  buf = nil,
  win = nil,
  modal_id = nil,
  origin_buf = nil,
  origin_win = nil,
  template_key = "task",
  target = "inbox",         -- "inbox" | "journal" | "project" | "custom"
  custom_target = nil,      -- { file, heading_lnum, level, label }
  tags = {},
  ref = nil,
  no_ref = false,
  vars = {},
  init_text = "",
  on_saved = nil,
  ctx = nil,
}

local last_draft = nil -- { lines, target, custom_target, prio, due, sched, tags, ref, template_key }

local function merged_templates()
  local list = {}
  local by_key = {}
  for _, t in ipairs(M.DEFAULT_TEMPLATES) do
    local copy = vim.deepcopy(t)
    list[#list + 1] = copy
    by_key[copy.key] = copy
  end
  local user = vim.g.inkstone_org_capture_templates
  if type(user) == "table" then
    for k, v in pairs(user) do
      if type(v) == "table" and v.template then
        local tkey = tostring(v.key or k)
        local entry = {
          key = tkey,
          name = tostring(v.name or v.description or tkey),
          target = v.target or "inbox",
          section = v.section,
          template = tostring(v.template),
        }
        if by_key[tkey] then
          for i, item in ipairs(list) do
            if item.key == tkey then list[i] = entry; break end
          end
        else
          list[#list + 1] = entry
        end
        by_key[tkey] = entry
      end
    end
  end
  return list, by_key
end

local function dedent_text(text)
  if type(text) ~= "string" or text == "" then return "" end
  local lines = vim.split(text:gsub("\r\n", "\n"), "\n", { plain = true })
  local min_ind = nil
  for _, l in ipairs(lines) do
    if vim.trim(l) ~= "" then
      local ws = (l:match("^(%s*)") or ""):gsub("\t", "    ")
      if not min_ind or #ws < min_ind then min_ind = #ws end
    end
  end
  if not min_ind or min_ind == 0 then return table.concat(lines, "\n") end
  for i, l in ipairs(lines) do
    if vim.trim(l) ~= "" then
      local ws, rest = l:match("^(%s*)(.*)$")
      local exp = (ws or ""):gsub("\t", "    ")
      lines[i] = (#exp > min_ind and string.rep(" ", #exp - min_ind) or "") .. rest
    end
  end
  return table.concat(lines, "\n")
end

--- Expand safe static template placeholders (`%?`, `%i`, `%f`, `%F`, `%l`, `%L`, `%t`, `%T`, `%H:%M`).
--- ZERO code execution (`load`/`loadstring`/`%(sexp)` strictly forbidden).
---@param tpl string
---@param vars table|nil
---@return string[] lines, integer cursor_row1, integer cursor_col0
function M._expand_template(tpl, vars)
  vars = vars or {}
  local today = vars.today or org_parser.today_str(0)
  local hm = vars.time or os.date("%H:%M")
  local now_full = today .. " " .. hm
  local sel = dedent_text(vars.selection or "")
  local expanded = tostring(tpl or "")
  expanded = expanded:gsub("%%H:%%M", function() return hm end)
  expanded = expanded:gsub("%%t", function() return today end)
  expanded = expanded:gsub("%%T", function() return now_full end)
  expanded = expanded:gsub("%%f", function() return tostring(vars.filename or "") end)
  expanded = expanded:gsub("%%F", function() return tostring(vars.filepath or "") end)
  expanded = expanded:gsub("%%l", function() return tostring(vars.ref or "") end)
  expanded = expanded:gsub("%%L", function() return tostring(vars.lang or "") end)
  expanded = expanded:gsub("%%i", function() return sel end)

  local lines = vim.split(expanded:gsub("\r\n", "\n"), "\n", { plain = true })
  local cur_r, cur_c = 1, #(lines[1] or "")
  for i, l in ipairs(lines) do
    local s, e = l:find("%?", 1, true)
    if s then
      cur_r = i
      cur_c = s - 1
      lines[i] = l:sub(1, s - 1) .. l:sub(e + 1)
      break
    end
  end
  return lines, cur_r, cur_c
end

function M.template_keys()
  local list = merged_templates()
  local keys = {}
  for _, t in ipairs(list) do keys[#keys + 1] = t.key end
  return keys
end

local function abbreviate_home(abs_path)
  local norm = platform.normalize(abs_path or "")
  local home = platform.normalize(vim.fn.expand("~"))
  if home ~= "" and norm:sub(1, #home + 1) == (home .. "/") then
    return "~" .. norm:sub(#home + 1)
  end
  return norm
end

local function build_vars(ctx, origin_buf, origin_win, opts)
  opts = opts or {}
  local name = (origin_buf and vim.api.nvim_buf_is_valid(origin_buf) and vim.bo[origin_buf].buftype == "")
    and vim.api.nvim_buf_get_name(origin_buf) or ""
  local fname = name ~= "" and vim.fn.fnamemodify(name, ":t") or ""
  local lang = (origin_buf and vim.api.nvim_buf_is_valid(origin_buf)) and (vim.bo[origin_buf].filetype or "") or ""
  local ref = opts.ref
  if ref == nil and not opts.no_ref then
    ref = ctx.code_ref_for_cursor(origin_buf, origin_win, { target = opts.target or "inbox" })
  end
  return {
    today = org_parser.today_str(0),
    time = os.date("%H:%M"),
    filename = fname,
    filepath = name ~= "" and abbreviate_home(name) or "",
    ref = ref or "",
    lang = lang,
    selection = opts.selection or "",
  }
end

local function apply_meta_to_block(lines, meta)
  local out = vim.deepcopy(lines)
  if #out == 0 then return out end
  local first = out[1]
  if meta.prio and meta.prio ~= "" and not first:find("%[#[ABC]%]") then
    local h_pfx, h_rest = first:match("^(#+%s+%u+%s+)(.*)$")
    if h_pfx then
      first = h_pfx .. "[#" .. meta.prio .. "] " .. h_rest
    else
      local cb_pfx, cb_rest = first:match("^(%s*[%-%*%+]%s+%[[%s/xX%-]%])%s*(.*)$")
      if cb_pfx then
        first = cb_pfx .. " [#" .. meta.prio .. "] " .. cb_rest
      else
        first = "[#" .. meta.prio .. "] " .. first
      end
    end
  end
  if meta.tags and #meta.tags > 0 then
    local tag_str = ":" .. table.concat(meta.tags, ":") .. ":"
    if not first:find(tag_str, 1, true) then
      first = first:gsub("%s+$", "") .. " " .. tag_str
    end
  end
  for _, kind in ipairs({ "due", "sched" }) do
    if meta[kind] then first = org_parser.set_date_on_line(first, kind, meta[kind]) end
  end
  if meta.ref and meta.ref ~= "" and not meta.no_ref then
    local joined = table.concat(out, "\n")
    if not joined:find(meta.ref, 1, true) then
      first = first:gsub("%s+$", "") .. " (ref: " .. meta.ref .. ")"
    end
  end
  out[1] = first
  return out
end

local function write_capture_block(ctx, target_kind, custom_target, block_lines, tpl_section, origin_bufnr)
  local gdir = ctx.org_dir()
  local path, initial_lines, section_hdr
  if target_kind == "custom" and custom_target and custom_target.file then
    path = platform.normalize(custom_target.file)
    initial_lines = {}
  elseif target_kind == "journal" then
    local jdir = platform.join(gdir, "journal")
    path = platform.join(jdir, org_parser.today_str(0) .. ".md")
    initial_lines = { "# " .. org_parser.today_str(0) .. " 工作日志", "", "## 进展与记录", "" }
    section_hdr = tpl_section or "## 进展与记录"
  elseif target_kind == "project" then
    path = platform.join(ctx.project_root_for(origin_bufnr, { exclude_org_dir = true }) or vim.fn.getcwd(), "TODO.md")
    initial_lines = { "# Project TODO", "" }
  else
    path = platform.join(gdir, "inbox.md")
    initial_lines = { "# Inbox", "" }
  end
  local ok_dir, derr = pcall(ctx.ensure_dir, vim.fs.dirname(path))
  if not ok_dir then
    vim.notify(tostring(derr), vim.log.levels.ERROR)
    return nil
  end
  local lines = ctx.read_or_create(path, initial_lines)
  if not lines then return nil end

  if target_kind == "custom" and custom_target and custom_target.expected
    and not vim.deep_equal(lines, custom_target.expected) then
    vim.notify("[Org] 目标内容已变化，请重新选择", vim.log.levels.WARN)
    return nil
  end
  local insert_at = #lines + 1
  if target_kind == "custom" and custom_target and custom_target.heading_lnum then
    local hs, he = org_parser.subtree_range(lines, custom_target.heading_lnum)
    if hs and he then
      insert_at = he + 1
      while insert_at > hs + 1 and vim.trim(lines[insert_at - 1] or "") == "" do
        insert_at = insert_at - 1
      end
    end
  elseif section_hdr then
    for i, l in ipairs(lines) do
      if vim.trim(l) == section_hdr then
        local hs, he = org_parser.subtree_range(lines, i)
        if hs and he then
          insert_at = he + 1
          while insert_at > hs + 1 and vim.trim(lines[insert_at - 1] or "") == "" do
            insert_at = insert_at - 1
          end
        end
        break
      end
    end
  end

  local ins = vim.deepcopy(block_lines)
  while #ins > 1 and vim.trim(ins[#ins]) == "" do table.remove(ins) end
  if target_kind == "custom" and custom_target and custom_target.heading_lnum then
    local level = custom_target.level
    if (ins[1] or ""):match("^#+%s+") and level >= 6 then
      vim.notify("[Org] H6 下无法再插入子标题", vim.log.levels.WARN)
      return nil
    end
    ins = require("inkstone.plugins.org_store").adjust_block(ins, "heading", level)
  end
  local is_heading = (ins[1] or ""):match("^#+%s+") ~= nil
  if insert_at > 1 and vim.trim(lines[insert_at - 1] or "") ~= "" and is_heading then
    table.insert(ins, 1, "")
  end
  if insert_at <= #lines and vim.trim(lines[insert_at] or "") ~= "" and is_heading then
    ins[#ins + 1] = ""
  end
  for i = #ins, 1, -1 do
    table.insert(lines, insert_at, ins[i])
  end
  lines = org_parser.update_cookies(lines, { changed_lnums = { [math.min(#lines, insert_at)] = true } })
  if not ctx.persist_lines(path, lines) then return nil end
  local lb = ctx.find_loaded_buf(path)
  if lb then ctx.refresh_buf_decorations(lb) end
  vim.notify("Captured to " .. vim.fn.fnamemodify(path, ":t"), vim.log.levels.INFO)
  return path, ins[1]
end

local function close_capture(skip_restore_win)
  local ok_ui, ui = pcall(require, "inkstone.plugins.ui")
  if ok_ui and ui.pop_modal and capture_state.modal_id then
    ui.pop_modal(capture_state.modal_id)
  end
  capture_state.modal_id = nil
  if capture_state.win and vim.api.nvim_win_is_valid(capture_state.win) then
    pcall(vim.api.nvim_win_close, capture_state.win, true)
  end
  capture_state.win = nil
  capture_state.buf = nil
  pcall(vim.cmd.stopinsert)
  if not skip_restore_win and capture_state.origin_win and vim.api.nvim_win_is_valid(capture_state.origin_win) then
    pcall(vim.api.nvim_set_current_win, capture_state.origin_win)
  end
end

local function update_capture_chrome()
  if not capture_state.win or not vim.api.nvim_win_is_valid(capture_state.win) then return end
  local _, by_key = merged_templates()
  local tpl = by_key[capture_state.template_key] or M.DEFAULT_TEMPLATES[1]
  local t_label
  if capture_state.target == "custom" and capture_state.custom_target then
    t_label = capture_state.custom_target.label
  elseif capture_state.target == "journal" then
    t_label = "Journal"
  elseif capture_state.target == "project" then
    t_label = "Project TODO"
  else
    t_label = "Inbox"
  end
  local meta_bits = {
    "Tpl:" .. tpl.name,
    "-> " .. t_label,
  }
  if #capture_state.tags > 0 then meta_bits[#meta_bits + 1] = ":" .. table.concat(capture_state.tags, ":") .. ":" end
  local title = " Capture | " .. table.concat(meta_bits, "  ") .. " "

  local f_bits = { "<C-s>保存", "<CR>换行", "<C-x>模板", "<C-t>目标", "<C-d>截止", "<C-g>计划", "<C-p>优" }
  if capture_state.ref and not capture_state.no_ref then
    f_bits[#f_bits + 1] = "ref:" .. capture_state.ref
  end
  if last_draft then
    f_bits[#f_bits + 1] = "<C-r>恢复草稿"
  end
  pcall(vim.api.nvim_win_set_config, capture_state.win, {
    title = title,
    title_pos = "left",
    footer = { { " " .. table.concat(f_bits, "  ") .. " ", "FloatFooter" } },
    footer_pos = "left",
  })
end

local function is_modified_draft()
  if not capture_state.buf or not vim.api.nvim_buf_is_valid(capture_state.buf) then return false end
  local cur = table.concat(vim.api.nvim_buf_get_lines(capture_state.buf, 0, -1, false), "\n")
  return vim.trim(cur) ~= "" and cur ~= capture_state.init_text
end

local function save_current_to_draft()
  if not capture_state.buf or not vim.api.nvim_buf_is_valid(capture_state.buf) then return end
  last_draft = {
    lines = vim.api.nvim_buf_get_lines(capture_state.buf, 0, -1, false),
    target = capture_state.target,
    custom_target = capture_state.custom_target and vim.deepcopy(capture_state.custom_target) or nil,
    tags = vim.deepcopy(capture_state.tags),
    ref = capture_state.ref,
    no_ref = capture_state.no_ref,
    template_key = capture_state.template_key,
  }
end

function M.open(ctx, opts)
  opts = opts or {}
  capture_state.ctx = ctx
  local origin_buf = vim.api.nvim_get_current_buf()
  local origin_win = vim.api.nvim_get_current_win()
  local init_target = opts.target or "inbox"
  local ref = not opts.no_ref and (opts.ref or ctx.code_ref_for_cursor(origin_buf, origin_win, { target = init_target })) or nil

  -- Programmatic capture. Interactive callers confirm before dispatch.
  if opts.text and vim.trim(opts.text) ~= "" then
    local prio_str = opts.prio and (" [#" .. opts.prio .. "]") or ""
    local ref_str = (ref and ref ~= "") and (" (ref: " .. ref .. ")") or ""
    local line = "- [ ]" .. prio_str .. " " .. vim.trim(opts.text) .. ref_str
    local path, saved_line = write_capture_block(ctx, init_target, opts.custom_target, { line }, nil, origin_buf)
    if path and type(opts.on_saved) == "function" then opts.on_saved(path, saved_line) end
    return path, saved_line
  end

  close_capture(true)
  local tpl_list, by_key = merged_templates()
  local tpl_key = opts.template or (opts.selection and opts.selection ~= "" and "code" or "task")
  local tpl = by_key[tpl_key] or tpl_list[1]
  local vars = build_vars(ctx, origin_buf, origin_win, {
    target = opts.target or tpl.target,
    ref = ref,
    no_ref = opts.no_ref,
    selection = opts.selection,
  })
  local exp_lines, cur_r, cur_c = M._expand_template(tpl.template, vars)

  capture_state.origin_buf = origin_buf
  capture_state.origin_win = origin_win
  capture_state.template_key = tpl.key
  capture_state.target = opts.target or tpl.target or "inbox"
  capture_state.custom_target = opts.custom_target
  exp_lines = apply_meta_to_block(exp_lines, { prio = opts.prio, due = opts.due, sched = opts.sched })
  capture_state.tags = opts.tags and vim.deepcopy(opts.tags) or {}
  capture_state.ref = ref
  capture_state.no_ref = opts.no_ref == true
  capture_state.vars = vars
  capture_state.init_text = table.concat(exp_lines, "\n")
  capture_state.on_saved = opts.on_saved

  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].filetype = "markdown"
  vim.b[buf].inkstone_status_hints = {
    label = "Capture",
    hints = {
      { "<C-s>", "保存" }, { "<CR>", "换行" }, { "<C-x>", "模板" },
      { "<C-t>", "目标" }, { "<C-f>", "选标题" }, { "<C-d/g>", "日期" },
      { "<C-p>", "优" }, { "<C-k>", "标签" }, { "<C-c>", "取消" },
    },
  }
  local width = math.min(math.max(66, vim.o.columns - 14), 98)
  local height = math.max(7, math.min(14, math.floor(vim.o.lines * 0.35)))
  local row = math.max(1, math.floor((vim.o.lines - height - 2) / 2))
  local col = math.max(0, math.floor((vim.o.columns - width) / 2))
  local ok_ui, ui = pcall(require, "inkstone.plugins.ui")
  local layer = (ok_ui and ui.float_depth) and (ui.float_depth() + 1) or 1
  local win = vim.api.nvim_open_win(buf, true, {
    relative = "editor",
    row = row,
    col = col,
    width = width,
    height = height,
    style = "minimal",
    border = "rounded",
    zindex = 50 + layer * 10,
    title = " Capture ",
    title_pos = "left",
  })
  vim.wo[win].winhighlight = (ok_ui and ui.float_winhighlight)
    and ui.float_winhighlight(layer, layer <= 1 and "InkstonePickerPrompt" or nil, { focused = true })
    or "NormalFloat:NormalFloat,FloatBorder:InkstoneFloatBorderFocus,FloatTitle:InkstonePickerPrompt"
  if ok_ui and type(ui.apply_prose_wrap) == "function" then
    ui.apply_prose_wrap(win, nil)
  end

  vim.api.nvim_buf_set_lines(buf, 0, -1, false, exp_lines)
  pcall(vim.api.nvim_win_set_cursor, win, {
    math.max(1, math.min(#exp_lines, cur_r)),
    math.max(0, cur_c),
  })
  capture_state.buf = buf
  capture_state.win = win
  update_capture_chrome()

  if ok_ui then
    if type(ui.push_modal) == "function" then
      capture_state.modal_id = ui.push_modal({ wins = { win }, primary_win = win, restore_insert = true })
    end
    if type(ui.lock_float_keys) == "function" then
      ui.lock_float_keys(buf, {
        mode = "strict",
        allow = type(ui.input_edit_allow) == "function" and ui.input_edit_allow() or nil,
      })
    end
    if type(ui.attach_readline) == "function" then
      ui.attach_readline(buf)
    end
  end

  local function apply_template(next_tpl)
    if not next_tpl then return end
    local lns, cr, cc = M._expand_template(next_tpl.template, capture_state.vars)
    capture_state.template_key = next_tpl.key
    capture_state.target = next_tpl.target or "inbox"
    capture_state.custom_target = nil
    capture_state.init_text = table.concat(lns, "\n")
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lns)
    pcall(vim.api.nvim_win_set_cursor, win, { cr, cc })
    update_capture_chrome()
  end

  local function do_save()
    if not vim.api.nvim_buf_is_valid(buf) then return end
    local raw_lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    local non_empty = false
    for _, l in ipairs(raw_lines) do if vim.trim(l) ~= "" then non_empty = true; break end end
    if not non_empty then
      close_capture()
      return
    end
    local _, bk = merged_templates()
    local cur_tpl = bk[capture_state.template_key]
    local block = apply_meta_to_block(raw_lines, {
      tags = capture_state.tags,
      ref = capture_state.ref,
      no_ref = capture_state.no_ref,
    })
    local due = org_parser.extract_date_attr(block[1], "due")
    local sched = org_parser.extract_date_attr(block[1], "sched")
    local valid, err = org_parser.check_sched_vs_due(due and due.raw, sched and sched.raw)
    if not valid then
      vim.notify(err, vim.log.levels.WARN)
      return
    end
    local path, saved_line = write_capture_block(
      ctx,
      capture_state.target,
      capture_state.custom_target,
      block,
      cur_tpl and cur_tpl.section or nil,
      capture_state.origin_buf
    )
    if not path then
      save_current_to_draft()
      vim.notify("[Org] Capture 写入失败，草稿已暂存（下次按 <C-r> 可恢复）", vim.log.levels.ERROR)
      return
    end
    last_draft = nil
    local cb = capture_state.on_saved
    close_capture()
    if type(cb) == "function" then cb(path, saved_line) end
  end

  local function request_close()
    if is_modified_draft() and ok_ui and type(ui.confirm) == "function" then
      ui.confirm("放弃当前 Capture 草稿？（确认后仍可通过 <C-r> 恢复）", {
        confirm_label = "放弃草稿",
        cancel_label = "继续编辑",
        danger = true,
      }, function(confirmed)
        if not confirmed then return end
        save_current_to_draft()
        close_capture()
      end)
      return
    end
    close_capture()
  end

  local o = { buf = buf, silent = true, nowait = true }
  vim.keymap.set({ "i", "n" }, "<C-s>", function()
    local tick = vim.b[buf].changedtick
    ui.confirm("保存 Capture 到所选目标？", { confirm_label = "保存" }, function(ok)
      if ok and capture_state.buf == buf and tick == vim.b[buf].changedtick then do_save() end
    end)
  end, o)
  vim.keymap.set({ "i", "n" }, "<C-c>", request_close, o)
  vim.keymap.set("n", "<Esc>", request_close, o)
  vim.keymap.set("n", "q", request_close, o)

  vim.keymap.set({ "i", "n" }, "<C-x>", function()
    if not ok_ui or type(ui.choose) ~= "function" then return end
    local list = merged_templates()
    local choices = { { id = "cancel", label = "取消" } }
    local map = {}
    for _, t in ipairs(list) do
      choices[#choices + 1] = { id = t.key, label = string.format("%s (%s -> %s)", t.name, t.key, t.target) }
      map[t.key] = t
    end
    ui.choose("选择 Capture 模板", choices, { cancel_id = "cancel" }, function(id)
      if not id or id == "cancel" then return end
      if is_modified_draft() then
        ui.confirm("当前草稿已有编辑，切换模板将替换正文，是否继续？", {
          confirm_label = "替换", cancel_label = "取消", danger = true,
        }, function(ok) if ok then apply_template(map[id]) end end)
      else
        apply_template(map[id])
      end
    end)
  end, o)

  vim.keymap.set({ "i", "n" }, "<C-t>", function()
    if capture_state.target == "inbox" then capture_state.target = "journal"
    elseif capture_state.target == "journal" then capture_state.target = "project"
    else capture_state.target = "inbox" end
    capture_state.custom_target = nil
    if not capture_state.no_ref then
      capture_state.ref = ctx.code_ref_for_cursor(capture_state.origin_buf, capture_state.origin_win, { target = capture_state.target })
    end
    update_capture_chrome()
  end, o)

  vim.keymap.set({ "i", "n" }, "<C-f>", function()
    local ok_p, picker = pcall(require, "inkstone.plugins.picker")
    if not ok_p then return end
    local targets = ctx.collect_refile_targets(capture_state.origin_buf)
    if #targets == 0 then return end
    local items = {}
    for _, t in ipairs(targets) do
      items[#items + 1] = { text = t.label, path = t.file, lnum = t.heading_lnum or 1, target = t }
    end
    picker.open({
      items = items,
      title = "Capture -> 目标文件/标题",
      on_choice = function(item)
        if item and item.target then
          capture_state.target = "custom"
          capture_state.custom_target = item.target
          update_capture_chrome()
        end
        if capture_state.win and vim.api.nvim_win_is_valid(capture_state.win) then
          pcall(vim.api.nvim_set_current_win, capture_state.win)
        end
      end,
    })
  end, o)

  -- Keep template defaults, manual edits and picker changes in one place.
  local function first_line()
    return vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] or ""
  end

  vim.keymap.set({ "i", "n" }, "<C-p>", function()
    local line = org_parser.cycle_priority_line(first_line())
    vim.api.nvim_buf_set_lines(buf, 0, 1, false, { line })
  end, o)

  local function edit_date(kind)
    local line = first_line()
    local own = org_parser.extract_date_attr(line, kind)
    local other = org_parser.extract_date_attr(line, kind == "due" and "sched" or "due")
    ctx.open_date_picker(kind == "due" and "Capture Deadline: " or "Capture Schedule: ",
      own and own.raw or org_parser.today_str(0), function(val)
        if capture_state.buf ~= buf or first_line() ~= line then return end
        if val ~= nil then
          local resolved = org_parser.resolve_date_input(val)
          if resolved then
            vim.api.nvim_buf_set_lines(buf, 0, 1, false, { org_parser.set_date_on_line(line, kind, resolved) })
          end
        end
        if vim.api.nvim_win_is_valid(win) then vim.api.nvim_set_current_win(win) end
      end, { kind = kind, other_date = other and other.raw })
  end
  vim.keymap.set({ "i", "n" }, "<C-d>", function() edit_date("due") end, o)
  vim.keymap.set({ "i", "n" }, "<C-g>", function() edit_date("sched") end, o)

  vim.keymap.set({ "i", "n" }, "<C-k>", function()
    local existing = table.concat(capture_state.tags, ",")
    vim.ui.input({ prompt = "标签 (逗号分隔，空清空): ", default = existing }, function(val)
      if val ~= nil then
        local list = {}
        local seen = {}
        for tok in val:gsub("，", ","):gmatch("[^,%s:]+") do
          local clean = vim.trim(tok)
          if clean ~= "" and not seen[clean] then
            seen[clean] = true
            list[#list + 1] = clean
          end
        end
        capture_state.tags = list
        update_capture_chrome()
      end
      if capture_state.win and vim.api.nvim_win_is_valid(capture_state.win) then
        pcall(vim.api.nvim_set_current_win, capture_state.win)
      end
    end)
  end, o)

  vim.keymap.set({ "i", "n" }, "<C-o>", function()
    capture_state.no_ref = not capture_state.no_ref
    if not capture_state.no_ref and not capture_state.ref then
      capture_state.ref = ctx.code_ref_for_cursor(capture_state.origin_buf, capture_state.origin_win, { target = capture_state.target })
    end
    update_capture_chrome()
  end, o)

  vim.keymap.set({ "i", "n" }, "<C-r>", function()
    if not last_draft then
      vim.notify("[Org] 当前无暂存草稿", vim.log.levels.INFO)
      return
    end
    ui.confirm("用上次草稿覆盖当前内容？", { confirm_label = "恢复", danger = true }, function(ok)
      if not ok or capture_state.buf ~= buf or not last_draft then return end
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, last_draft.lines)
      capture_state.target = last_draft.target or "inbox"
      capture_state.custom_target = last_draft.custom_target
      capture_state.tags = vim.deepcopy(last_draft.tags or {})
      capture_state.ref = last_draft.ref
      capture_state.no_ref = last_draft.no_ref == true
      capture_state.template_key = last_draft.template_key or "task"
      update_capture_chrome()
      vim.notify("[Org] 已恢复上次未保存的草稿", vim.log.levels.INFO)
    end)
  end, o)

  if #vim.api.nvim_list_uis() > 0 then
    vim.cmd.startinsert({ bang = true })
  end
  return buf, win
end

function M.teardown()
  close_capture(true)
end

M._win = function() return (capture_state.win and vim.api.nvim_win_is_valid(capture_state.win)) and capture_state.win or nil end
M._buf = function() return (capture_state.buf and vim.api.nvim_buf_is_valid(capture_state.buf)) and capture_state.buf or nil end
M._last_draft = function() return last_draft end
M._clear_draft = function() last_draft = nil end

return M
