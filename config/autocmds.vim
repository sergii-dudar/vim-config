vim9script
# Autocommands and user commands: lua/config/autocmds.lua of the Neovim config plus the LazyVim defaults.

import autoload 'utils/notify.vim'
import autoload 'utils/session.vim'
import autoload 'utils/project.vim'
import autoload 'utils/buffer.vim'
import autoload 'utils/diff.vim'
import autoload 'utils/terminal.vim'

const bigfile_bytes = 1536 * 1024
const retire_check_ms = 60 * 1000

var reading_stdin = false

# Save a modified file buffer when it is left or Vim loses the focus. Normal file buffers only: a special buffer
# with its own write handler (the <leader>Cd selection diff, whose :w writes back into the source) is written by
# hand, not by leaving it.
#
# The write happens inside an autocommand, where Vim runs no other autocommands: nothing is formatted (as in
# the Neovim config), but nobody hears that the file was written either. The language server has to: jdtls
# compiles a file when it is told of the save, and a test that runs next would use the class of before. So the
# event of a finished write is raised by hand.
def AutoSave()
    if !&modified || &buftype != '' || empty(expand('%'))
        return
    endif
    silent! write
    # `silent!` drops the error of a failed write (read-only file, no permission). Still modified afterwards
    # means it was not saved: say so once per buffer instead of losing it quietly.
    if !&modified
        b:autosave_failed = false
        doautocmd <nomodeline> BufWritePost
    elseif !get(b:, 'autosave_failed', false)
        b:autosave_failed = true
        notify.Warn('Auto-save failed, buffer is still modified: ' .. expand('%:~:.'))
    endif
enddef

# Indent guides without a plugin: 'listchars' draws a bar at every indent level of the leading spaces.
def IndentGuides()
    if &buftype != '' || !&list
        return
    endif
    const width = shiftwidth()
    &l:listchars = &g:listchars .. ',leadmultispace:│' .. repeat(' ', max([width - 1, 0]))
enddef

# A big file: no syntax highlighting, no folds, no undo file (Snacks.bigfile in the Neovim config).
def BigFilePre()
    const size = getfsize(expand('<afile>:p'))
    if size > bigfile_bytes || size == -2
        b:bigfile = true
        setlocal noundofile noswapfile nofoldenable foldmethod=manual
    endif
enddef

def BigFilePost()
    if get(b:, 'bigfile', false)
        setlocal syntax=OFF
        notify.Warn($'Big file ({getfsize(expand("%:p")) / 1024 / 1024} MB): syntax highlighting is off')
    endif
enddef

# Keys of a terminal in a window (not of the popups fzf and lazygit run in: this event does not fire for them).
def TerminalWindowSetup()
    setlocal nonumber norelativenumber signcolumn=no
    tnoremap <buffer> <silent> <Esc><Esc> <C-\><C-n>
    tnoremap <buffer> <silent> <C-/> <ScriptCmd>terminal.Toggle()<CR>
    tnoremap <buffer> <silent> <C-_> <ScriptCmd>terminal.Toggle()<CR>
    tnoremap <buffer> <silent> <C-h> <C-w>h
    tnoremap <buffer> <silent> <C-j> <C-w>j
    tnoremap <buffer> <silent> <C-k> <C-w>k
    tnoremap <buffer> <silent> <C-l> <C-w>l
    # in Terminal-Normal mode `q` closes the terminal
    nnoremap <buffer> <silent> <nowait> q <Cmd>bdelete!<CR>
enddef

# Start in a project folder without a file argument: restore the session of the folder and open the file tree.
def OnStart()
    if reading_stdin || &diff
        return
    endif
    if project.IsMultifileProject()
        session.Track()
        session.Load()
    endif
    if exists('*g:OpenTreeOnStart')
        g:OpenTreeOnStart()
    endif
enddef

augroup UserConfig
    autocmd!

    # files changed outside Vim are read again when Vim gets the focus back
    autocmd FocusGained * if getcmdwintype() == '' | silent! checktime | endif

    # equal window sizes after the terminal was resized
    autocmd VimResized * {
        const tab = tabpagenr()
        tabdo wincmd =
        execute 'tabnext' tab
    }

    # back to the last cursor position of a file
    autocmd BufReadPost * {
        if expand('%:t') !~# '^\%(COMMIT_EDITMSG\|git-rebase-todo\)$' && line("'\"") >= 1 && line("'\"") <= line('$')
            execute "normal! g`\""
        endif
    }

    # `q` closes these windows
    autocmd FileType help,qf,man,git,fugitive,fugitiveblame,startuptime {
        setlocal nobuflisted
        nnoremap <buffer> <silent> <nowait> q <Cmd>close<CR>
    }

    autocmd FileType text,plaintex,typst,gitcommit,markdown setlocal wrap spell
    autocmd FileType json,jsonc,json5 setlocal conceallevel=0

    # create missing directories when a file is saved
    autocmd BufWritePre * {
        const dir = expand('<afile>:p:h')
        if expand('<afile>') !~# '^\w\+:[\\/][\\/]' && !isdirectory(dir)
            mkdir(dir, 'p')
        endif
    }

    autocmd FocusLost,BufLeave * AutoSave()

    # a command filled the quickfix / location list (:grep, :make, ...): show it
    autocmd QuickFixCmdPost [^l]* ++nested botright cwindow
    autocmd QuickFixCmdPost l* ++nested lwindow

    autocmd TerminalWinOpen * TerminalWindowSetup()

    autocmd BufWinEnter * IndentGuides()
    autocmd OptionSet shiftwidth,tabstop,list IndentGuides()

    autocmd BufReadPre * BigFilePre()
    autocmd BufReadPost * BigFilePost()

    autocmd StdinReadPre * reading_stdin = true
    # nested: the session is sourced inside this autocommand, and without it the BufRead / FileType
    # autocommands of the restored buffers do not fire (no file type, no syntax)
    autocmd VimEnter * ++nested OnStart()
    autocmd VimLeavePre * session.SaveOnExit()
augroup END

# Buffers that were not shown for a long time are closed (nvim-early-retirement); checked once a minute.
timer_start(retire_check_ms, (_) => buffer.RetireInactive(), {repeat: -1})

# --- commands -----------------------------------------------------------------------------------------------
command! Notifications buffer.OpenScratchSplit(notify.History(), {name: 'notifications'})

# Same as <leader>Cd: without a range the whole buffer, with a range (:'<,'>DiffClipboard) only those lines.
command! -range DiffClipboard {
    if <range> > 0
        diff.SelectionWithClipboard(<line1>, <line2>)
    else
        diff.WithClipboard()
    endif
}

# Files that must keep their exact bytes: no end-of-line added or removed when writing.
command! EnableBinary {
    setlocal binary noeol
    set nofixeol
    update
}
command! DisableBinary {
    setlocal nobinary eol
    set fixeol
    update
}