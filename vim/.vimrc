" import plugings
call plug#begin('~/.vim/plugged')
Plug 'vim-airline/vim-airline'                  " fabulous status bar
Plug 'ctrlpvim/ctrlp.vim'                       " easy file finding
Plug 'scrooloose/nerdtree'                      " nerd tree
Plug 'majutsushi/tagbar'                        " tagbar
Plug 'skanehira/vsession'                       " session manager
Plug 'tpope/vim-fugitive'                       " git command wrapper
Plug 'rust-lang/rust.vim'                       " rust language support
Plug 'https://codeberg.org/ziglang/zig.vim'     " zig language support
Plug 'jack-ji/odin.vim'                         " odin language support
Plug 'fatih/vim-go'                             " go language support
Plug 'joerdav/templ.vim'                        " go templ support
Plug 'dart-lang/dart-vim-plugin'                " dart language support
Plug 'sedyh/ebitengine-kage-vim'                " Kage shader language support
Plug 'tikhomirov/vim-glsl'                      " glsl language support
Plug 'beyondmarc/hlsl.vim'                      " hlsl language support
Plug 'neoclide/coc.nvim', {'branch':'release'}  " vscode-like auto-completion using LSP
call plug#end()

" basic settings
set nocompatible
filetype plugin indent on
syntax on

" colorscheme & ANSI terminal capabilities
set background=dark
if has('termguicolors') && ($COLORTERM ==# 'truecolor' || $COLORTERM ==# '24bit' || &term =~# '\%(kitty\|alacritty\|wezterm\|ghostty\|foot\|rio\)')
  if empty(&t_8f) || empty(&t_8b)
    let &t_8f = "\<Esc>[38;2;%lu;%lu;%lum"
    let &t_8b = "\<Esc>[48;2;%lu;%lu;%lum"
  endif
  set termguicolors
endif
colorscheme inkstone
set number
set laststatus=2
set incsearch
set hlsearch
set hidden

" return to normal mode more naturaly
inoremap jk <esc>

" tab settings
set tabstop=4
set shiftwidth=4

" c/c++ language auto-indent settings
set autoindent
set cinoptions+=:0,g0,N-s

" ctrlp settings
let g:ctrlp_map = '<c-p>'
let g:ctrlp_cmd = 'CtrlP'
let g:ctrlp_custom_ignore = {
  \ 'dir':  '\v[\/]\.(git|hg|svn)$|node_modules|zig-out|zig-cache',
  \ 'file': '\v\.(exe|pdb|so|dll|o|obj|dylib|a)$',
  \ }

" avoid freezing the vim process forever, see
" https://github.com/neovim/neovim/issues/6660
if has("win32") && has("nvim")
  nnoremap <C-z> <nop>
  inoremap <C-z> <nop>
  vnoremap <C-z> <nop>
  snoremap <C-z> <nop>
  xnoremap <C-z> <nop>
  cnoremap <C-z> <nop>
  onoremap <C-z> <nop>
endif

" coc related settings
source $HOME/.vim/coc-settings.vim

" vim-go settings
let g:go_doc_popup_window = 1
au FileType go nmap <leader>r <Plug>(go-run)

" dart settings
let g:dart_style_guide = 2
let g:dart_format_on_save = v:true

" php settings
autocmd FileType php set iskeyword+=$
