vim9script
# Colour scheme, status line, key hints.

import autoload 'utils/keys.vim'

# --- colour scheme: Islands Dark, the same repository and the same options as in the Neovim config ----------
# (lua/plugins/ui/color-schema.lua). The local checkout when it is there, the published one otherwise.
if isdirectory(expand('~/tools/islands-colorscheme.nvim'))
    Plug '~/tools/islands-colorscheme.nvim'
else
    Plug 'sergii-dudar/islands-colorscheme.nvim'
endif
g:islands_dark_background = 'hard'
g:islands_dark_enable_italic = 1
g:islands_dark_enable_bold = 1
g:islands_dark_disable_italic_comment = 0
g:islands_dark_visual = 'islands'
g:islands_dark_float_style = 'blend'
g:islands_dark_statusline_style = 'default'
# applied in config/plugins.vim, once the plugins are on 'runtimepath'
g:colorscheme = 'islands-dark'

augroup ColorSchemeOverrides
    autocmd!
    autocmd ColorScheme islands-dark {
        # IntelliJ: the line number of the caret row
        highlight CursorLineNr guifg=#a1a3ab gui=bold cterm=bold
        highlight GreenBold guifg=#6aab73 gui=bold cterm=bold
        # unblevable/quick-scope
        highlight QuickScopePrimary guifg=#ff0000 gui=underline,bold cterm=underline,bold
        highlight QuickScopeSecondary guifg=#00ffff gui=underline,bold cterm=underline,bold
    }
augroup END

# --- status line: lightline with the theme that ships with the colour scheme --------------------------------
# One status line per window (Vim has no global one), so the file path of every window is in its own line:
# that is the job of the winbar in the Neovim config.
Plug 'itchyny/lightline.vim'
g:lightline = {
    colorscheme: 'islands_dark',
    active: {
        left: [['mode', 'paste'], ['gitbranch'], ['rootdir', 'diagnostics', 'filepath']],
        right: [['lineinfo'], ['percent'], ['zoom', 'hunks', 'lsp', 'filetype']],
    },
    inactive: {
        left: [['filepath']],
        right: [['lineinfo']],
    },
    component: {
        lineinfo: '%3l:%-2c',
    },
    component_function: {
        gitbranch: 'ui#statusline#GitBranch',
        rootdir: 'ui#statusline#RootDir',
        filepath: 'ui#statusline#FilePath',
        hunks: 'ui#statusline#Hunks',
        diagnostics: 'ui#statusline#Diagnostics',
        lsp: 'ui#statusline#Lsp',
        filetype: 'ui#statusline#FileType',
        zoom: 'ui#statusline#Zoom',
    },
    separator: {left: '', right: ''},
    subseparator: {left: ' ', right: ' '},
    enable: {statusline: 1, tabline: 0},
}

# --- key hints: press <leader> and wait ---------------------------------------------------------------------
# The descriptions come from the keymap helper (autoload/utils/keys.vim), which fills g:which_key_map.
Plug 'liuchengxu/vim-which-key', {'on': ['WhichKey', 'WhichKey!', 'WhichKeyVisual', 'WhichKeyVisual!']}
g:which_key_use_floating_win = 1
g:which_key_sep = '→'
g:which_key_fallback_to_native_key = 1
autocmd User vim-which-key {
    which_key#register('<Space>', 'g:which_key_map', 'n')
    which_key#register('<Space>', 'g:which_key_map_visual', 'v')
}
nnoremap <silent> <leader> <Cmd>WhichKey '<Space>'<CR>
xnoremap <silent> <leader> :<C-u>WhichKeyVisual '<Space>'<CR>

keys.Group('<leader>b', 'buffer')
keys.Group('<leader>c', 'code')
keys.Group('<leader>d', 'debug / docker')
keys.Group('<leader>w', 'windows')
keys.Group('<leader>C', 'convert')
keys.Group('<leader>Cj', 'json / java')
keys.Group('<leader>f', 'file / find')
keys.Group('<leader>g', 'git')
keys.Group('<leader>gh', 'hunks')
keys.Group('<leader>q', 'quit / session')
keys.Group('<leader>s', 'search')
keys.Group('<leader>u', 'ui')
keys.Group('<leader>x', 'quickfix')
keys.Group('<leader>y', 'yank / yazi')
keys.Group('<leader>z', 'zoom / diff')
keys.Group('<leader><Tab>', 'tabs')