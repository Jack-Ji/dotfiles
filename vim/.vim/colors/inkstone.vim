" Name:         inkstone
" Description:  Balanced dark colorscheme inspired by Tokyo Night, Catppuccin Mocha,
"               Kanagawa Wave, and Gruvbox Material, with adaptive TrueColor,
"               256-color, and 16/8-color ANSI terminal support.
" Maintainer:   Local user configuration

let s:save_cpo = &cpoptions
set cpoptions&vim

set background=dark

hi clear
if exists('syntax_on')
  syntax reset
endif

let g:colors_name = 'inkstone'

let s:t_Co = has('gui_running') ? -1 : (exists('&t_Co') && !empty(&t_Co) ? str2nr(&t_Co) : 0)
let s:italics = has('gui_running') || (&t_ZH !=# '' && &t_ZH !=# "\e[7m" && !has('win32'))
let s:transparent = get(g:, 'inkstone_transparent', 0)

if (has('termguicolors') && &termguicolors) || has('gui_running')
  let g:terminal_ansi_colors = [
        \ '#1c1e26', '#f7768e', '#9ece6a', '#e5c07b',
        \ '#7aa2f7', '#bb9af7', '#4fd6be', '#d8dee9',
        \ '#525a70', '#ff8da1', '#b5e383', '#f2cf8d',
        \ '#94b8ff', '#cfaeff', '#6ee8d2', '#ffffff',
        \ ]
endif

function! s:NormalizeAttr(attr, is_cterm) abort
  if empty(a:attr) || a:attr ==# 'NONE'
    return 'NONE'
  endif
  let l:parts = split(a:attr, ',')
  let l:out = []
  for l:part in l:parts
    if l:part ==# 'italic' && !s:italics
      continue
    endif
    if a:is_cterm && l:part ==# 'undercurl'
      call add(l:out, 'underline')
    else
      call add(l:out, l:part)
    endif
  endfor
  return empty(l:out) ? 'NONE' : join(l:out, ',')
endfunction

function! s:Map8Color(val, is_bg) abort
  if empty(a:val) || a:val ==# 'NONE'
    return a:val
  endif
  let l:n = str2nr(a:val)
  if l:n >= 8 && l:n <= 15
    if !a:is_bg && l:n == 8
      return '7'
    endif
    return string(l:n - 8)
  endif
  return a:val
endfunction

function! s:Hi(group, gfg, gbg, c256fg, c256bg, c16fg, c16bg, attr, ...) abort
  let l:gui_attr = s:NormalizeAttr(a:attr, 0)
  let l:cterm_attr = s:NormalizeAttr(a:attr, 1)
  let l:cmd = 'highlight ' . a:group
  let l:cmd .= ' guifg=' . (empty(a:gfg) ? 'NONE' : a:gfg)
  let l:cmd .= ' guibg=' . (empty(a:gbg) ? 'NONE' : a:gbg)
  let l:cmd .= ' gui=' . l:gui_attr
  if a:0 > 0 && !empty(a:1)
    let l:cmd .= ' guisp=' . a:1
  endif

  if s:t_Co >= 256
    let l:cmd .= ' ctermfg=' . (empty(a:c256fg) ? 'NONE' : a:c256fg)
    let l:cmd .= ' ctermbg=' . (empty(a:c256bg) ? 'NONE' : a:c256bg)
  elseif s:t_Co >= 16
    let l:cmd .= ' ctermfg=' . (empty(a:c16fg) ? 'NONE' : a:c16fg)
    let l:cmd .= ' ctermbg=' . (empty(a:c16bg) ? 'NONE' : a:c16bg)
  elseif s:t_Co >= 8
    let l:cmd .= ' ctermfg=' . s:Map8Color(empty(a:c16fg) ? 'NONE' : a:c16fg, 0)
    let l:cmd .= ' ctermbg=' . s:Map8Color(empty(a:c16bg) ? 'NONE' : a:c16bg, 1)
  endif
  let l:cmd .= ' cterm=' . l:cterm_attr

  execute l:cmd
endfunction

" ---------------------------------------------------------------------------
" Core UI
" ---------------------------------------------------------------------------
let s:normal_gbg = s:transparent ? 'NONE' : '#1c1e26'
let s:normal_c256bg = s:transparent ? 'NONE' : '234'

call s:Hi('Normal',           '#d8dee9', s:normal_gbg, '253', s:normal_c256bg, '7',  'NONE', 'NONE')
hi! link NormalNC Normal
hi! link Terminal Normal

call s:Hi('CursorLine',       'NONE',    '#242734',    'NONE', '235', 'NONE', 'NONE', 'NONE')
call s:Hi('CursorColumn',     'NONE',    '#242734',    'NONE', '235', 'NONE', 'NONE', 'NONE')
call s:Hi('ColorColumn',      'NONE',    '#242734',    'NONE', '235', 'NONE', '0',    'NONE')
call s:Hi('LineNr',           '#525a70', 'NONE',       '240',  'NONE', '8',   'NONE', 'NONE')
call s:Hi('LineNrAbove',      '#525a70', 'NONE',       '240',  'NONE', '8',   'NONE', 'NONE')
call s:Hi('LineNrBelow',      '#525a70', 'NONE',       '240',  'NONE', '8',   'NONE', 'NONE')
call s:Hi('CursorLineNr',     '#e5c07b', '#242734',    '222',  '235', '11',  'NONE', 'bold')
call s:Hi('SignColumn',       '#525a70', 'NONE',       '240',  'NONE', '8',   'NONE', 'NONE')
call s:Hi('FoldColumn',       '#525a70', 'NONE',       '240',  'NONE', '8',   'NONE', 'NONE')
call s:Hi('Folded',           '#828bb8', '#232635',    '103',  '235', '8',   '0',    'NONE')
call s:Hi('VertSplit',        '#3b4259', 'NONE',       '238',  'NONE', '8',   'NONE', 'NONE')
call s:Hi('NonText',          '#434a61', 'NONE',       '239',  'NONE', '8',   'NONE', 'NONE')
call s:Hi('EndOfBuffer',      '#434a61', 'NONE',       '239',  'NONE', '8',   'NONE', 'NONE')
call s:Hi('SpecialKey',       '#434a61', 'NONE',       '239',  'NONE', '8',   'NONE', 'NONE')
call s:Hi('Conceal',          '#434a61', 'NONE',       '239',  'NONE', '8',   'NONE', 'NONE')

call s:Hi('StatusLine',       '#d8dee9', '#2b3040',    '253',  '237', '15',  '0',    'bold')
call s:Hi('StatusLineNC',     '#7c86a6', '#212430',    '103',  '235', '8',   '0',    'NONE')
hi! link StatusLineTerm StatusLine
hi! link StatusLineTermNC StatusLineNC

call s:Hi('TabLine',          '#7c86a6', '#212430',    '103',  '235', '8',   '0',    'NONE')
call s:Hi('TabLineFill',      '#525a70', '#181a21',    '240',  '233', '8',   '0',    'NONE')
call s:Hi('TabLineSel',       '#ffffff', '#33467c',    '231',  '24',  '15',  '4',    'bold')

if s:t_Co < 0 || s:t_Co >= 256 || (has('termguicolors') && &termguicolors)
  call s:Hi('Visual',         'NONE',    '#2e3f6e',    'NONE', '24',  'NONE', 'NONE', 'NONE')
else
  call s:Hi('Visual',         'NONE',    '#2e3f6e',    'NONE', '24',  'NONE', 'NONE', 'reverse')
endif
hi! link VisualNOS Visual

call s:Hi('Search',           '#1c1e26', '#e5c07b',    '234',  '222', '0',   '11',   'NONE')
call s:Hi('IncSearch',        '#1c1e26', '#ff9e64',    '234',  '215', '0',   '3',    'bold')
call s:Hi('CurSearch',        '#1c1e26', '#ff9e64',    '234',  '215', '0',   '3',    'bold')
call s:Hi('MatchParen',       '#ff9e64', '#353b52',    '215',  '238', '11',  '8',    'bold')
call s:Hi('WildMenu',         '#ffffff', '#33467c',    '231',  '24',  '15',  '4',    'bold')
call s:Hi('QuickFixLine',     'NONE',    '#2b3552',    'NONE', '237', 'NONE', '4',   'bold')

call s:Hi('Directory',        '#7aa2f7', 'NONE',       '111',  'NONE', '12',  'NONE', 'bold')
call s:Hi('Title',            '#7aa2f7', 'NONE',       '111',  'NONE', '12',  'NONE', 'bold')
call s:Hi('ErrorMsg',         '#f7768e', 'NONE',       '211',  'NONE', '9',   'NONE', 'bold')
call s:Hi('WarningMsg',       '#e5c07b', 'NONE',       '222',  'NONE', '11',  'NONE', 'bold')
call s:Hi('ModeMsg',          '#9ece6a', 'NONE',       '114',  'NONE', '10',  'NONE', 'bold')
call s:Hi('MoreMsg',          '#4fd6be', 'NONE',       '79',   'NONE', '14',  'NONE', 'bold')
call s:Hi('Question',         '#4fd6be', 'NONE',       '79',   'NONE', '14',  'NONE', 'bold')

" Diff
call s:Hi('DiffAdd',          'NONE',    '#20303b',    'NONE', '23',  '0',   '2',    'NONE')
call s:Hi('DiffChange',       'NONE',    '#1f283d',    'NONE', '17',  '7',   '4',    'NONE')
call s:Hi('DiffDelete',       '#f7768e', '#3a222b',    '211',  '52',  '15',  '1',    'NONE')
call s:Hi('DiffText',         'NONE',    '#33467c',    'NONE', '24',  '15',  '4',    'bold')
call s:Hi('Added',            '#9ece6a', 'NONE',       '114',  'NONE', '10',  'NONE', 'NONE')
call s:Hi('Changed',          '#e5c07b', 'NONE',       '222',  'NONE', '11',  'NONE', 'NONE')
call s:Hi('Removed',          '#f7768e', 'NONE',       '211',  'NONE', '9',   'NONE', 'NONE')

" Spelling
call s:Hi('SpellBad',         'NONE',    'NONE',       'NONE', 'NONE', 'NONE', 'NONE', 'undercurl', '#f7768e')
call s:Hi('SpellCap',         'NONE',    'NONE',       'NONE', 'NONE', 'NONE', 'NONE', 'undercurl', '#e5c07b')
call s:Hi('SpellLocal',       'NONE',    'NONE',       'NONE', 'NONE', 'NONE', 'NONE', 'undercurl', '#4fd6be')
call s:Hi('SpellRare',        'NONE',    'NONE',       'NONE', 'NONE', 'NONE', 'NONE', 'undercurl', '#bb9af7')

" ---------------------------------------------------------------------------
" Native Popup Menu & Completion
" ---------------------------------------------------------------------------
call s:Hi('Pmenu',            '#d8dee9', '#252936',    '253',  '236', '7',   '0',    'NONE')
call s:Hi('PmenuSel',         '#ffffff', '#33467c',    '231',  '24',  '15',  '4',    'bold')
call s:Hi('PmenuSbar',        'NONE',    '#1f222e',    'NONE', '235', 'NONE', '0',   'NONE')
call s:Hi('PmenuThumb',       'NONE',    '#565f89',    'NONE', '60',  'NONE', '8',   'NONE')
call s:Hi('PmenuKind',        '#4fd6be', '#252936',    '79',   '236', '14',  '0',    'NONE')
call s:Hi('PmenuKindSel',     '#6ee8d2', '#33467c',    '79',   '24',  '14',  '4',    'bold')
call s:Hi('PmenuExtra',       '#9aa5ce', '#252936',    '146',  '236', '8',   '0',    'NONE')
call s:Hi('PmenuExtraSel',    '#d8dee9', '#33467c',    '253',  '24',  '7',   '4',    'NONE')
call s:Hi('PmenuMatch',       '#ff9e64', '#252936',    '215',  '236', '3',   '0',    'bold')
call s:Hi('PmenuMatchSel',    '#ffd787', '#33467c',    '222',  '24',  '11',  '4',    'bold')

hi! link MessageWindow Pmenu
hi! link PopupNotification Pmenu
hi! link PopupSelected PmenuSel

" ---------------------------------------------------------------------------
" Standard Syntax Groups (always bg=NONE so floats/CursorLine blend cleanly)
" ---------------------------------------------------------------------------
call s:Hi('Comment',          '#7c86a6', 'NONE',       '103',  'NONE', '8',   'NONE', 'italic')
call s:Hi('Constant',         '#ff9e64', 'NONE',       '215',  'NONE', '3',   'NONE', 'NONE')
call s:Hi('Number',           '#ff9e64', 'NONE',       '215',  'NONE', '3',   'NONE', 'NONE')
call s:Hi('Float',            '#ff9e64', 'NONE',       '215',  'NONE', '3',   'NONE', 'NONE')
call s:Hi('Boolean',          '#ff9e64', 'NONE',       '215',  'NONE', '3',   'NONE', 'NONE')
call s:Hi('String',           '#9ece6a', 'NONE',       '114',  'NONE', '10',  'NONE', 'NONE')
call s:Hi('Character',        '#9ece6a', 'NONE',       '114',  'NONE', '10',  'NONE', 'NONE')
call s:Hi('Identifier',       '#a9d1e8', 'NONE',       '153',  'NONE', '6',   'NONE', 'NONE')
call s:Hi('Function',         '#7aa2f7', 'NONE',       '111',  'NONE', '12',  'NONE', 'NONE')
call s:Hi('Statement',        '#bb9af7', 'NONE',       '141',  'NONE', '13',  'NONE', 'NONE')
call s:Hi('Keyword',          '#bb9af7', 'NONE',       '141',  'NONE', '13',  'NONE', 'NONE')
call s:Hi('Conditional',      '#bb9af7', 'NONE',       '141',  'NONE', '13',  'NONE', 'NONE')
call s:Hi('Repeat',           '#bb9af7', 'NONE',       '141',  'NONE', '13',  'NONE', 'NONE')
call s:Hi('Exception',        '#bb9af7', 'NONE',       '141',  'NONE', '13',  'NONE', 'NONE')
call s:Hi('Label',            '#bb9af7', 'NONE',       '141',  'NONE', '13',  'NONE', 'NONE')
call s:Hi('Structure',        '#bb9af7', 'NONE',       '141',  'NONE', '13',  'NONE', 'NONE')
call s:Hi('StorageClass',     '#bb9af7', 'NONE',       '141',  'NONE', '13',  'NONE', 'NONE')
call s:Hi('Operator',         '#89b4d8', 'NONE',       '110',  'NONE', '6',   'NONE', 'NONE')
call s:Hi('Delimiter',        '#89b4d8', 'NONE',       '110',  'NONE', '6',   'NONE', 'NONE')
call s:Hi('Include',          '#4fd6be', 'NONE',       '79',   'NONE', '14',  'NONE', 'NONE')
call s:Hi('PreProc',          '#f7768e', 'NONE',       '211',  'NONE', '9',   'NONE', 'NONE')
call s:Hi('Define',           '#f7768e', 'NONE',       '211',  'NONE', '9',   'NONE', 'NONE')
call s:Hi('Macro',            '#f7768e', 'NONE',       '211',  'NONE', '9',   'NONE', 'NONE')
call s:Hi('PreCondit',        '#f7768e', 'NONE',       '211',  'NONE', '9',   'NONE', 'NONE')
call s:Hi('Type',             '#e5c07b', 'NONE',       '222',  'NONE', '11',  'NONE', 'NONE')
call s:Hi('Typedef',          '#e5c07b', 'NONE',       '222',  'NONE', '11',  'NONE', 'NONE')
call s:Hi('Special',          '#f7768e', 'NONE',       '211',  'NONE', '9',   'NONE', 'NONE')
call s:Hi('SpecialChar',      '#f7768e', 'NONE',       '211',  'NONE', '9',   'NONE', 'NONE')
call s:Hi('Tag',              '#f7768e', 'NONE',       '211',  'NONE', '9',   'NONE', 'NONE')
call s:Hi('Debug',            '#f7768e', 'NONE',       '211',  'NONE', '9',   'NONE', 'NONE')
call s:Hi('SpecialComment',   '#7c86a6', 'NONE',       '103',  'NONE', '8',   'NONE', 'bold')
call s:Hi('Underlined',       '#4fd6be', 'NONE',       '79',   'NONE', '14',  'NONE', 'underline')
call s:Hi('Ignore',           '#434a61', 'NONE',       '239',  'NONE', '8',   'NONE', 'NONE')
call s:Hi('Error',            '#f7768e', '#3a222b',    '211',  '52',  '15',  '1',    'bold')
call s:Hi('Todo',             '#1c1e26', '#e5c07b',    '234',  '222', '0',   '11',   'bold')

" ---------------------------------------------------------------------------
" Markdown (used by coc.nvim hover documentation popups)
" ---------------------------------------------------------------------------
call s:Hi('markdownH1',               '#7aa2f7', 'NONE', '111', 'NONE', '12', 'NONE', 'bold')
call s:Hi('markdownH2',               '#7aa2f7', 'NONE', '111', 'NONE', '12', 'NONE', 'bold')
call s:Hi('markdownH3',               '#7aa2f7', 'NONE', '111', 'NONE', '12', 'NONE', 'bold')
call s:Hi('markdownH4',               '#7aa2f7', 'NONE', '111', 'NONE', '12', 'NONE', 'bold')
call s:Hi('markdownH5',               '#7aa2f7', 'NONE', '111', 'NONE', '12', 'NONE', 'bold')
call s:Hi('markdownH6',               '#7aa2f7', 'NONE', '111', 'NONE', '12', 'NONE', 'bold')
call s:Hi('markdownHeadingDelimiter', '#7aa2f7', 'NONE', '111', 'NONE', '12', 'NONE', 'bold')
call s:Hi('markdownCode',             '#9ece6a', 'NONE', '114', 'NONE', '10', 'NONE', 'NONE')
call s:Hi('markdownCodeBlock',        '#9ece6a', 'NONE', '114', 'NONE', '10', 'NONE', 'NONE')
call s:Hi('markdownCodeDelimiter',    '#9ece6a', 'NONE', '114', 'NONE', '10', 'NONE', 'NONE')
call s:Hi('markdownUrl',              '#4fd6be', 'NONE', '79',  'NONE', '14', 'NONE', 'underline')
call s:Hi('markdownBold',             '#d8dee9', 'NONE', '253', 'NONE', '15', 'NONE', 'bold')
call s:Hi('markdownItalic',           '#d8dee9', 'NONE', '253', 'NONE', '7',  'NONE', 'italic')
call s:Hi('markdownListMarker',       '#ff9e64', 'NONE', '215', 'NONE', '3',  'NONE', 'NONE')
call s:Hi('markdownRule',             '#ff9e64', 'NONE', '215', 'NONE', '3',  'NONE', 'NONE')

" ---------------------------------------------------------------------------
" odin.vim refinements
" ---------------------------------------------------------------------------
hi! link odinTagNote PreProc

" ---------------------------------------------------------------------------
" coc.nvim floating windows, completion menu, diagnostics, and hints
" ---------------------------------------------------------------------------
call s:Hi('CocFloating',            '#d8dee9', '#252936', '253',  '236', '7',   '0',    'NONE')
call s:Hi('CocFloatBorder',         '#4c566a', '#252936', '240',  '236', '8',   '0',    'NONE')
call s:Hi('CocFloatDividingLine',   '#3b4259', '#252936', '238',  '236', '8',   '0',    'NONE')
call s:Hi('CocFloatActive',         '#7aa2f7', '#252936', '111',  '236', '12',  '0',    'bold')
hi! link CocPumMenu CocFloating
call s:Hi('CocMenuSel',             '#ffffff', '#33467c', '231',  '24',  '15',  '4',    'bold')
call s:Hi('CocPumSearch',           '#ff9e64', 'NONE',    '215',  'NONE', '3',  'NONE', 'bold')
call s:Hi('CocPumDetail',           '#9aa5ce', 'NONE',    '146',  'NONE', '8',  'NONE', 'NONE')
call s:Hi('CocPumShortcut',         '#7c86a6', 'NONE',    '103',  'NONE', '8',  'NONE', 'NONE')
call s:Hi('CocPumVirtualText',      '#6c7693', 'NONE',    '243',  'NONE', '8',  'NONE', 'NONE')
call s:Hi('CocVirtualText',         '#6c7693', 'NONE',    '243',  'NONE', '8',  'NONE', 'NONE')
call s:Hi('CocInputBoxVirtualText', '#6c7693', 'NONE',    '243',  'NONE', '8',  'NONE', 'NONE')
hi! link CocFloatSbar PmenuSbar
hi! link CocFloatThumb PmenuThumb

call s:Hi('CocHighlightText',       'NONE',    '#2c3247', 'NONE', '237', 'NONE', '8',   'NONE')
call s:Hi('CocHighlightRead',       'NONE',    '#2c3247', 'NONE', '237', 'NONE', '8',   'NONE')
call s:Hi('CocHighlightWrite',      'NONE',    '#2c3247', 'NONE', '237', 'NONE', '8',   'NONE')
call s:Hi('CocSearch',              '#ff9e64', 'NONE',    '215',  'NONE', '3',  'NONE', 'bold')

call s:Hi('CocMarkdownHeader',      '#7aa2f7', 'NONE',    '111',  'NONE', '12', 'NONE', 'bold')
call s:Hi('CocMarkdownCode',        '#9ece6a', 'NONE',    '114',  'NONE', '10', 'NONE', 'NONE')
call s:Hi('CocMarkdownLink',        '#4fd6be', 'NONE',    '79',   'NONE', '14', 'NONE', 'underline')

call s:Hi('CocErrorSign',           '#f7768e', 'NONE',    '211',  'NONE', '9',  'NONE', 'NONE')
call s:Hi('CocWarningSign',         '#e5c07b', 'NONE',    '222',  'NONE', '11', 'NONE', 'NONE')
call s:Hi('CocInfoSign',            '#7aa2f7', 'NONE',    '111',  'NONE', '12', 'NONE', 'NONE')
call s:Hi('CocHintSign',            '#4fd6be', 'NONE',    '79',   'NONE', '14', 'NONE', 'NONE')

call s:Hi('CocErrorFloat',          '#f7768e', '#252936', '211',  '236', '9',   '0',    'NONE')
call s:Hi('CocWarningFloat',        '#e5c07b', '#252936', '222',  '236', '11',  '0',    'NONE')
call s:Hi('CocInfoFloat',           '#7aa2f7', '#252936', '111',  '236', '12',  '0',    'NONE')
call s:Hi('CocHintFloat',           '#4fd6be', '#252936', '79',   '236', '14',  '0',    'NONE')

call s:Hi('CocErrorVirtualText',    '#f7768e', 'NONE',    '211',  'NONE', '9',  'NONE', 'NONE')
call s:Hi('CocWarningVirtualText',  '#e5c07b', 'NONE',    '222',  'NONE', '11', 'NONE', 'NONE')
call s:Hi('CocInfoVirtualText',     '#7aa2f7', 'NONE',    '111',  'NONE', '12', 'NONE', 'NONE')
call s:Hi('CocHintVirtualText',     '#4fd6be', 'NONE',    '79',   'NONE', '14', 'NONE', 'NONE')

call s:Hi('CocErrorHighlight',      'NONE',    'NONE',    'NONE', 'NONE', 'NONE', 'NONE', 'undercurl', '#f7768e')
call s:Hi('CocWarningHighlight',    'NONE',    'NONE',    'NONE', 'NONE', 'NONE', 'NONE', 'undercurl', '#e5c07b')
call s:Hi('CocInfoHighlight',       'NONE',    'NONE',    'NONE', 'NONE', 'NONE', 'NONE', 'undercurl', '#7aa2f7')
call s:Hi('CocHintHighlight',       'NONE',    'NONE',    'NONE', 'NONE', 'NONE', 'NONE', 'undercurl', '#4fd6be')

call s:Hi('CocInlayHint',           '#6c7693', '#20232e', '243',  '235', '8',   'NONE', 'NONE')
call s:Hi('CocInlayHintParameter',  '#6c7693', '#20232e', '243',  '235', '8',   'NONE', 'NONE')
call s:Hi('CocInlayHintType',       '#6c7693', '#20232e', '243',  '235', '8',   'NONE', 'NONE')

" ---------------------------------------------------------------------------
" coc.nvim LSP Semantic Tokens
" ---------------------------------------------------------------------------
hi! link CocSemTypeNamespace Include
hi! link CocSemTypeStruct Type
hi! link CocSemTypeType Type
hi! link CocSemTypeEnum Type
hi! link CocSemTypeInterface Type
hi! link CocSemTypeClass Type
hi! link CocSemTypeTypeParameter Type
hi! link CocSemTypeFunction Function
hi! link CocSemTypeMethod Function
hi! link CocSemTypeEnumMember Constant
hi! link CocSemTypeMacro Macro
hi! link CocSemTypeDecorator PreProc
hi! link CocSemTypeKeyword Keyword
hi! link CocSemTypeModifier StorageClass
hi! link CocSemTypeString String
hi! link CocSemTypeNumber Number
hi! link CocSemTypeBoolean Boolean
hi! link CocSemTypeRegexp String
hi! link CocSemTypeOperator Operator
hi! link CocSemTypeComment Comment

call s:Hi('CocSemTypeVariable',     '#d8dee9', 'NONE',    '253',  'NONE', '7',  'NONE', 'NONE')
call s:Hi('CocSemTypeParameter',    '#d4be98', 'NONE',    '187',  'NONE', '7',  'NONE', 'NONE')
call s:Hi('CocSemTypeProperty',     '#a9d1e8', 'NONE',    '153',  'NONE', '6',  'NONE', 'NONE')

" ---------------------------------------------------------------------------
" coc.nvim Completion Symbol Kind Colors
" ---------------------------------------------------------------------------
call s:Hi('CocSymbolStruct',        '#e5c07b', 'NONE',    '222',  'NONE', '11', 'NONE', 'NONE')
call s:Hi('CocSymbolEnum',          '#e5c07b', 'NONE',    '222',  'NONE', '11', 'NONE', 'NONE')
call s:Hi('CocSymbolInterface',     '#e5c07b', 'NONE',    '222',  'NONE', '11', 'NONE', 'NONE')
call s:Hi('CocSymbolClass',         '#e5c07b', 'NONE',    '222',  'NONE', '11', 'NONE', 'NONE')
call s:Hi('CocSymbolTypeParameter', '#e5c07b', 'NONE',    '222',  'NONE', '11', 'NONE', 'NONE')

call s:Hi('CocSymbolFunction',      '#7aa2f7', 'NONE',    '111',  'NONE', '12', 'NONE', 'NONE')
call s:Hi('CocSymbolMethod',        '#7aa2f7', 'NONE',    '111',  'NONE', '12', 'NONE', 'NONE')
call s:Hi('CocSymbolConstructor',   '#7aa2f7', 'NONE',    '111',  'NONE', '12', 'NONE', 'NONE')

call s:Hi('CocSymbolNamespace',     '#4fd6be', 'NONE',    '79',   'NONE', '14', 'NONE', 'NONE')
call s:Hi('CocSymbolModule',        '#4fd6be', 'NONE',    '79',   'NONE', '14', 'NONE', 'NONE')
call s:Hi('CocSymbolPackage',       '#4fd6be', 'NONE',    '79',   'NONE', '14', 'NONE', 'NONE')

call s:Hi('CocSymbolVariable',      '#a9d1e8', 'NONE',    '153',  'NONE', '6',  'NONE', 'NONE')
call s:Hi('CocSymbolField',         '#a9d1e8', 'NONE',    '153',  'NONE', '6',  'NONE', 'NONE')
call s:Hi('CocSymbolProperty',      '#a9d1e8', 'NONE',    '153',  'NONE', '6',  'NONE', 'NONE')

call s:Hi('CocSymbolConstant',      '#ff9e64', 'NONE',    '215',  'NONE', '3',  'NONE', 'NONE')
call s:Hi('CocSymbolEnumMember',    '#ff9e64', 'NONE',    '215',  'NONE', '3',  'NONE', 'NONE')
call s:Hi('CocSymbolNumber',        '#ff9e64', 'NONE',    '215',  'NONE', '3',  'NONE', 'NONE')
call s:Hi('CocSymbolBoolean',       '#ff9e64', 'NONE',    '215',  'NONE', '3',  'NONE', 'NONE')

call s:Hi('CocSymbolKeyword',       '#bb9af7', 'NONE',    '141',  'NONE', '13', 'NONE', 'NONE')
call s:Hi('CocSymbolString',        '#9ece6a', 'NONE',    '114',  'NONE', '10', 'NONE', 'NONE')

let &cpoptions = s:save_cpo
unlet s:save_cpo
