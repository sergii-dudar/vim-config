" Custom Ukrainian insert-mode keymap overrides. to switch lang use [ ctrl+6 ] in insert mode.
" default mapping `:echo globpath(&rtp, 'keymap/ukrainian-jcuken.vim')`
" The same file as nvim/.config/nvim/keymap/ukrainian-custom.vim: keep the two in sync.
scriptencoding utf-8

runtime keymap/ukrainian-jcuken.vim

let b:keymap_name = "uk-custom"

lnoremap <buffer> <Bslash> ʼ
lnoremap <buffer> ` ґ