" Language: OpenGL Shading Language
" Maintainer: Sergii Tykhomyrov <sergii@tykhomyrov.net>

if exists("b:did_indent")
  finish
endif

let b:did_indent = 1
let b:undo_indent = "setlocal autoindent< cindent< formatoptions< cinoptions<"
setlocal autoindent cindent
setlocal formatoptions+=roq
setlocal cinoptions&

" vim:set sts=2 sw=2 :
