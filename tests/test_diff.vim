vim9script
# autoload/utils/diff.vim: diff with pasted content, write-back of a selection.

import autoload 'utils/diff.vim'

def Source(): number
    silent! tabonly!
    enew!
    setline(1, ['one', 'two', 'three', 'four', 'five', 'six'])
    return bufnr()
enddef

def SetLines(buf: number, lines: list<string>)
    deletebufline(buf, 1, '$')
    setbufline(buf, 1, lines)
enddef

def Write(buf: number)
    win_execute(bufwinid(buf), 'write')
enddef

def Test()
    # --- whole buffer against the clipboard side
    var source = Source()
    const clipboard_buf = diff.WithClipboard()
    g:Equal('a new tab with two windows', [2, 2], [tabpagenr('$'), winnr('$')])
    g:Equal('the cursor is in the empty paste side', clipboard_buf, bufnr())
    g:Check('both windows are in diff mode', &diff && getwinvar(winnr('#'), '&diff'))
    g:Equal('paste side is a scratch buffer', 'nofile', &buftype)
    execute "normal q"
    g:Equal('q closes the tab', 1, tabpagenr('$'))
    g:Check('the source window is out of diff mode', !&diff)

    # --- a line range: the left side is a copy that writes back
    source = Source()
    var [selection_buf, paste_buf] = diff.SelectionWithClipboard(2, 4)
    g:Equal('selection side holds the lines', ['two', 'three', 'four'], getbufline(selection_buf, 1, '$'))
    g:Equal('selection side writes through a handler', 'acwrite', getbufvar(selection_buf, '&buftype'))
    g:Equal('cursor in the paste side', paste_buf, bufnr())

    SetLines(selection_buf, ['TWO', 'three', 'extra', 'four'])
    Write(selection_buf)
    g:Equal('write back: changed and added lines', ['one', 'TWO', 'three', 'extra', 'four', 'five', 'six'],
        getbufline(source, 1, '$'))
    g:Check('selection side is saved', !getbufvar(selection_buf, '&modified'))
    g:Check('the source file itself is not written', getbufvar(source, '&modified'))

    # an edit above the range moves it
    appendbufline(source, 0, ['zero'])
    SetLines(selection_buf, ['2', '3'])
    Write(selection_buf)
    g:Equal('range follows edits above it', ['zero', 'one', '2', '3', 'five', 'six'], getbufline(source, 1, '$'))

    # emptied selection: the lines go, a later write puts lines back at the same place
    SetLines(selection_buf, [''])
    Write(selection_buf)
    g:Equal('empty selection removes the lines', ['zero', 'one', 'five', 'six'], getbufline(source, 1, '$'))
    SetLines(selection_buf, ['back'])
    Write(selection_buf)
    g:Equal('lines come back at the same place', ['zero', 'one', 'back', 'five', 'six'], getbufline(source, 1, '$'))

    setbufvar(selection_buf, '&modified', false)
    win_gotoid(bufwinid(selection_buf))
    execute "normal q"
    g:Equal('q closes the selection diff', 1, tabpagenr('$'))

    # --- a selection at the end of the buffer
    source = Source()
    [selection_buf, paste_buf] = diff.SelectionWithClipboard(5, 6)
    SetLines(selection_buf, [''])
    Write(selection_buf)
    g:Equal('emptied at the end', ['one', 'two', 'three', 'four'], getbufline(source, 1, '$'))
    SetLines(selection_buf, ['end'])
    Write(selection_buf)
    g:Equal('appended again at the end', ['one', 'two', 'three', 'four', 'end'], getbufline(source, 1, '$'))
    setbufvar(selection_buf, '&modified', false)
    silent! tabonly!

    # --- the command form
    source = Source()
    :2,3DiffClipboard
    g:Equal(':{range}DiffClipboard', ['two', 'three'], getbufline(winbufnr(1), 1, '$'))
enddef

g:RunTest(Test)