vim9script
# Pickers, file tree, harpoon, tmux navigation, undo tree, jumps.

import autoload 'utils/keys.vim'
import autoload 'utils/pickers.vim'
import autoload 'utils/harpoon.vim'
import autoload 'utils/terminal.vim'
import autoload 'utils/project.vim'
import autoload 'modules/java/jdtls.vim'
import autoload 'modules/java/move.vim' as java_move

# --- fzf: the pickers (Snacks picker in the Neovim config) --------------------------------------------------
# The base plugin comes with the fzf package; it is cloned only when the package did not bring it.
def FzfBaseDir(): string
    for dir in ['/opt/homebrew/opt/fzf', '/usr/local/opt/fzf', '/usr/share/doc/fzf/examples']
        if filereadable(dir .. '/plugin/fzf.vim')
            return dir
        endif
    endfor
    return ''
enddef

if !empty(FzfBaseDir())
    execute 'Plug' string(FzfBaseDir())
elseif empty(globpath(&runtimepath, 'plugin/fzf.vim'))
    Plug 'junegunn/fzf'
endif
Plug 'junegunn/fzf.vim'

# A popup inside Vim. Inside tmux, {tmux: '90%,85%'} would use a tmux popup instead.
g:fzf_layout = {window: {width: 0.9, height: 0.85}}
g:fzf_vim = {preview_window: ['right,55%,border-left', 'ctrl-/']}
# ctrl-\ (the vertical split key of the Neovim pickers) is not possible here: the fzf plugin passes these keys
# to the shell unquoted and the backslash breaks the command
g:fzf_action = {'ctrl-t': 'tab split', 'ctrl-x': 'split', 'ctrl-v': 'vsplit'}
# colours of the colour scheme
g:fzf_colors = {
    'fg': ['fg', 'Normal'],
    'bg': ['bg', 'Normal'],
    'hl': ['fg', 'Search'],
    'fg+': ['fg', 'CursorLine', 'CursorColumn', 'Normal'],
    'bg+': ['bg', 'CursorLine', 'CursorColumn'],
    'hl+': ['fg', 'IncSearch'],
    'info': ['fg', 'Comment'],
    'border': ['fg', 'FloatBorder'],
    'prompt': ['fg', 'Function'],
    'pointer': ['fg', 'Keyword'],
    'marker': ['fg', 'Keyword'],
    'spinner': ['fg', 'Label'],
    'header': ['fg', 'Comment'],
}

const work_dir = expand('~/serhii.home/work/git.work.payments.all')

keys.Map('n', '<leader><space>', () => pickers.BuffersOrRecentOrFiles(), 'Buffers')
keys.Map('n', '<leader>.', () => pickers.BuffersOrRecentOrFiles(), 'Buffers')
keys.Map('n', '<leader>,', () => pickers.Files(), 'Find Files (cwd)')
keys.Map('n', '<leader>/', () => pickers.Grep(), 'Grep (cwd)')
keys.Map('n', '<leader>m', () => pickers.Recent(true), 'Recent (cwd)')
keys.Map('n', '<leader>ff', () => pickers.Files(), 'Find Files (cwd)')
keys.Map('n', '<leader>fr', () => pickers.Recent(false), 'Recent')
keys.Map('n', '<leader>fb', '<Cmd>Buffers<CR>', 'Buffers')
keys.Map('n', '<leader>fz', () => pickers.Zoxide(), 'Zoxide find')
keys.Map('n', '<leader>fd', () => pickers.Directories(), 'Find Directories')
keys.Map('nx', '<leader>fp', () => pickers.FilePath(), '[F]ind File [P]ath (paste or copy)')
keys.Map('n', '<leader>g,', () => pickers.Files(work_dir), 'Find File (Working all)')
keys.Map('n', '<leader>g/', () => pickers.Grep([work_dir]), 'Grep (Working all)')
keys.Map('n', '<leader>sg', () => pickers.Grep(), 'Grep (cwd)')
keys.Map('nx', '<leader>sw', () => pickers.GrepWord(), 'Visual selection or word (cwd)')
keys.Map('n', '<leader>sb', '<Cmd>BLines<CR>', 'Buffer Lines')
keys.Map('n', '<leader>sh', '<Cmd>Helptags<CR>', 'Help Pages')
keys.Map('n', '<leader>sk', '<Cmd>Maps<CR>', 'Keymaps')
keys.Map('n', '<leader>sm', '<Cmd>Marks<CR>', 'Marks')
keys.Map('n', '<leader>sJ', '<Cmd>Jumps<CR>', 'Jumps')
keys.Map('n', '<leader>sC', '<Cmd>Commands<CR>', 'Commands')
keys.Map('n', '<leader>sc', '<Cmd>History:<CR>', 'Command History')
keys.Map('n', '<leader>:', '<Cmd>History:<CR>', 'Command History')
keys.Map('n', '<leader>s/', '<Cmd>History/<CR>', 'Search History')
keys.Map('n', '<leader>st', () => pickers.Grep([], '\b(TODO|FIXME|FIX|HACK|WARN|PERF|NOTE|BUG)\b'), 'Todo comments')
keys.Map('n', '<leader>uC', '<Cmd>Colors<CR>', 'Colorschemes')

