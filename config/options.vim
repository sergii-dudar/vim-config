vim9script
# Options. Same values as the Neovim config (lua/config/options.lua on top of the LazyVim defaults), plus what
# Neovim has built in and Vim needs to be told.

# --- state files: out of $HOME and out of the project ------------------------------------------------------
for dir in ['undo', 'swap', 'backup', 'sessions']
    if !isdirectory($'{g:vim_state_dir}/{dir}')
        mkdir($'{g:vim_state_dir}/{dir}', 'p', 0o700)
    endif
endfor
&undodir = g:vim_state_dir .. '/undo//'
&directory = g:vim_state_dir .. '/swap//'
&backupdir = g:vim_state_dir .. '/backup//'
&viminfofile = g:vim_state_dir .. '/viminfo'
set undofile undolevels=10000
set noswapfile nobackup
set viminfo='200,<50,s10,h

# --- what Neovim does by default --------------------------------------------------------------------------
set encoding=utf-8
set hidden autoread autowrite confirm
set belloff=all
set backspace=indent,eol,start
set history=10000
set nrformats-=octal
set display=lastline
set nojoinspaces nostartofline
set showcmd
set wildmenu
set ttimeout ttimeoutlen=10
set complete-=i
set sidescroll=1
set mouse=a
set laststatus=2

# --- indentation -------------------------------------------------------------------------------------------
set tabstop=4 shiftwidth=4 softtabstop=4 expandtab shiftround
set autoindent smartindent
set nowrap linebreak breakindent

# --- search ------------------------------------------------------------------------------------------------
# no smartcase: searching a getter/setter by the field name must also match in mixed case
set hlsearch incsearch ignorecase nosmartcase
set grepprg=rg\ --vimgrep grepformat=%f:%l:%c:%m

# --- look --------------------------------------------------------------------------------------------------
set number relativenumber numberwidth=2 signcolumn=yes
set cursorline
set scrolloff=10 sidescrolloff=2
set noshowmode noruler
set shortmess+=WIcC
set splitright splitbelow splitkeep=screen
set winminwidth=5
set virtualedit=block
set smoothscroll
set conceallevel=2
set list listchars=tab:»\ ,trail:·,nbsp:␣,extends:…,precedes:…
set fillchars=fold:\ ,foldsep:\ ,eob:\ ,vert:│,diff:╱
set foldmethod=indent foldlevel=99
set formatoptions=jcroqlnt
set background=dark
set pumheight=10
if exists('+pumborder')
    set pumborder=round
endif
set wildmode=longest:full,full wildoptions=pum,fuzzy
set diffopt+=vertical,closeoff
if &diffopt =~# 'internal'
    # only with the built-in diff library (the Vim that ships with macOS is built without it)
    set diffopt+=indent-heuristic,algorithm:histogram
endif

# --- timing ------------------------------------------------------------------------------------------------
set timeoutlen=300 updatetime=200

# --- misc --------------------------------------------------------------------------------------------------
set spelllang=en
set sessionoptions=buffers,curdir,tabpages,winsize,help,globals,skiprtp,folds
set path+=**
g:markdown_recommended_style = 0
g:vim_json_conceal = 0

# system clipboard as the default register (not over ssh, where there is none)
if empty($SSH_CONNECTION) && has('clipboard')
    if has('unnamedplus')
        set clipboard=unnamedplus
    else
        set clipboard=unnamed
    endif
endif

# Ukrainian in insert mode and in search with CTRL-^, English by default. Needs a Vim built with +keymap
# (Homebrew's vim has it, the one that ships with macOS does not).
if has('keymap')
    set keymap=ukrainian-custom
endif
set iminsert=0 imsearch=0

# --- terminal: what Vim does not find out by itself ---------------------------------------------------------
if !has('gui_running')
    if has('termguicolors')
        set termguicolors
    endif
    if has('mouse_sgr')
        # the default (xterm) stops at column 223
        set ttymouse=sgr
    endif

    # Cursor shape: bar in insert mode, underline in replace mode, block otherwise. The even numbers are the
    # shapes that do not blink, as the cursor of Neovim does not.
    &t_SI = "\e[6 q"
    &t_SR = "\e[4 q"
    &t_EI = "\e[2 q"
    # kitty's code for "show the cursor" also says "blink" (cnorm in its terminfo). Vim sends that code after
    # every redraw, and the shape only when the mode changes: without tmux in between, the cursor would blink
    # in kitty whatever its shape.
    &t_ve = substitute(&t_ve, "\\V\e[?12h", '', '')

    # Underline styles. Under tmux Vim takes them from terminfo, where `Cs` is "set cursor colour" and `ds` is
    # "disable status line": every undercurl would send one of those instead.
    &t_Cs = "\e[4:3m"
    &t_Ce = "\e[4:0m"
    &t_Us = "\e[4:2m"
    &t_ds = "\e[4:4m"
    &t_Ds = "\e[4:5m"
    &t_AU = "\e[58:5:%dm"
    &t_8u = "\e[58:2::%lu:%lu:%lum"

    # Focus events (FocusLost saves, FocusGained re-reads changed files). Vim only knows them for xterm.
    if empty(&t_fe)
        &t_fe = "\e[?1004h"
        &t_fd = "\e[?1004l"
        execute "set <FocusGained>=\e[I"
        execute "set <FocusLost>=\e[O"
    endif

    # Alt+letter. Without a keyboard protocol (tmux with extended-keys off) the terminal sends Esc + letter and a
    # <M-x> mapping never fires; this tells Vim that the pair is one key. Lower case only: Esc O starts the
    # codes of the arrow and function keys.
    for code in range(char2nr('a'), char2nr('z'))
        execute $"set <M-{nr2char(code)}>=\e{nr2char(code)}"
    endfor
endif

# --- diff mode: plain and fast ------------------------------------------------------------------------------
if &diff
    set nocursorline
endif