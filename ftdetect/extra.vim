vim9script
# File types Vim does not detect by itself (after/ftdetect/*.lua in the Neovim config).
autocmd BufNewFile,BufRead *.avsc setfiletype json
autocmd BufNewFile,BufRead *.kbd setfiletype lisp