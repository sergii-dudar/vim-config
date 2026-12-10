vim9script
# Diff utilities (lua/utils/diff-util.lua in the Neovim config).
#
# • DiffFiles — open two files side by side in diff mode in a new tab
# • WithClipboard — current buffer against pasted content (<leader>Cd, :DiffClipboard)
# • SelectionWithClipboard — selected lines against pasted content (visual <leader>Cd, :'<,'>DiffClipboard)
#
# Paste diffs open in a new tab: the left side is the buffer (or the selected lines), the right side is an empty
# scratch buffer with the cursor in it: copy the other content anywhere and paste it there, the diff follows.
# `q` in a scratch side closes the tab. The selection side is a copy of the lines: `:w` there writes them back
# into the source buffer (the source file itself is not saved), without `:w` it is a plain compare.

import autoload 'utils/notify.vim'

const mark_type = 'diff_selection_mark'
const first_paste_delay_ms = 80

# State of the selection diffs by the number of the selection scratch buffer:
# {source, first_id, last_id, detached}
var selections: dict<dict<any>> = {}
var next_mark_id = 1

export def DiffFiles(file1: string, file2: string)
    execute 'tabnew' fnameescape(file1)
    diffthis
    execute 'vsplit' fnameescape(file2)
    diffthis
enddef

# Turn the new, empty buffer of the current window into a scratch buffer that is wiped together with its window.
# {filetype} is used for highlighting only ('syntax', so that no FileType autocommand runs: no language server,
# no file template).
def MakeScratch(name: string, lines: list<string>, buftype: string, filetype: string): number
    const buf = bufnr()
    &l:buftype = buftype
    setlocal bufhidden=wipe noswapfile
    setline(1, lines)
    silent! execute 'file' fnameescape($'{name}#{buf}')
    if !empty(filetype)
        &l:syntax = filetype
    endif
    setlocal nomodified
    return buf
enddef

# Close the diff tab of a scratch buffer. A selection side with changes that were not written back asks first.
def CloseDiffTab(selection_buf: number = 0)
    if selection_buf > 0 && bufexists(selection_buf) && getbufvar(selection_buf, '&modified')
        const choice = confirm('Write the changed selection back to the source buffer?', "&Yes\n&No\n&Cancel", 3)
        if choice == 1
            WriteSelectionBack(selection_buf)
        elseif choice != 2
            return
        endif
        if bufexists(selection_buf)
            setbufvar(selection_buf, '&modified', false)
        endif
    endif
    if tabpagenr('$') > 1
        tabclose
    else
        diffoff!
    endif
enddef

def MapClose(selection_buf: number = 0)
    execute $'nnoremap <buffer> <nowait> <silent> q <ScriptCmd>CloseDiffTab({selection_buf})<CR>'
enddef

# Remove the blank line that the first paste into the empty scratch buffer leaves behind: `p` puts the text below
# the initial empty line, `P` (and a terminal paste ending in a newline) above it, and that line would show up as
# a diff hunk of its own. Only the first change counts. It is handled once the buffer has been quiet for a
# moment, because a large terminal paste arrives in several chunks; typed text (insert mode) is left alone.
def DropFirstPasteBlankLine(buf: number)
    var done = false
    var timer = -1
    var listener = -1
    listener = listener_add((_, _, _, _, _) => {
        if done
            return
        endif
        if timer != -1
            timer_stop(timer)
        endif
        timer = timer_start(first_paste_delay_ms, (_) => {
            if done || !bufloaded(buf)
                return
            endif
            done = true
            listener_remove(listener)
            const lines = getbufline(buf, 1, '$')
            if mode() =~# '^i' || len(lines) < 2
                return
            endif
            if empty(lines[0])
                deletebufline(buf, 1)
            elseif empty(lines[-1])
                deletebufline(buf, len(lines))
            endif
            if bufwinid(buf) > 0
                win_execute(bufwinid(buf), 'diffupdate')
            endif
        })
    }, buf)
enddef

# Open the empty paste scratch buffer in a vertical split right of the current window and diff both windows.
# It is deliberately not pre-filled from the clipboard: the content to compare is copied after the diff is open.
def OpenClipboardSide(filetype: string): number
    # :diffthis switches 'wrap' off; long lines are easier to compare wrapped (:diffoff restores the old value)
    diffthis
    setlocal wrap
    rightbelow vnew
    const buf = MakeScratch('clipboard://diff', [''], 'nofile', filetype)
    diffthis
    setlocal wrap
    DropFirstPasteBlankLine(buf)
    return buf
enddef

# The left side is the real buffer (editable, `do` / `dp` work), the right side an empty scratch buffer to paste
# into. Returns the number of the scratch buffer.
export def WithClipboard(): number
    const filetype = &filetype
    tab split
    const source_window = win_getid()
    const source_wrap = &l:wrap
    const clipboard_buf = OpenClipboardSide(filetype)
    MapClose()
    # closing only the clipboard side (:q) must not leave the buffer window in diff mode
    execute $'autocmd BufWipeout <buffer={clipboard_buf}> ++once timer_start(0, (_) => RestoreSource({source_window}, {source_wrap}))'
    return clipboard_buf
enddef

