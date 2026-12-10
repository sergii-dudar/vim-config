vim9script
# Sessions per working directory, the role persistence.nvim has in the Neovim config: saved when Vim exits,
# restored when Vim starts without a file argument in a project folder (config/autocmds.vim).
#
# • File — session file of a directory (default: the working directory)
# • Save — write the session; special windows (file tree, terminals, ...) are closed first
# • Load — restore the session of the working directory
# • LoadLast — restore the most recently written session, whatever its directory
# • Stop — do not save a session when this Vim exits
# • SaveOnExit — the VimLeavePre handler
# • Track — mark this Vim as the one that owns the session of its directory

import autoload 'utils/notify.vim'

const session_dir = g:vim_state_dir .. '/sessions'

# Only a Vim that restored (or was started for) the project session writes it back: `vim pom.xml` or a commit
# message editor in the same folder must not replace the project's session with a one-file session.
var tracking = false

export def File(dir: string = ''): string
    const cwd = empty(dir) ? getcwd() : dir
    # the naming of persistence.nvim: /Users/me/project -> %Users%me%project.vim
    const name = cwd->substitute('[\\/:]\+', '%', 'g')
    return $'{session_dir}/{name}.vim'
enddef

export def Track()
    tracking = true
enddef

export def Stop()
    tracking = false
    notify.Info('Session will not be saved on exit')
enddef

def IsFileBuffer(buf: dict<any>): bool
    const filetype = getbufvar(buf.bufnr, '&filetype')
    return getbufvar(buf.bufnr, '&buftype') == '' && !empty(buf.name)
        && ['gitcommit', 'gitrebase', 'jj']->index(filetype) < 0
enddef

# Close what a session cannot restore: file tree, terminals, quickfix, scratch and other special buffers.
# The help window stays ('sessionoptions' has "help").
def CloseSpecialBuffers()
    for buf in getbufinfo()
        const buftype = getbufvar(buf.bufnr, '&buftype')
        if buftype != '' && buftype != 'help'
            silent! execute 'bwipeout!' buf.bufnr
        endif
    endfor
enddef

export def Save()
    if !isdirectory(session_dir)
        mkdir(session_dir, 'p', 0o700)
    endif
    CloseSpecialBuffers()
    execute 'mksession!' fnameescape(File())
enddef

export def SaveOnExit()
    if !tracking
        return
    endif
    # an empty Vim (only special buffers left) must not replace the session with an empty one
    if getbufinfo({buflisted: 1})->indexof((_, buf) => IsFileBuffer(buf)) < 0
        return
    endif
    Save()
enddef

def Source(file: string): bool
    if !filereadable(file)
        return false
    endif
    execute 'silent! source' fnameescape(file)
    tracking = true
    return true
enddef

export def Load(): bool
    return Source(File())
enddef

export def LoadLast()
    const files = glob(session_dir .. '/*.vim', false, true)
        ->sort((a, b) => getftime(b) - getftime(a))
    if empty(files) || !Source(files[0])
        notify.Warn('No session to restore')
    endif
enddef