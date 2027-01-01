-- Name:         inkstone
-- Description:  Balanced dark colorscheme inspired by Tokyo Night, Catppuccin Mocha,
--               Kanagawa Wave, and Gruvbox Material, with adaptive TrueColor,
--               256-color, and 16/8-color ANSI terminal support.
-- Ported & upgraded to native Neovim Lua with Diagnostics, Semantic Tokens,
-- Treesitter, and Inkstone plugin UI highlight groups.

vim.o.background = "dark"
vim.cmd("highlight clear")
if vim.fn.exists("syntax_on") == 1 then
  vim.cmd("syntax reset")
end

vim.g.colors_name = "inkstone"

local ok_plat, platform = pcall(require, "inkstone.core.platform")
local gui_running = vim.fn.has("gui_running") == 1
local termguicolors = vim.o.termguicolors or gui_running
-- Select adaptive 256/16/8-color cterm fallbacks when not in GUI so both
-- modern terminals (e.g. Apple_Terminal) and low-color terminals degrade cleanly.
local t_co = gui_running and -1 or ((ok_plat and type(platform.term_colors) == "function") and platform.term_colors() or 256)
local transparent = vim.g.inkstone_transparent == true or vim.g.inkstone_transparent == 1

-- Italics support: GUI, Unix, and modern TrueColor Windows terminals.
local italics = ok_plat and platform.supports_italics() or (gui_running or vim.fn.has("win32") == 0)

if termguicolors then
  local ansi = {
    "#1c1e26", "#f7768e", "#9ece6a", "#e5c07b",
    "#7aa2f7", "#bb9af7", "#4fd6be", "#d8dee9",
    "#525a70", "#ff8da1", "#b5e383", "#f2cf8d",
    "#94b8ff", "#cfaeff", "#6ee8d2", "#ffffff",
  }
  for i, hex in ipairs(ansi) do
    vim.g["terminal_color_" .. (i - 1)] = hex
  end
end

local function map_8color(val, is_bg)
  if val == nil or val == "NONE" then
    return val
  end
  local n = tonumber(val)
  if n and n >= 8 and n <= 15 then
    if not is_bg and n == 8 then
      return 7
    end
    return n - 8
  end
  return n or val
end

local function normalize_color(val)
  if val == nil or val == "" or val == "NONE" then
    return nil
  end
  local n = tonumber(val)
  if n then
    return n
  end
  return val
end

