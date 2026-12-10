" Entry point. Kept in legacy Vim script on purpose: an old Vim stops here with one clear message instead of
" failing on Vim9 syntax. Everything it loads is Vim9 script.
"
" Layout (mirrors the Neovim config):
"   config/    options, plugins (vim-plug), keymaps, autocmds
"   plugins/   one file per area: the Plug lines, the plugin settings and the plugin keys
"   autoload/  own modules, loaded on first use (utils/...)
"
" 9.1.1590 is the patch the completion needs (the 'autocomplete' option): an older 9.1 would fail in the middle
" of config/plugins.vim and start without any plugin.
if !has('patch-9.1.1590')
    echohl WarningMsg
    echomsg 'This config needs Vim 9.1.1590 or newer (found ' . v:version / 100 . '.' . v:version % 100
        \ . (exists('v:versionlong') ? '.' . printf('%04d', v:versionlong % 10000) : '') . '): nothing was loaded'
    echohl None
    finish
endif

if &compatible
    set nocompatible
endif

let g:vim_config_dir = expand('<sfile>:p:h')
let g:vim_data_dir = (empty($XDG_DATA_HOME) ? expand('~/.local/share') : $XDG_DATA_HOME) . '/vim'
let g:vim_state_dir = (empty($XDG_STATE_HOME) ? expand('~/.local/state') : $XDG_STATE_HOME) . '/vim'

" Vim adds ~/.config/vim to 'runtimepath' by itself only since 9.1.0327 and only when it found this file there.
" Do it by hand otherwise (older Vim with a ~/.vimrc shim, `vim -u <this file>`).
if index(map(split(&runtimepath, ','), 'resolve(expand(v:val))'), resolve(g:vim_config_dir)) < 0
    execute 'set runtimepath^=' . fnameescape(g:vim_config_dir)
    execute 'set runtimepath+=' . fnameescape(g:vim_config_dir . '/after')
    let &packpath = &runtimepath
endif

let g:mapleader = ' '
let g:maplocalleader = ' '

" An error in one file (an option an older Vim does not know, a missing plugin) must not take the rest of the
" config with it: it is reported and the next file is loaded.
for s:name in ['options', 'plugins', 'keymaps', 'autocmds']
    try
        execute 'source' fnameescape(g:vim_config_dir . '/config/' . s:name . '.vim')
    catch
        echohl ErrorMsg
        echomsg 'config/' . s:name . '.vim: ' . v:exception . ' (' . v:throwpoint . ')'
        echohl None
    endtry
endfor
unlet s:name