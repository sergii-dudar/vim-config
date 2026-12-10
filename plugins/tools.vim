vim9script
# Tool integrations.

import autoload 'utils/keys.vim'
import autoload 'utils/terminal.vim'

# --- databases: the same plugins as in the Neovim config (LazyVim sql extra) --------------------------------
Plug 'tpope/vim-dadbod', {'on': ['DB', 'DBUI', 'DBUIToggle', 'DBUIAddConnection', 'DBUIFindBuffer']}
Plug 'kristijanhusak/vim-dadbod-ui', {'on': ['DBUI', 'DBUIToggle', 'DBUIAddConnection', 'DBUIFindBuffer']}

# Connections and saved queries are shared with Neovim when it has them.
const nvim_db_dir = expand('~/.local/share/nvim/dadbod_ui')
g:db_ui_save_location = isdirectory(nvim_db_dir) ? nvim_db_dir : g:vim_data_dir .. '/dadbod_ui'
g:db_ui_tmp_query_location = g:vim_data_dir .. '/dadbod_ui/tmp'
g:db_ui_show_database_icon = 1
g:db_ui_use_nerd_fonts = 1
g:db_ui_execute_on_save = 0
keys.Map('n', '<leader>D', '<Cmd>DBUIToggle<CR>', 'Toggle DBUI')

# --- docker -------------------------------------------------------------------------------------------------
keys.Map('n', '<leader>dd', () => terminal.Float(['lazydocker']), 'LazyDocker')