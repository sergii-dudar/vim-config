vim9script
# Buffer helpers.
#
# • Delete — delete the current buffer and keep the window layout (Snacks.bufdelete)
# • DeleteOthers — delete every other listed buffer
# • OpenScratchSplit — show lines in a scratch split below, `q` closes it and returns to the previous window
# • RetireInactive — delete listed buffers that were not shown for a long time (nvim-early-retirement)
# • SelectedText — the text of the last (or active) visual selection as lines

import autoload 'utils/notify.vim'

const retirement_age_minutes = 30
const retirement_minimum_buffers = 10

# Buffer to show instead of {bufnr} in a window: the alternate one if it is listed, else the previous listed one.
def Replacement(bufnr: number): number
    const alternate = bufnr('#')
    if alternate > 0 && alternate != bufnr && buflisted(alternate)
        return alternate
    endif
    var listed = getbufinfo({buflisted: 1})->filter((_, buf) => buf.bufnr != bufnr)
    if empty(listed)
        return -1
    endif
    # the most recently used one
    return listed->sort((a, b) => b.lastused - a.lastused)[0].bufnr
enddef

export def Delete(force: bool = false)
    const bufnr = bufnr()
    if !force && getbufvar(bufnr, '&modified')
        const choice = confirm($'Save changes to {bufname(bufnr)->fnamemodify(":t")}?', "&Yes\n&No\n&Cancel", 3)
        if choice == 1
            silent write
        elseif choice != 2
            return
        endif
    endif
    for winid in win_findbuf(bufnr)
        const replacement = Replacement(bufnr)
        win_execute(winid, replacement > 0 ? $'buffer {replacement}' : 'enew')
    endfor
    if bufexists(bufnr)
        execute 'silent! bdelete!' bufnr
    endif
enddef

export def DeleteOthers()
    const current = bufnr()
    var count = 0
    for buf in getbufinfo({buflisted: 1})
        if buf.bufnr != current && !buf.changed
            execute 'silent! bdelete' buf.bufnr
            count += 1
        endif
    endfor
    notify.Info($'Deleted {count} buffer(s)')
enddef

# Options: filetype (default ''), max_height (default: half of the screen), name (buffer name).
export def OpenScratchSplit(lines: list<string>, opts: dict<any> = {}): number
    const previous_window = win_getid()
    const height = min([max([len(lines), 3]), get(opts, 'max_height', &lines / 2)])
    execute $'botright :{height}new'
    setlocal buftype=nofile bufhidden=wipe noswapfile nobuflisted
    setline(1, lines)
    if opts->has_key('name')
        silent! execute 'file' fnameescape($'{opts.name}#{bufnr()}')
    endif
    if !empty(get(opts, 'filetype', ''))
        # highlighting only: 'syntax' does not fire FileType (no language server, no file template)
        &l:syntax = opts.filetype
    endif
    setlocal nomodified
    b:scratch_previous_window = previous_window
    nnoremap <buffer> <nowait> <silent> q <ScriptCmd>CloseScratch()<CR>
    return bufnr()
enddef

# Close the scratch window of the current buffer and go back to the window it was opened from (its `q`).
export def CloseScratch()
    const previous_window = get(b:, 'scratch_previous_window', 0)
    close
    if previous_window > 0
        win_gotoid(previous_window)
    endif
enddef

export def RetireInactive()
    const listed = getbufinfo({buflisted: 1})
    if len(listed) < retirement_minimum_buffers
        return
    endif
    const now = localtime()
    const alternate = bufnr('#')
    for buf in listed
        const inactive = now - buf.lastused > retirement_age_minutes * 60
        if inactive && empty(buf.windows) && !buf.changed && buf.bufnr != alternate
                && getbufvar(buf.bufnr, '&buftype') == ''
            execute 'silent! bdelete' buf.bufnr
        endif
    endfor
enddef

# The selection as lines: the active one in visual mode, the last one ('< '>) otherwise.
export def SelectedText(): list<string>
    const active = mode() =~# "^[vV\<C-v>]"
    const kind = active ? mode() : (empty(visualmode()) ? 'V' : visualmode())
    return getregion(getpos(active ? 'v' : "'<"), getpos(active ? '.' : "'>"), {type: kind})
enddef