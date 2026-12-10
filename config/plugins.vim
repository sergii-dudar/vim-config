vim9script
# Plugins: vim-plug, bootstrapped on first start as lazy.nvim is in the Neovim config. The plugins live outside
# the repository, in ~/.local/share/vim/plugged.
#
# The Plug lines, the settings and the keys of every plugin are in plugins/<area>.vim (the lua/plugins/<area>/
# of the Neovim config):
#   plugins/ui.vim          colour scheme, status line, which-key
#   plugins/navigation.vim  pickers (fzf), file tree (fern), tmux, harpoon, undo tree, jumps
#   plugins/editor.vim      surround, text objects, pairs, multiple cursors, split/join
#   plugins/git.vim         fugitive, gitgutter, lazygit
#   plugins/lsp.vim         language servers, completion, snippets, formatting
#   plugins/java.vim        jdtls and the Java keys
#   plugins/runner.vim      run and test keys, Markdown preview
#   plugins/debug.vim       debugger (vimspector)
#   plugins/tools.vim       databases (dadbod)
#
#   :PlugInstall  :PlugUpdate  :PlugClean  :PlugStatus     install / update / remove unused / state
#   :PlugSnapshot ~/.config/vim/plug-snapshot.vim          write the exact commits (the lazy-lock.json of Vim)

# Built into Vim, switched on here: gc / gcc comments, % on keywords, highlight of yanked text, .editorconfig,
# :Cfilter for the quickfix list.
packadd! comment
packadd! matchit
packadd! editorconfig
packadd! cfilter
g:hlyank_duration = 300
packadd! hlyank

# netrw is replaced by fern (plugins/navigation.vim)
g:loaded_netrw = 1
g:loaded_netrwPlugin = 1

const plug_dir = g:vim_data_dir .. '/vim-plug'
const plug_file = plug_dir .. '/plug.vim'

if !filereadable(plug_file) && executable('git')
    echo 'Installing vim-plug ...'
    silent system($'git clone --depth 1 https://github.com/junegunn/vim-plug.git {shellescape(plug_dir)}')
endif

if !filereadable(plug_file)
    # no git or no network: the editor still works, only without plugins
    echohl WarningMsg
    echomsg 'vim-plug is not available: started without plugins'
    echohl None
    filetype plugin indent on
    syntax enable
    finish
endif

execute 'source' fnameescape(plug_file)

plug#begin(g:vim_data_dir .. '/plugged')
for area in ['ui', 'navigation', 'editor', 'git', 'lsp', 'java', 'runner', 'debug', 'tools']
    execute 'source' fnameescape($'{g:vim_config_dir}/plugins/{area}.vim')
endfor
plug#end()

# First start, or a plugin was added to the list: install what is missing, then load the config again.
if !empty(g:plugs->values()->filter((_, plugin) => !isdirectory(plugin.dir)))
    autocmd VimEnter * ++once PlugInstall --sync | execute 'source' fnameescape(g:vim_config_dir .. '/vimrc')
endif

# silent!: on the very first start the colour scheme is not installed yet
execute 'silent! colorscheme' get(g:, 'colorscheme', 'default')