# --- fern: the file tree (neo-tree in the Neovim config) ----------------------------------------------------
Plug 'lambdalisue/vim-nerdfont'
Plug 'lambdalisue/vim-glyph-palette'
Plug 'lambdalisue/vim-fern'
Plug 'lambdalisue/vim-fern-renderer-nerdfont'
Plug 'lambdalisue/vim-fern-git-status'
Plug 'lambdalisue/vim-fern-hijack'

g:fern#renderer = 'nerdfont'
g:fern#drawer_width = 40
# dot files are shown; what is hidden is the list of the Neovim config (IDE and build output)
g:fern#default_hidden = 1
g:fern#default_exclude = '^\%(\.git\|\.idea\|\.settings\|\.project\|\.factorypath\|\.DS_Store\|\.gradle'
    .. '\|\.classpath.*\|\.neotreeignore\|\.ignore\|target\|bin\|build\|gradlew\|gradlew\.bat\)$'

# Keys inside the tree: fern's own plus the ones of the Neovim tree.
# `r` and `m` of the tree. A Java class or package of a project that jdtls has open is moved by jdtls, so that
# the type name, the package line, the imports and the references follow (autoload/modules/java/move.vim).
# Everything else is the action of fern.
def FernMove(action: string)
    const node: dict<any> = fern#helper#new().sync.get_cursor_node()
    const path: string = get(node, '_path', '')
    const java_source = path =~# '/src/[^/]\+/java/' && (path =~# '\.java$' || isdirectory(path))
    if !java_source || empty(jdtls.Running())
        execute $"normal \<Plug>(fern-action-{action})"
        return
    endif
    const target = input('Move to: ', path, 'file')
    if !empty(target) && target !=# path && java_move.Move(path, target)
        execute "normal \<Plug>(fern-action-reload:all)"
    endif
enddef

# What a double click does on the line the cursor is on: a file is opened, a directory is opened or closed.
def FernClick(): string
    return fern#smart#leaf("\<Plug>(fern-action-open)",
        "\<Plug>(fern-action-expand:stay)", "\<Plug>(fern-action-collapse)")
enddef

def FernInit()
    setlocal number relativenumber cursorlineopt=both signcolumn=no
    glyph_palette#apply()
    nmap <buffer> <nowait> l <Plug>(fern-action-open-or-expand)
    nmap <buffer> <nowait> h <Plug>(fern-action-collapse)
    nmap <buffer> <nowait> <CR> <Plug>(fern-action-open-or-enter)
    nmap <buffer> <nowait> <BS> <Plug>(fern-action-leave)
    nmap <buffer> <nowait> . <Plug>(fern-action-enter)
    nmap <buffer> <nowait> \ <Plug>(fern-action-open:vsplit)
    nmap <buffer> <nowait> <Bar> <Plug>(fern-action-open:split)
    nmap <buffer> <nowait> a <Plug>(fern-action-new-path)
    nmap <buffer> <nowait> A <Plug>(fern-action-new-dir)
    nmap <buffer> <nowait> d <Plug>(fern-action-remove)
    nnoremap <buffer> <nowait> r <ScriptCmd>FernMove('rename')<CR>
    nnoremap <buffer> <nowait> m <ScriptCmd>FernMove('move')<CR>
    nmap <buffer> <nowait> y <Plug>(fern-action-clipboard-copy)
    nmap <buffer> <nowait> x <Plug>(fern-action-clipboard-move)
    nmap <buffer> <nowait> p <Plug>(fern-action-clipboard-paste)
    nmap <buffer> <nowait> c <Plug>(fern-action-yank:path)
    nmap <buffer> <nowait> gc <Plug>(fern-action-yank:label)
    nmap <buffer> <nowait> H <Plug>(fern-action-hidden:toggle)
    nmap <buffer> <nowait> R <Plug>(fern-action-reload:all)
    nmap <buffer> <nowait> O <Plug>(fern-action-open:system)
    nmap <buffer> <nowait> <Tab> <Plug>(fern-action-mark:toggle)j
    nnoremap <buffer> <nowait> q <Cmd>close<CR>
    # The mouse, for which fern has no keys: a double click opens (its first click has put the cursor on the
    # line). More clicks in a row select nothing: a selection means nothing in the tree.
    nmap <buffer> <expr> <2-LeftMouse> <SID>FernClick()
    nnoremap <buffer> <3-LeftMouse> <Nop>
    nnoremap <buffer> <4-LeftMouse> <Nop>
    # <C-h/j/k/l> move between windows and tmux panes in the tree as everywhere else. fern has them for itself
    # in its buffer (parent directory, mark, mark, redraw): without these the tree could not be left with them.
    for key in ['<C-h>', '<C-j>', '<C-k>', '<C-l>']
        execute $'silent! nunmap <buffer> {key}'
    endfor