def RestoreSource(window: number, wrap: bool)
    if win_id2tabwin(window)[0] > 0
        # :diffoff keeps a 'wrap' that was changed during the diff
        win_execute(window, $'diffoff | setlocal {wrap ? "wrap" : "nowrap"}')
    endif
enddef

# Line of the mark {id} in the source buffer, 0 when it is gone. `both`: the id and the type must match, the
# default is either of them.
def MarkLine(source: number, id: number): number
    const found = prop_find({bufnr: source, id: id, type: mark_type, both: true, lnum: 1, col: 1}, 'f')
    return get(found, 'lnum', 0)
enddef

def SetMark(source: number, id: number, lnum: number)
    prop_remove({bufnr: source, id: id, type: mark_type, both: true, all: true})
    prop_add(lnum, 1, {bufnr: source, id: id, type: mark_type})
enddef

# Write the lines of a selection scratch buffer back over the lines they were copied from. The range is tracked
# with two text properties (first and last line), so edits elsewhere in the source buffer move it.
# A selection that was written back empty has no line left in the source: both marks then sit on the line the
# next write inserts before (`detached` = 'before'), or after when the selection was at the end ('after').
def WriteSelectionBack(selection_buf: number): bool
    final state = selections[selection_buf]
    const source: number = state.source
    if !bufloaded(source)
        notify.Error('Source buffer is gone, nothing to write back to')
        return false
    endif
    if !getbufvar(source, '&modifiable')
        notify.Error('Source buffer is not modifiable')
        return false
    endif
    const first = MarkLine(source, state.first_id)
    const last = MarkLine(source, state.last_id)
    if first == 0 || last == 0
        notify.Error('Lost the position of the selection in the source buffer')
        return false
    endif

    var lines = getbufline(selection_buf, 1, '$')
    if lines == ['']
        lines = []
    endif

    var start = first
    if state.detached == 'before'
        appendbufline(source, first - 1, lines)
    elseif state.detached == 'after'
        appendbufline(source, first, lines)
        start = first + 1
    else
        const stop = max([last, first])
        appendbufline(source, stop, lines)
        deletebufline(source, first, stop)
    endif

    const line_count = getbufinfo(source)[0].linecount
    if empty(lines)
        # nothing left: wait on the line that follows, or on the last line when there is none
        if state.detached == ''
            state.detached = start <= line_count ? 'before' : 'after'
        endif
        const anchor = min([start, line_count])
        SetMark(source, state.first_id, anchor)
        SetMark(source, state.last_id, anchor)
    else
        state.detached = ''
        SetMark(source, state.first_id, start)
        SetMark(source, state.last_id, start + len(lines) - 1)
    endif
    setbufvar(selection_buf, '&modified', false)
    notify.Info($'Wrote {len(lines)} line(s) back to {bufname(source)->fnamemodify(":t")} (buffer not saved)')
    return true
enddef

def ForgetSelection(selection_buf: number)
    if !selections->has_key(selection_buf)
        return
    endif
    const state = selections->remove(selection_buf)
    if bufexists(state.source)
        prop_remove({bufnr: state.source, id: state.first_id, type: mark_type, both: true, all: true})
        prop_remove({bufnr: state.source, id: state.last_id, type: mark_type, both: true, all: true})
    endif
enddef

# Diff a line range of the current buffer against pasted content in a new tab. Without arguments the range is the
# visual selection (a charwise selection is widened to whole lines). The left side is a copy of the lines; `:w`
# there writes it back over the original lines of the source buffer.
# Returns [selection buffer, clipboard buffer], [0, 0] when nothing was opened.
export def SelectionWithClipboard(line1: number = 0, line2: number = 0): list<number>
    var [first, last] = [line1, line2]
    if first == 0 || last == 0
        if mode() =~# "^[vV\<C-v>]"
            [first, last] = [line('v'), line('.')]
            execute "normal! \<Esc>"
        else
            [first, last] = [line("'<"), line("'>")]
        endif
    endif
    if first > last
        [first, last] = [last, first]
    endif
    const source = bufnr()
    const filetype = &filetype
    const lines = getline(first, last)
    if empty(lines) || first == 0
        notify.Warn('No lines selected to diff')
        return [0, 0]
    endif

    if empty(prop_type_get(mark_type, {bufnr: source}))
        prop_type_add(mark_type, {bufnr: source})
    endif
    const first_id = next_mark_id
    const last_id = next_mark_id + 1
    next_mark_id += 2
    SetMark(source, first_id, first)
    SetMark(source, last_id, last)

    const source_name = expand('%:t')
    tabnew
    const name = $'selection://{empty(source_name) ? "[No Name]" : source_name}:{first}-{last}'
    const selection_buf = MakeScratch(name, lines, 'acwrite', filetype)
    selections[selection_buf] = {source: source, first_id: first_id, last_id: last_id, detached: ''}
    execute $'autocmd BufWriteCmd <buffer={selection_buf}> WriteSelectionBack({selection_buf})'
    execute $'autocmd BufWipeout <buffer={selection_buf}> ++once ForgetSelection({selection_buf})'
    MapClose(selection_buf)

    const clipboard_buf = OpenClipboardSide(filetype)
    MapClose(selection_buf)
    return [selection_buf, clipboard_buf]
enddef