---@param group string
---@param gfg string|nil
---@param gbg string|nil
---@param c256fg number|string|nil
---@param c256bg number|string|nil
---@param c16fg number|string|nil
---@param c16bg number|string|nil
---@param attr string|table|nil
---@param sp string|nil
local function hi(group, gfg, gbg, c256fg, c256bg, c16fg, c16bg, attr, sp)
  local spec = {}
  local fg = normalize_color(gfg)
  local bg = normalize_color(gbg)
  if fg then spec.fg = fg end
  if bg then spec.bg = bg end
  if sp and sp ~= "" and sp ~= "NONE" then spec.sp = sp end

  local use_c256 = t_co >= 256
  local use_c16 = (not use_c256) and t_co >= 16
  local use_c8 = (not use_c256) and (not use_c16) and t_co >= 8

  if use_c256 then
    local cfg = normalize_color(c256fg)
    local cbg = normalize_color(c256bg)
    if cfg then spec.ctermfg = cfg end
    if cbg then spec.ctermbg = cbg end
  elseif use_c16 then
    local cfg = normalize_color(c16fg)
    local cbg = normalize_color(c16bg)
    if cfg then spec.ctermfg = cfg end
    if cbg then spec.ctermbg = cbg end
  elseif use_c8 then
    local cfg = map_8color(normalize_color(c16fg), false)
    local cbg = map_8color(normalize_color(c16bg), true)
    if type(cfg) == "number" and type(cbg) == "number" and cfg == cbg then
      cfg = (cbg == 7) and 0 or 7
    end
    if cfg then spec.ctermfg = cfg end
    if cbg then spec.ctermbg = cbg end
  end

  local cterm_flags = {}
  local attr_list = {}
  if type(attr) == "string" and attr ~= "" and attr ~= "NONE" then
    for part in attr:gmatch("[^,]+") do
      attr_list[#attr_list + 1] = part
    end
  elseif type(attr) == "table" then
    attr_list = attr
  end

  for _, part in ipairs(attr_list) do
    if part == "italic" and not italics then
      -- skip italic when unsupported
    elseif part == "undercurl" then
      spec.undercurl = true
      cterm_flags.underline = true
    else
      spec[part] = true
      cterm_flags[part] = true
    end
  end

  if next(cterm_flags) ~= nil then
    spec.cterm = cterm_flags
  end

  vim.api.nvim_set_hl(0, group, spec)
end

local function link(group, target)
  vim.api.nvim_set_hl(0, group, { link = target })
end

-- ---------------------------------------------------------------------------
-- Core UI
-- ---------------------------------------------------------------------------
local normal_gbg = transparent and "NONE" or "#1c1e26"
local normal_c256bg = transparent and "NONE" or 234
local sidebar_gbg = transparent and "NONE" or "#181a22"
local sidebar_c256bg = transparent and "NONE" or 233

hi("Normal",         "#d8dee9", normal_gbg, 253, normal_c256bg, 7, "NONE", "NONE")
link("NormalNC",     "Normal")
link("Terminal",     "Normal")
hi("InkstoneSidebar",         "#d8dee9", sidebar_gbg, 253, sidebar_c256bg, 7, "NONE", "NONE")
hi("InkstoneSidebarWinBar",   "#9aa5ce", sidebar_gbg, 146, sidebar_c256bg, 7, "NONE", "bold")
hi("InkstoneSidebarWinBarNC", "#8590b0", sidebar_gbg, 103, sidebar_c256bg, 8, "NONE", "NONE")
hi("InkstoneModalBackdrop",   "NONE",    "#11131a",   "NONE", 233,         "NONE", 0, "NONE")
hi("InkstoneResizeGuide",     "#7aa2f7", "NONE",      111, "NONE",         12,"NONE", "bold")

hi("NormalFloat",    "#d8dee9", "#252936",  253, 236, 7,  0, "NONE")
hi("FloatBorder",    "#677394", "#252936",  243, 236, 8,  0, "NONE")
hi("FloatTitle",     "#7aa2f7", "#252936",  111, 236, 12, 0, "bold")
hi("FloatFooter",    "#9aa5ce", "#252936",  146, 236, 7,  0, "NONE")

if t_co < 0 or t_co >= 256 or termguicolors then
  hi("CursorLine",   "NONE",    "#242734",  "NONE", 235, "NONE", "NONE", "NONE")
  hi("CursorColumn", "NONE",    "#242734",  "NONE", 235, "NONE", "NONE", "NONE")
else
  hi("CursorLine",   "NONE",    "#242734",  "NONE", 235, "NONE", "NONE", "underline")
  hi("CursorColumn", "NONE",    "#242734",  "NONE", 235, "NONE", "NONE", "underline")
end
hi("ColorColumn",    "NONE",    "#242734",  "NONE", 235, "NONE", 0,      "NONE")
hi("LineNr",         "#6c7693", "NONE",     243,    "NONE", 8,  "NONE", "NONE")
hi("LineNrAbove",    "#6c7693", "NONE",     243,    "NONE", 8,  "NONE", "NONE")
hi("LineNrBelow",    "#6c7693", "NONE",     243,    "NONE", 8,  "NONE", "NONE")
hi("CursorLineNr",   "#e5c07b", "#242734",  222,    235,    11, "NONE", "bold")
hi("CursorLineSign", "#8792b0", "#242734",  103,    235,    7,  "NONE", "NONE")
hi("CursorLineFold", "#8792b0", "#242734",  103,    235,    7,  "NONE", "NONE")
hi("SignColumn",     "#7c86a6", "NONE",     103,    "NONE", 8,  "NONE", "NONE")
hi("FoldColumn",     "#7c86a6", "NONE",     103,    "NONE", 8,  "NONE", "NONE")
hi("Folded",         "#828bb8", "#232635",  103,    235,    8,  0,      "NONE")
hi("VertSplit",      "#4c5673", "NONE",     240,    "NONE", 8,  "NONE", "NONE")
hi("WinSeparator",   "#4c5673", "NONE",     240,    "NONE", 8,  "NONE", "NONE")
hi("NonText",        "#434a61", "NONE",     239,    "NONE", 8,  "NONE", "NONE")
hi("Whitespace",     "#3b4259", "NONE",     238,    "NONE", 8,  "NONE", "NONE")
hi("EndOfBuffer",    "#434a61", "NONE",     239,    "NONE", 8,  "NONE", "NONE")
hi("SpecialKey",     "#434a61", "NONE",     239,    "NONE", 8,  "NONE", "NONE")
hi("Conceal",        "#434a61", "NONE",     239,    "NONE", 8,  "NONE", "NONE")

hi("StatusLine",     "#d8dee9", "#2b3040",  253, 237, 15, 0, "NONE")
hi("StatusLineNC",   "#9aa5ce", "#212430",  146, 235, 7,  0, "NONE")
link("StatusLineTerm",   "StatusLine")
link("StatusLineTermNC", "StatusLineNC")

hi("WinBar",         "#9aa5ce", normal_gbg, 146, normal_c256bg, 7, "NONE", "bold")
hi("WinBarNC",       "#8792b0", normal_gbg, 103, normal_c256bg, 8, "NONE", "NONE")

hi("TabLine",        "#9aa5ce", "#212430",  146, 235, 7,  0, "NONE")
hi("TabLineFill",    "#525a70", "#181a21",  240, 233, 8,  0, "NONE")
hi("TabLineSel",     "#ffffff", "#33467c",  231, 24,  15, 4, "bold")

if t_co < 0 or t_co >= 256 or termguicolors then
  hi("Visual",       "NONE",    "#2e3f6e",  "NONE", 24, "NONE", "NONE", "NONE")
else
  hi("Visual",       "NONE",    "#2e3f6e",  "NONE", 24, "NONE", "NONE", "reverse")
end
link("VisualNOS",    "Visual")

hi("Search",         "#1c1e26", "#e5c07b",  234, 222, 0,  11, "NONE")
hi("IncSearch",      "#1c1e26", "#ff9e64",  234, 215, 0,  3,  "bold")
hi("CurSearch",      "#1c1e26", "#ff9e64",  234, 215, 0,  3,  "bold")
vim.api.nvim_set_hl(0, "InkstoneNoSearch", {})
hi("Substitute",     "#1c1e26", "#f7768e",  234, 211, 0,  9,  "bold")
hi("MatchParen",     "#ff9e64", "#353b52",  215, 238, 11, 8,  "bold")
hi("WildMenu",       "#ffffff", "#33467c",  231, 24,  15, 4,  "bold")
hi("QuickFixLine",   "NONE",    "#2b3552",  "NONE", 237, "NONE", 4, "bold")

hi("Directory",      "#7aa2f7", "NONE",     111, "NONE", 12, "NONE", "bold")
hi("Title",          "#7aa2f7", "NONE",     111, "NONE", 12, "NONE", "bold")
hi("ErrorMsg",       "#f7768e", "NONE",     211, "NONE", 9,  "NONE", "bold")
hi("WarningMsg",     "#e5c07b", "NONE",     222, "NONE", 11, "NONE", "bold")
hi("ModeMsg",        "#9ece6a", "NONE",     114, "NONE", 10, "NONE", "bold")
hi("MoreMsg",        "#4fd6be", "NONE",     79,  "NONE", 14, "NONE", "bold")
hi("Question",       "#4fd6be", "NONE",     79,  "NONE", 14, "NONE", "bold")

-- Diff
hi("DiffAdd",        "NONE",    "#20303b",  "NONE", 23, 0,  2, "NONE")
hi("DiffChange",     "NONE",    "#1f283d",  "NONE", 17, 7,  4, "NONE")
hi("DiffDelete",     "#f7768e", "#3a222b",  211,    52, 15, 1, "NONE")
hi("DiffText",       "NONE",    "#33467c",  "NONE", 24, 15, 4, "bold")
hi("DiffTextAdd",    "NONE",    "#2b4a3a",  "NONE", 23, 15, 2, "bold")
hi("Added",          "#9ece6a", "NONE",     114, "NONE", 10, "NONE", "NONE")
hi("Changed",        "#e5c07b", "NONE",     222, "NONE", 11, "NONE", "NONE")
hi("Removed",        "#f7768e", "NONE",     211, "NONE", 9,  "NONE", "NONE")

-- Spelling
hi("SpellBad",       "NONE", "NONE", "NONE", "NONE", "NONE", "NONE", "undercurl", "#f7768e")
hi("SpellCap",       "NONE", "NONE", "NONE", "NONE", "NONE", "NONE", "undercurl", "#e5c07b")
hi("SpellLocal",     "NONE", "NONE", "NONE", "NONE", "NONE", "NONE", "undercurl", "#4fd6be")
hi("SpellRare",      "NONE", "NONE", "NONE", "NONE", "NONE", "NONE", "undercurl", "#bb9af7")

-- ---------------------------------------------------------------------------
-- Native Popup Menu & Completion
-- ---------------------------------------------------------------------------
hi("Pmenu",          "#d8dee9", "#252936",  253, 236, 7,  0, "NONE")
hi("PmenuBorder",    "#677394", "#252936",  243, 236, 8,  0, "NONE")
hi("PmenuSel",       "#ffffff", "#33467c",  231, 24,  15, 4, "bold")
hi("PmenuSbar",      "NONE",    "#1f222e",  "NONE", 235, "NONE", 0, "NONE")
hi("PmenuThumb",     "NONE",    "#7aa2f7",  "NONE", 111, "NONE", 12, "NONE")
hi("PmenuKind",      "#4fd6be", "#252936",  79,  236, 14, 0, "NONE")
hi("PmenuKindSel",   "#6ee8d2", "#33467c",  79,  24,  14, 4, "bold")
hi("PmenuExtra",     "#9aa5ce", "#252936",  146, 236, 8,  0, "NONE")
hi("PmenuExtraSel",  "#d8dee9", "#33467c",  253, 24,  7,  4, "NONE")
hi("PmenuMatch",     "#ff9e64", "#252936",  215, 236, 3,  0, "bold")
hi("PmenuMatchSel",  "#ffd787", "#33467c",  222, 24,  11, 4, "bold")
hi("ComplMatchIns",  "#ff9e64", "NONE",     215, "NONE", 3, "NONE", "bold")

link("MessageWindow",     "Pmenu")
link("PopupNotification", "Pmenu")
link("PopupSelected",     "PmenuSel")

-- ---------------------------------------------------------------------------
-- Standard Syntax Groups (always bg=NONE so floats/CursorLine blend cleanly)
-- ---------------------------------------------------------------------------
hi("Comment",        "#8590b0", "NONE", 103, "NONE", 8,  "NONE", "italic")
hi("Constant",       "#ff9e64", "NONE", 215, "NONE", 3,  "NONE", "NONE")
hi("Number",         "#ff9e64", "NONE", 215, "NONE", 3,  "NONE", "NONE")
hi("Float",          "#ff9e64", "NONE", 215, "NONE", 3,  "NONE", "NONE")
hi("Boolean",        "#ff9e64", "NONE", 215, "NONE", 3,  "NONE", "NONE")
hi("String",         "#9ece6a", "NONE", 114, "NONE", 10, "NONE", "NONE")
hi("Character",      "#9ece6a", "NONE", 114, "NONE", 10, "NONE", "NONE")
hi("Identifier",     "#a9d1e8", "NONE", 153, "NONE", 6,  "NONE", "NONE")
hi("Function",       "#7aa2f7", "NONE", 111, "NONE", 12, "NONE", "NONE")
hi("Statement",      "#bb9af7", "NONE", 141, "NONE", 13, "NONE", "NONE")
hi("Keyword",        "#bb9af7", "NONE", 141, "NONE", 13, "NONE", "NONE")
hi("Conditional",    "#bb9af7", "NONE", 141, "NONE", 13, "NONE", "NONE")
hi("Repeat",         "#bb9af7", "NONE", 141, "NONE", 13, "NONE", "NONE")
hi("Exception",      "#bb9af7", "NONE", 141, "NONE", 13, "NONE", "NONE")
hi("Label",          "#bb9af7", "NONE", 141, "NONE", 13, "NONE", "NONE")
hi("Structure",      "#bb9af7", "NONE", 141, "NONE", 13, "NONE", "NONE")
hi("StorageClass",   "#bb9af7", "NONE", 141, "NONE", 13, "NONE", "NONE")
hi("Operator",       "#89b4d8", "NONE", 110, "NONE", 6,  "NONE", "NONE")
hi("Delimiter",      "#89b4d8", "NONE", 110, "NONE", 6,  "NONE", "NONE")
hi("Include",        "#4fd6be", "NONE", 79,  "NONE", 14, "NONE", "NONE")
hi("PreProc",        "#f7768e", "NONE", 211, "NONE", 9,  "NONE", "NONE")
hi("Define",         "#f7768e", "NONE", 211, "NONE", 9,  "NONE", "NONE")
hi("Macro",          "#f7768e", "NONE", 211, "NONE", 9,  "NONE", "NONE")
hi("PreCondit",      "#f7768e", "NONE", 211, "NONE", 9,  "NONE", "NONE")
hi("Type",           "#e5c07b", "NONE", 222, "NONE", 11, "NONE", "NONE")
hi("Typedef",        "#e5c07b", "NONE", 222, "NONE", 11, "NONE", "NONE")
hi("Special",        "#f7768e", "NONE", 211, "NONE", 9,  "NONE", "NONE")
hi("SpecialChar",    "#f7768e", "NONE", 211, "NONE", 9,  "NONE", "NONE")
hi("Tag",            "#f7768e", "NONE", 211, "NONE", 9,  "NONE", "NONE")
hi("Debug",          "#f7768e", "NONE", 211, "NONE", 9,  "NONE", "NONE")
hi("SpecialComment", "#7c86a6", "NONE", 103, "NONE", 8,  "NONE", "bold")
hi("Underlined",     "#4fd6be", "NONE", 79,  "NONE", 14, "NONE", "underline")
hi("Ignore",         "#434a61", "NONE", 239, "NONE", 8,  "NONE", "NONE")
hi("Error",          "#f7768e", "#3a222b", 211, 52,  15, 1,  "bold")
hi("Todo",           "#1c1e26", "#e5c07b", 234, 222, 0,  11, "bold")

-- ---------------------------------------------------------------------------
-- Markdown (hover docs & notes)
-- ---------------------------------------------------------------------------
local md_headings = {
  { "#7aa2f7", 111, 12, "bold" },
  { "#4fd6be", 79,  14, "bold" },
  { "#bb9af7", 141, 13, "bold" },
  { "#e5c07b", 222, 11, "NONE" },
  { "#a9d1e8", 153, 6,  "NONE" },
  { "#9aa5ce", 146, 7,  "NONE" },
}
for i, spec in ipairs(md_headings) do
  hi("markdownH" .. i, spec[1], "NONE", spec[2], "NONE", spec[3], "NONE", spec[4])
end
hi("markdownHeadingDelimiter", "#7aa2f7", "NONE", 111, "NONE", 12, "NONE", "bold")
hi("markdownCode",             "#9ece6a", "NONE", 114, "NONE", 10, "NONE", "NONE")
hi("markdownCodeBlock",        "#9ece6a", "NONE", 114, "NONE", 10, "NONE", "NONE")
hi("markdownCodeDelimiter",    "#9ece6a", "NONE", 114, "NONE", 10, "NONE", "NONE")
hi("markdownUrl",              "#4fd6be", "NONE", 79,  "NONE", 14, "NONE", "underline")
hi("markdownBold",             "#d8dee9", "NONE", 253, "NONE", 15, "NONE", "bold")
hi("markdownItalic",           "#d8dee9", "NONE", 253, "NONE", 7,  "NONE", "italic")
hi("markdownListMarker",       "#ff9e64", "NONE", 215, "NONE", 3,  "NONE", "NONE")
hi("markdownRule",             "#ff9e64", "NONE", 215, "NONE", 3,  "NONE", "NONE")

-- ---------------------------------------------------------------------------
-- Odin refinements
-- ---------------------------------------------------------------------------
link("odinTagNote",   "PreProc")
link("odinAttribute", "PreProc")

-- ---------------------------------------------------------------------------
-- Native Diagnostics
-- ---------------------------------------------------------------------------
hi("DiagnosticError",            "#f7768e", "NONE",    211, "NONE", 9,  "NONE", "NONE")
hi("DiagnosticWarn",             "#e5c07b", "NONE",    222, "NONE", 11, "NONE", "NONE")
hi("DiagnosticInfo",             "#7aa2f7", "NONE",    111, "NONE", 12, "NONE", "NONE")
hi("DiagnosticHint",             "#4fd6be", "NONE",    79,  "NONE", 14, "NONE", "NONE")
hi("DiagnosticOk",               "#9ece6a", "NONE",    114, "NONE", 10, "NONE", "NONE")

hi("DiagnosticVirtualTextError", "#f7768e", transparent and "NONE" or "#281e28", 211, "NONE", 9,  "NONE", "NONE")
hi("DiagnosticVirtualTextWarn",  "#e5c07b", transparent and "NONE" or "#292623", 222, "NONE", 11, "NONE", "NONE")
hi("DiagnosticVirtualTextInfo",  "#7aa2f7", transparent and "NONE" or "#1e2433", 111, "NONE", 12, "NONE", "NONE")
hi("DiagnosticVirtualTextHint",  "#4fd6be", transparent and "NONE" or "#1c282b", 79,  "NONE", 14, "NONE", "NONE")

hi("DiagnosticUnderlineError",   "NONE", "NONE", "NONE", "NONE", "NONE", "NONE", "undercurl", "#f7768e")
hi("DiagnosticUnderlineWarn",    "NONE", "NONE", "NONE", "NONE", "NONE", "NONE", "undercurl", "#e5c07b")
hi("DiagnosticUnderlineInfo",    "NONE", "NONE", "NONE", "NONE", "NONE", "NONE", "undercurl", "#7aa2f7")
hi("DiagnosticUnderlineHint",    "NONE", "NONE", "NONE", "NONE", "NONE", "NONE", "undercurl", "#4fd6be")

hi("DiagnosticSignError",        "#f7768e", "NONE", 211, "NONE", 9,  "NONE", "bold")
hi("DiagnosticSignWarn",         "#e5c07b", "NONE", 222, "NONE", 11, "NONE", "bold")
hi("DiagnosticSignInfo",         "#7aa2f7", "NONE", 111, "NONE", 12, "NONE", "bold")
hi("DiagnosticSignHint",         "#4fd6be", "NONE", 79,  "NONE", 14, "NONE", "bold")

hi("DiagnosticFloatingError",    "#f7768e", "#252936", 211, 236, 9,  0, "NONE")
hi("DiagnosticFloatingWarn",     "#e5c07b", "#252936", 222, 236, 11, 0, "NONE")
hi("DiagnosticFloatingInfo",     "#7aa2f7", "#252936", 111, 236, 12, 0, "NONE")
hi("DiagnosticFloatingHint",     "#4fd6be", "#252936", 79,  236, 14, 0, "NONE")

-- ---------------------------------------------------------------------------
-- Native LSP UI & References
-- ---------------------------------------------------------------------------
hi("LspReferenceText",           "NONE", "#2c3247", "NONE", 237, "NONE", 8, "NONE")
hi("LspReferenceRead",           "NONE", "#2c3247", "NONE", 237, "NONE", 8, "NONE")
hi("LspReferenceWrite",          "NONE", "#333b56", "NONE", 238, "NONE", 8, "NONE")
hi("LspReferenceTarget",         "NONE", "#364266", "NONE", 24,  "NONE", 4, "bold")
hi("SnippetTabstopActive",       "#e5c07b", "#333b56", 222, 238, 11, 4, "bold")
hi("Dimmed",                     "#525a70", "NONE",    240, "NONE", 8, "NONE", "NONE")
hi("OkMsg",                      "#9ece6a", "NONE",    114, "NONE", 10, "NONE", "NONE")
hi("StderrMsg",                  "#f7768e", "NONE",    211, "NONE", 9, "NONE", "NONE")
hi("StdoutMsg",                  "#d8dee9", "NONE",    253, "NONE", 7, "NONE", "NONE")
hi("LspInlayHint",               "#8792b0", transparent and "NONE" or "#20232e", 103, transparent and "NONE" or 235, 7, "NONE", "italic")
hi("LspCodeLens",                "#8792b0", "NONE", 103, "NONE", 7, "NONE", "italic")
hi("LspCodeLensSeparator",       "#434a61", "NONE", 239, "NONE", 8, "NONE", "NONE")
hi("LspSignatureActiveParameter","#ff9e64", "#2c3247", 215, 237, 3, 8, "bold")

-- ---------------------------------------------------------------------------
-- Native LSP Semantic Tokens
-- ---------------------------------------------------------------------------
link("@lsp.type.namespace",     "Include")
link("@lsp.type.struct",        "Type")
link("@lsp.type.type",          "Type")
link("@lsp.type.enum",          "Type")
link("@lsp.type.interface",     "Type")
link("@lsp.type.class",         "Type")
link("@lsp.type.typeParameter", "Type")
link("@lsp.type.function",      "Function")
link("@lsp.type.method",        "Function")
link("@lsp.type.enumMember",    "Constant")
link("@lsp.type.macro",         "Macro")
link("@lsp.type.decorator",     "PreProc")
link("@lsp.type.keyword",       "Keyword")
link("@lsp.type.modifier",      "StorageClass")
link("@lsp.type.string",        "String")
link("@lsp.type.number",        "Number")
link("@lsp.type.boolean",       "Boolean")
link("@lsp.type.regexp",        "String")
link("@lsp.type.operator",      "Operator")
link("@lsp.type.comment",       "Comment")

hi("@lsp.type.variable",        "#d8dee9", "NONE", 253, "NONE", 7, "NONE", "NONE")
hi("@lsp.type.parameter",       "#d4be98", "NONE", 187, "NONE", 7, "NONE", "NONE")
hi("@lsp.type.property",        "#a9d1e8", "NONE", 153, "NONE", 6, "NONE", "NONE")

-- ---------------------------------------------------------------------------
-- Treesitter Groups
-- ---------------------------------------------------------------------------
hi("@variable",                 "#d8dee9", "NONE", 253, "NONE", 7,  "NONE", "NONE")
hi("@variable.parameter",       "#d4be98", "NONE", 187, "NONE", 7,  "NONE", "NONE")
hi("@variable.member",          "#a9d1e8", "NONE", 153, "NONE", 6,  "NONE", "NONE")
hi("@variable.builtin",         "#f7768e", "NONE", 211, "NONE", 9,  "NONE", "NONE")

link("@constant",               "Constant")
link("@constant.builtin",       "Constant")
link("@constant.macro",         "Macro")
link("@module",                 "Include")
link("@module.builtin",         "Include")
link("@label",                  "Label")

link("@string",                 "String")
link("@string.documentation",   "Comment")
link("@string.escape",          "SpecialChar")
link("@string.regexp",          "SpecialChar")
link("@string.special",         "Special")
link("@character",              "Character")
link("@number",                 "Number")
link("@number.float",           "Float")
link("@boolean",                "Boolean")

link("@type",                   "Type")
link("@type.builtin",           "Type")
link("@type.definition",        "Typedef")
link("@attribute",              "PreProc")
hi("@property",                 "#a9d1e8", "NONE", 153, "NONE", 6,  "NONE", "NONE")

link("@function",               "Function")
link("@function.builtin",       "Function")
link("@function.call",          "Function")
link("@function.macro",         "Macro")
link("@function.method",        "Function")
link("@function.method.call",   "Function")
link("@constructor",            "Type")

link("@operator",               "Operator")
link("@keyword",                "Keyword")
link("@keyword.function",       "Keyword")
link("@keyword.operator",       "Operator")
link("@keyword.import",         "Include")
link("@keyword.return",         "Keyword")
link("@keyword.conditional",    "Conditional")
link("@keyword.repeat",         "Repeat")
link("@keyword.exception",      "Exception")
link("@keyword.directive",      "PreProc")

link("@punctuation.delimiter",  "Delimiter")
link("@punctuation.bracket",    "Delimiter")
link("@punctuation.special",    "Special")

link("@comment",                "Comment")
link("@comment.documentation",  "SpecialComment")
link("@comment.error",          "ErrorMsg")
link("@comment.warning",        "WarningMsg")
link("@comment.todo",           "Todo")
link("@comment.note",           "MoreMsg")

hi("@markup.heading",           "#7aa2f7", "NONE", 111, "NONE", 12, "NONE", "bold")
for i, spec in ipairs(md_headings) do
  hi("@markup.heading." .. i, spec[1], "NONE", spec[2], "NONE", spec[3], "NONE", spec[4])
end
hi("@markup.strong",            "#d8dee9", "NONE", 253, "NONE", 15, "NONE", "bold")
hi("@markup.italic",            "#d8dee9", "NONE", 253, "NONE", 7,  "NONE", "italic")
hi("@markup.raw",               "#9ece6a", "NONE", 114, "NONE", 10, "NONE", "NONE")
hi("@markup.link",              "#4fd6be", "NONE", 79,  "NONE", 14, "NONE", "underline")
hi("@markup.link.url",          "#4fd6be", "NONE", 79,  "NONE", 14, "NONE", "underline")
hi("@markup.list",              "#ff9e64", "NONE", 215, "NONE", 3,  "NONE", "NONE")

link("@diff.plus",              "Added")
link("@diff.minus",             "Removed")
link("@diff.delta",             "Changed")

-- ---------------------------------------------------------------------------
-- Custom Inkstone Plugin UI Groups
-- ---------------------------------------------------------------------------
hi("InkstoneStatusNormal",       "#1c1e26", "#7aa2f7", 234, 111, 0,  12, "bold")
hi("InkstoneStatusInsert",       "#1c1e26", "#9ece6a", 234, 114, 0,  10, "bold")
hi("InkstoneStatusVisual",       "#1c1e26", "#bb9af7", 234, 141, 0,  13, "bold")
hi("InkstoneStatusReplace",      "#1c1e26", "#f7768e", 234, 211, 0,  9,  "bold")
hi("InkstoneStatusCommand",      "#1c1e26", "#e5c07b", 234, 222, 0,  11, "bold")
hi("InkstoneStatusTerminal",     "#1c1e26", "#4fd6be", 234, 79,  0,  14, "bold")
hi("InkstoneStatusMuted",        "#9aa5ce", "#2b3040", 146, 237, 7,  0,  "NONE")
hi("InkstoneStatusSection",      "#d8dee9", "#343b50", 253, 238, 15, 0,  "NONE")
hi("InkstoneStatusFileFlag",     "#e5c07b", "#2b3040", 222, 237, 11, 0,  "bold")
hi("InkstoneStatusDiagError",    "#f7768e", "#2b3040", 211, 237, 9,  0,  "bold")
hi("InkstoneStatusDiagWarn",     "#e5c07b", "#2b3040", 222, 237, 11, 0,  "bold")
hi("InkstoneStatusDiagInfo",     "#7aa2f7", "#2b3040", 111, 237, 12, 0,  "bold")
hi("InkstoneStatusDiagHint",     "#4fd6be", "#2b3040", 79,  237, 14, 0,  "bold")
hi("InkstoneKaijuOnline",       "#9ece6a", "#2b3040", 114, 237, 10, 0, "bold")
hi("InkstoneKaijuError",        "#f7768e", "#2b3040", 211, 237, 9,  0, "bold")
hi("InkstoneStatusKey",          "#ff9e64", "#2b3040", 215, 237, 3,  0,  "bold")

hi("InkstoneGitAdd",             "#9ece6a", "NONE", 114, "NONE", 10, "NONE", "bold")
hi("InkstoneGitChange",          "#e5c07b", "NONE", 222, "NONE", 11, "NONE", "bold")
hi("InkstoneGitDelete",          "#f7768e", "NONE", 211, "NONE", 9,  "NONE", "bold")

hi("InkstonePickerMatch",        "#ff9e64", "NONE",    215, "NONE", 3,  "NONE", "bold")
hi("InkstonePickerMatchSel",     "#ffd787", "#33467c", 222, 24,     11, 4,      "bold")
hi("InkstonePickerPrompt",       "#7aa2f7", "#252936", 111, 236,    12, 0,      "bold")
hi("InkstonePickerTarget",       "NONE",    "#33467c", "NONE", 24, "NONE", 4, "NONE")
hi("InkstonePickerTargetRange",  "#16161e", "#ffcb6b", 234, 221, 0, 11, "bold")
hi("InkstonePickerCursor",       "#ffffff", "#33467c", 231, 24,     15, 4,      "bold")
hi("Cursor",                     "#1c1e26", "#8eb2ff", 234, 111,    0,  12,     "bold")
hi("InkstoneCursorInsert",       "#1c1e26", "#9ece6a", 234, 114,    0,  10,     "bold")
hi("InkstoneCursorVisual",       "#1c1e26", "#bb9af7", 234, 141,    0,  13,     "bold")
hi("InkstoneCursorReplace",      "#1c1e26", "#f7768e", 234, 211,    0,  9,      "bold")
hi("InkstoneCursorCommand",      "#1c1e26", "#e5c07b", 234, 222,    0,  11,     "bold")
hi("TermCursor",                 "#1c1e26", "#4fd6be", 234, 79,     0,  14,     "bold")
hi("TermCursorNC",               "#d8dee9", "#4c5673", 253, 240,    7,  8,      "NONE")
link("lCursor",                  "Cursor")
link("CursorIM",                 "InkstoneCursorInsert")

-- Context-usage heatmap highlights for AI Chat session list (#36).
hi("InkstoneTokenLow",           "#7dcfff", "NONE",    117, "NONE",  14, "NONE", "NONE")
hi("InkstoneTokenMed",           "#e0af68", "NONE",    179, "NONE",  11, "NONE", "NONE")
hi("InkstoneTokenHigh",          "#ff7a45", "NONE",    209, "NONE",  3,  "NONE", "bold")
hi("InkstoneTokenCrit",          "#f7768e", "#3a1f2b", 211, 52,      15, 1,      "bold")
hi("InkstoneTokenCritFg",        "#ff99ac", "NONE",    211, "NONE",  9,  "NONE", "bold")

-- Elevated floating window layers (visual separation for stacked dialogs).
-- Monotonic 256-color surface progression: Normal(234) -> L1(236) -> L2(237) -> L3(238).
hi("InkstoneFloatBorderFocus",   "#7aa2f7", "#252936", 111, 236,    12, 0,      "NONE")
hi("InkstoneFloatMuted1",        "#9aa5ce", "NONE",    146, "NONE", 7,  "NONE", "NONE")
hi("InkstoneFloatCursorLine1",   "NONE",    "#30374f", "NONE", 238, "NONE", 4,  "NONE")
hi("InkstoneFloatLayer2",        "#d8dee9", "#2d3348", 253, 237,    15, 0,      "NONE")
hi("InkstoneFloatBorder2",       "#7aa2f7", "#2d3348", 111, 237,    12, 0,      "NONE")
hi("InkstoneFloatTitle2",        "#1c1e26", "#7aa2f7", 234, 111,    0,  12,     "bold")
hi("InkstoneFloatFooter2",       "#a6b2d6", "#2d3348", 146, 237,    7,  0,      "NONE")
hi("InkstoneFloatMuted2",        "#aeb9dc", "NONE",    146, "NONE", 7,  "NONE", "NONE")
hi("InkstoneFloatCursorLine2",   "NONE",    "#38415e", "NONE", 239, "NONE", 4,  "NONE")
hi("InkstoneFloatLayer3",        "#e5eaf5", "#363d54", 255, 238,    15, 8,      "NONE")
hi("InkstoneFloatBorder3",       "#a9c4ff", "#363d54", 153, 238,    12, 8,      "NONE")
hi("InkstoneFloatTitle3",        "#1c1e26", "#a9c4ff", 234, 153,    0,  12,     "bold")
hi("InkstoneFloatFooter3",       "#acb8d8", "#363d54", 146, 238,    7,  8,      "NONE")
hi("InkstoneFloatMuted3",        "#bcc7e6", "NONE",    146, "NONE", 7,  "NONE", "NONE")
hi("InkstoneFloatCursorLine3",   "NONE",    "#414b6a", "NONE", 240, "NONE", 4,  "NONE")
hi("InkstoneFloatError3",        "#ffa8b8", "NONE",    218, "NONE", 9,  "NONE", "bold")
hi("InkstoneFloatInfo3",         "#adc8ff", "NONE",    153, "NONE", 12, "NONE", "bold")
hi("InkstoneFloatSpecial3",      "#ffa8b8", "NONE",    218, "NONE", 9,  "NONE", "NONE")
hi("InkstoneFloatBorderDanger1", "#f7768e", "#252936", 211, 236,    9,  0,      "NONE")
hi("InkstoneFloatBorderDanger2", "#f7768e", "#2d3348", 211, 237,    9,  0,      "NONE")
hi("InkstoneFloatBorderDanger3", "#f7768e", "#363d54", 211, 238,    9,  8,      "NONE")
hi("InkstoneFloatTitleDanger",   "#1c1e26", "#f7768e", 234, 211,    0,  9,      "bold")

-- Layer-matched float winbar highlights (avoids bg=NONE cutouts in AI detail winbar).
hi("InkstoneFloatBarTitle1",     "#7aa2f7", "#252936", 111, 236,    12, 0,      "bold")
hi("InkstoneFloatBarError1",     "#f7768e", "#252936", 211, 236,    9,  0,      "bold")
hi("InkstoneFloatBarWarn1",      "#e5c07b", "#252936", 222, 236,    11, 0,      "bold")
hi("InkstoneFloatBarInfo1",      "#7aa2f7", "#252936", 111, 236,    12, 0,      "bold")
hi("InkstoneFloatBarHint1",      "#4fd6be", "#252936", 79,  236,    14, 0,      "bold")
hi("InkstoneFloatBarTitle2",     "#8eb2ff", "#2d3348", 111, 237,    12, 0,      "bold")
hi("InkstoneFloatBarError2",     "#ff889e", "#2d3348", 211, 237,    9,  0,      "bold")
hi("InkstoneFloatBarWarn2",      "#e5c07b", "#2d3348", 222, 237,    11, 0,      "bold")
hi("InkstoneFloatBarInfo2",      "#8eb2ff", "#2d3348", 111, 237,    12, 0,      "bold")
hi("InkstoneFloatBarHint2",      "#4fd6be", "#2d3348", 79,  237,    14, 0,      "bold")
hi("InkstoneFloatBarTitle3",     "#adc8ff", "#363d54", 153, 238,    12, 8,      "bold")
hi("InkstoneFloatBarError3",     "#ffa8b8", "#363d54", 218, 238,    9,  8,      "bold")
hi("InkstoneFloatBarWarn3",      "#efd08d", "#363d54", 222, 238,    11, 8,      "bold")
hi("InkstoneFloatBarInfo3",      "#adc8ff", "#363d54", 153, 238,    12, 8,      "bold")
hi("InkstoneFloatBarHint3",      "#6ee8d2", "#363d54", 79,  238,    14, 8,      "bold")

hi("InkstoneExplorerDir",          "#7aa2f7", "NONE", 111, "NONE", 12, "NONE", "bold")
hi("InkstoneExplorerGitModified",  "#e5c07b", "NONE", 222, "NONE", 11, "NONE", "NONE")
hi("InkstoneExplorerGitAdded",     "#9ece6a", "NONE", 114, "NONE", 10, "NONE", "NONE")
hi("InkstoneExplorerGitUntracked", "#4fd6be", "NONE", 79,  "NONE", 14, "NONE", "NONE")

hi("InkstoneOutlineKind",        "#4fd6be", "NONE",    79,  "NONE", 14, "NONE", "NONE")
hi("InkstoneOutlineCurrent",     "#e5c07b", "#2b3552", 222, 237,    11, 4,      "bold")

hi("InkstoneFloatSbar",          "#5d6885", "#252936", 242, 236, 8,  0, "NONE")
hi("InkstoneFloatThumb",         "#7aa2f7", "#252936", 111, 236, 12, 0, "bold")
hi("InkstoneFloatSbar2",         "#697594", "#2d3348", 243, 237, 8,  0, "NONE")
hi("InkstoneFloatThumb2",        "#8eb2ff", "#2d3348", 111, 237, 12, 0, "bold")
hi("InkstoneFloatSbar3",         "#7784a6", "#363d54", 245, 238, 7,  8, "NONE")
hi("InkstoneFloatThumb3",        "#a9c4ff", "#363d54", 153, 238, 12, 8, "bold")
hi("InkstoneFeedbackPreviewSbar","#4f777f", "#14252b", 242, 234, 8,  0, "NONE")
hi("InkstoneFeedbackPreviewThumb","#86c3bd","#14252b", 109, 234, 6,  0, "bold")

hi("InkstoneAiBadge",            "#4fd6be", "#343b50", 79,  238, 14, 0, "bold")
hi("InkstoneAiOffline",          "#f7768e", "#38242c", 211, 236, 9,  0, "bold")
hi("InkstoneAiQuota100",         "#9ece6a", "#2b3040", 114, 237, 10, 0, "NONE")
hi("InkstoneAiQuota70",          "#c9d173", "#2b3040", 186, 237, 11, 0, "NONE")
hi("InkstoneAiQuota50",          "#e5c07b", "#2b3040", 222, 237, 11, 0, "bold")
hi("InkstoneAiQuota30",          "#ff9e64", "#2b3040", 215, 237, 3,  0, "bold")
hi("InkstoneAiQuotaLow",         "#f7768e", "#38242c", 211, 236, 9,  0, "bold")
hi("InkstoneAiNotify",           "#1c1e26", "#ff9e64", 234, 215, 0,  3, "bold")
hi("InkstoneAiNotifyDim",        "#ff9e64", "#3b3230", 215, 238, 3,  0, "bold")
hi("InkstoneFeedbackReviewNotify",    "#1c1e26", "#9ece6a", 234, 114, 0,  2, "bold")
hi("InkstoneFeedbackReviewNotifyDim", "#9ece6a", "#26332c", 114, 236, 2,  0, "bold")
hi("InkstoneFeedbackOpenNotify",      "#1c1e26", "#f7768e", 234, 211, 0,  9, "bold")
hi("InkstoneFeedbackOpenNotifyDim",   "#f7768e", "#38242c", 211, 236, 9,  0, "bold")
hi("InkstoneDevBusy",                 "#4fd6be", "#343b50", 79,  238, 14, 0, "bold")
hi("InkstoneChatBusy",                "#94b8ff", "#343b50", 117, 238, 12, 0, "bold")
hi("InkstoneAnalyseBusy",             "#e5c07b", "#343b50", 222, 238, 11, 0, "bold")
hi("InkstoneFeedbackBusy",            "#bb9af7", "#343b50", 141, 238, 13, 0, "bold")
hi("InkstoneOrgSyncBusy",             "#9ece6a", "#343b50", 114, 238, 10, 0, "bold")
hi("InkstoneKaijuSyncBusy",           "#7dcfff", "#343b50", 117, 238, 14, 0, "bold")
hi("InkstoneKaijuRebuildBusy",        "#ff9e64", "#343b50", 215, 238, 3,  0, "bold")
hi("InkstoneAiTargetError",      "NONE",    "#35202a", "NONE", 52, "NONE", 1, "NONE")
hi("InkstoneAiTargetWarn",       "NONE",    "#342e22", "NONE", 58, "NONE", 3, "NONE")
hi("InkstoneAiTargetInfo",       "NONE",    "#202d42", "NONE", 17, "NONE", 4, "NONE")
hi("InkstoneAiTargetHint",       "NONE",    "#1e3034", "NONE", 23, "NONE", 6, "NONE")
hi("InkstoneAiAccepted",         "#9ece6a", "NONE",    114, "NONE", 10, "NONE", "NONE")
hi("InkstoneAiAcceptedCursor",   "#b5e383", "#24362e", 114, 23,     15, 2,      "bold")

-- AI Chat bubble backgrounds & headers (#4 / #65).
hi("InkstoneChatUserBg",          "#e2e8f5", "#263650", 254, 24,     15, 4,      "NONE")
hi("InkstoneChatUserHeader",      "#7aa2f7", "#263650", 111, 24,     14, 4,      "bold")
hi("InkstoneChatAssistantBg",     "#d8dee9", "#1f2330", 253, 235,    7,  0,      "NONE")
hi("InkstoneChatAssistantHeader", "#4fd6be", "#1f2330", 79,  235,    14, 0,      "bold")

-- AI Chat mode-tiered title & AI-name foregrounds (calm unified backgrounds; #166 #F3).
hi("InkstoneChatAskTitle",             "#7aa2f7", "#252936", 111, 236, 12, 0, "bold")
hi("InkstoneChatAskPrompt",            "#7aa2f7", "#252936", 111, 236, 12, 0, "bold")
hi("InkstoneChatAgentTitle",           "#e5c07b", "#252936", 222, 236, 11, 0, "bold")
hi("InkstoneChatAgentPrompt",          "#e5c07b", "#252936", 222, 236, 11, 0, "bold")
hi("InkstoneChatAgentAssistantHeader", "#e5c07b", "#1f2330", 222, 235, 11, 0, "bold")
hi("InkstoneChatAutoTitle",            "#f7768e", "#252936", 211, 236, 9,  0, "bold")
hi("InkstoneChatAutoPrompt",           "#f7768e", "#252936", 211, 236, 9,  0, "bold")
hi("InkstoneChatAutoAssistantHeader",  "#f7768e", "#1f2330", 211, 235, 9,  0, "bold")

hi("InkstoneFeedbackHeader",       "#7aa2f7", "NONE", 111, "NONE", 12, "NONE", "bold")
hi("InkstoneFeedbackMenuKey",      "#ff9e64", "NONE", 215, "NONE", 3,  "NONE", "bold")
hi("InkstoneFeedbackMenuDesc",     "#9aa5ce", "NONE", 146, "NONE", 7,  "NONE", "NONE")
hi("InkstoneFeedbackBugTitle",     "#ff8097", "NONE", 211, "NONE", 9,  "NONE", "bold")
hi("InkstoneFeedbackImpTitle",     "#4fd6be", "NONE", 79,  "NONE", 14, "NONE", "bold")
hi("InkstoneFeedbackNoteTitle",    "#bb9af7", "NONE", 141, "NONE", 13, "NONE", "bold")
hi("InkstoneFeedbackArchiveTitle", "#9ece6a", "NONE", 114, "NONE", 10, "NONE", "bold")
hi("InkstoneFeedbackMetricsTitle", "#e5c07b", "NONE", 222, "NONE", 11, "NONE", "bold")
hi("InkstoneFeedbackModule",       "#7aa2f7", "NONE", 111, "NONE", 12, "NONE", "NONE")
hi("InkstoneFeedbackDetail",       "#a0abc9", "NONE", 146, "NONE", 7,  "NONE", "NONE")
-- Separate rounds by hue at similar luminance so long histories stay visually quiet.
hi("InkstoneFeedbackPreview",       "#d8dee9", "#14252b", 253, 234, 7, 0, "NONE")
hi("InkstoneFeedbackPreviewBorder", "#86c3bd", "#14252b", 109, 234, 6, 0, "NONE")
hi("InkstoneFeedbackPreviewTitle",  "#14252b", "#86c3bd", 234, 109, 0, 6, "bold")
hi("InkstoneFeedbackPreviewFooter", "#9cc9c4", "#14252b", 152, 234, 7, 0, "NONE")
hi("InkstoneFeedbackPreviewMuted",  "#9cc9c4", "NONE",    152, "NONE", 7, "NONE", "NONE")
hi("InkstoneFeedbackPreviewCursorLine", "NONE", "#1d353d", "NONE", 236, "NONE", 6, "NONE")
hi("InkstoneFeedbackRoundA",        "NONE", "#172c32", "NONE", 235, "NONE", 0, "NONE")
hi("InkstoneFeedbackRoundB",        "NONE", "#20263a", "NONE", 234, "NONE", 0, "NONE")
hi("InkstoneFeedbackMuted",        "#9aa5ce", "NONE", 146, "NONE", 7,  "NONE", "NONE")
hi("InkstoneFeedbackBracket",      "#9aa5ce", "NONE", 146, "NONE", 7,  "NONE", "NONE")
hi("InkstonePanelActiveItem",      "NONE",    "#2f374f", "NONE", 238, "NONE", 4, "NONE")

hi("InkstoneOrgTodo",              "#ff8097", "NONE",    211, "NONE", 9,  "NONE", "bold")
hi("InkstoneOrgDoing",             "#e5c07b", "NONE",    222, "NONE", 11, "NONE", "bold")
hi("InkstoneOrgWait",              "#bb9af7", "NONE",    141, "NONE", 13, "NONE", "bold")
hi("InkstoneOrgDone",              "#9ece6a", "NONE",    114, "NONE", 10, "NONE", "bold")
hi("InkstoneOrgCancel",            "#9aa5ce", "NONE",    146, "NONE", 7,  "NONE", "NONE")
hi("InkstoneOrgPrioA",             "#f7768e", "NONE",    211, "NONE", 9,  "NONE", "bold")
hi("InkstoneOrgPrioB",             "#ff9e64", "NONE",    215, "NONE", 3,  "NONE", "bold")
hi("InkstoneOrgPrioC",             "#7aa2f7", "NONE",    111, "NONE", 12, "NONE", "NONE")
hi("InkstoneOrgTag",               "#4fd6be", "NONE",    79,  "NONE", 14, "NONE", "NONE")
hi("InkstoneOrgDate",              "#7aa2f7", "NONE",    111, "NONE", 12, "NONE", "NONE")
hi("InkstoneOrgOverdue",           "#f7768e", "NONE",    211, "NONE", 9,  "NONE", "bold")
hi("InkstoneOrgToday",             "#e5c07b", "NONE",    222, "NONE", 11, "NONE", "bold")
hi("InkstoneOrgCookie",            "#9aa5ce", "NONE",    146, "NONE", 7,  "NONE", "bold")
hi("InkstoneOrgLink",              "#4fd6be", "NONE",    79,  "NONE", 14, "NONE", "underline")
hi("InkstoneOrgClock",             "#1c1e26", "#e5c07b", 234, 222,    0,  11,     "bold")
hi("InkstoneOrgHintTodo",          "#f7768e", "NONE", 211, "NONE", 9,  "NONE", "bold")
hi("InkstoneOrgHintDoing",         "#e5c07b", "NONE", 222, "NONE", 11, "NONE", "bold")
hi("InkstoneOrgHintWait",          "#bb9af7", "NONE", 141, "NONE", 13, "NONE", "bold")
hi("InkstoneOrgHintDone",          "#9ece6a", "NONE", 114, "NONE", 10, "NONE", "bold")
hi("InkstoneOrgHintCancel",        "#828bb8", "NONE", 103, "NONE", 7,  "NONE", "bold")