enddef

augroup FernSetup
    autocmd!
    autocmd FileType fern FernInit()
augroup END

# The tree as a drawer on the left. {reveal}: put the cursor on the current file. {stay}: keep the focus in the
# window it is in (used at start).
def FernDrawer(reveal: bool, stay: bool = false)
    const file = expand('%:p')
    const target = reveal && filereadable(file) && stridx(file, getcwd() .. '/') == 0
        ? $' -reveal={fnameescape(file)}'
        : ''
    execute $'Fern . -drawer{stay ? " -stay" : " -toggle"}{target}'
enddef

# The directory of the current file in the current window, the cursor on the file.
def FernHere()
    const file = expand('%:p')
    if filereadable(file)
        execute $'Fern {fnameescape(fnamemodify(file, ":h"))} -reveal={fnameescape(file)}'
    else
        execute 'Fern .'
    endif
enddef

keys.Map('n', '<leader>e', () => FernDrawer(true), 'Toggle Explorer (reveal file)')
keys.Map('n', '<leader>E', () => FernDrawer(false), 'Toggle Explorer (cwd)')
keys.Map('n', '<leader>i', () => FernHere(), 'Explorer in this window')
keys.Map('n', '<leader>-', () => FernHere(), 'Explorer in this window')

# Open the tree at start in the folders listed in autoload/utils/project.vim, without taking the focus.
def g:OpenTreeOnStart()
    if project.IsInitOpenTree() && exists(':Fern') == 2
        FernDrawer(true, true)
    endif
enddef

# --- yazi ---------------------------------------------------------------------------------------------------
keys.Map('n', '<leader>yy', () => terminal.Yazi(), 'Open yazi at the current file')
keys.Map('n', '<leader>yw', () => terminal.Yazi(getcwd()), 'Open yazi in the working directory')

# --- harpoon (own, autoload/utils/harpoon.vim): the keys of the Neovim config -------------------------------
keys.Map('n', '<leader>H', () => harpoon.Add(), 'Harpoon File')
keys.Map('n', '<leader>h', () => harpoon.Menu(), 'Harpoon Quick Menu')
keys.Map('n', '<C-n>', () => harpoon.Next(), 'Harpoon next')
keys.Map('n', '<C-p>', () => harpoon.ToggleLast(), 'Harpoon toggle last visited')
def MapHarpoonNumbers()
    for number in range(1, 9)
        # a constant of its own per turn of the loop: every mapping keeps its number
        const target = number
        keys.Map('n', $'<leader>{target}', () => harpoon.Select(target), $'Harpoon to File {target}')
    endfor
enddef
MapHarpoonNumbers()

# --- tmux: <C-h/j/k/l> move between Vim windows and tmux panes ----------------------------------------------
Plug 'christoomey/vim-tmux-navigator'

# --- undo tree ----------------------------------------------------------------------------------------------
Plug 'mbbill/undotree', {'on': ['UndotreeToggle', 'UndotreeFocus']}
g:undotree_SetFocusWhenToggle = 1
keys.Map('n', '<leader>uu', '<Cmd>UndotreeToggle<CR>', 'Undotree Toggle')

# --- jumps inside the screen --------------------------------------------------------------------------------
# quick-scope marks the targets of f / F / t / T, sneak jumps with `s` + two characters and labels (flash.nvim
# in the Neovim config). Visual `s` belongs to "replace with register" (plugins/editor.vim).
Plug 'unblevable/quick-scope'
g:qs_highlight_on_keys = ['f', 'F', 't', 'T']

Plug 'justinmk/vim-sneak'
g:sneak#label = 1
g:sneak#use_ic_scs = 1
# f / t are left to Vim and quick-scope
g:sneak#f_reset = 0
g:sneak#t_reset = 0
nmap s <Plug>Sneak_s
nmap S <Plug>Sneak_S
omap s <Plug>Sneak_s
omap S <Plug>Sneak_S
# `;` and `,` stay with f / t: sneak takes them only when nothing else maps to its repeat keys
map <Plug>(sneak-repeat-unused-next) <Plug>Sneak_;
map <Plug>(sneak-repeat-unused-prev) <Plug>Sneak_,