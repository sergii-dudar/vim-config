vim9script
# autoload/modules/preview.vim: the page of a Markdown buffer and when it gets the text. The plugin previm is the
# installed one; the browser is a command of the same name, first in $PATH, that notes what it is asked for.

import autoload 'modules/preview.vim'
import autoload 'modules/runner.vim'
import autoload 'utils/notify.vim'

const opened_log = $TEST_TMP .. '/opened'

# Stand-ins for the commands that start a browser: each notes its arguments, one in a line, and then stays for
# a while, as a browser does.
def FakeBrowser()
    const dir = $TEST_TMP .. '/bin'
    mkdir(dir, 'p')
    for name in ['open', 'brave', 'brave-browser', 'xdg-open']
        writefile(['#!/bin/sh', $'printf ''%s\n'' "$@" >> {opened_log}', 'sleep 3'], $'{dir}/{name}')
        setfperm($'{dir}/{name}', 'rwxr-xr-x')
    endfor
    $PATH = $'{dir}:{$PATH}'
enddef

# what the browser was asked for
def Asked(): list<string>
    return filereadable(opened_log) ? readfile(opened_log) : []
enddef

# the pages among it
def Opened(): list<string>
    return Asked()->filter((_, argument) => argument =~# '/index\.html$')
enddef

# What the page {page} would take over now: the line the plugin wrote for {what} ('Content', 'LastModified',
# 'FileType', 'Options').
def Handed(page: string, what: string): string
    const lines = readfile(fnamemodify(page, ':h') .. '/js/previm-function.js')
    return lines[lines->index($'function get{what}() {{') + 1]
enddef

# The text of the current buffer becomes {text}, as if it was typed.
def Type(text: string)
    setline(1, text)
    doautocmd <nomodeline> TextChanged
enddef

def TestPreview()
    g:Check('Markdown is shown', preview.Shows('markdown'))
    g:Check('a program is not', !preview.Shows('java') && !preview.Shows('sh') && !preview.Shows(''))
    g:Check('nor AsciiDoc: its page of the plugin stays empty', !preview.Shows('asciidoc'))

    FakeBrowser()
    writefile(['# Title', '', 'first text'], 'notes.md')
    edit notes.md
    const begin = reltime()
    runner.RunCurrent()
    g:Check('the browser does not hold Vim', reltimefloat(reltime(begin)) < 1.0)
    g:Check('<leader>rr asks the browser for a page', g:WaitFor(() => len(Opened()) == 1, 3000))
    if has('mac') && isdirectory('/Applications/Brave Browser.app')
        g:Equal('Brave, by its name with a space', ['-a', 'Brave Browser'], Asked()[0 : 1])
    endif
    const page = Opened()[0]
    g:Check('the page is a file of the plugin', page =~# '/previm/preview/\x\+-\d\+/index\.html$' && filereadable(page))
    g:Check('with its script', filereadable(fnamemodify(page, ':h') .. '/js/previm.js'))
    g:Check('it has the text of the buffer', Handed(page, 'Content') =~# '# Title\\n\\nfirst text')
    g:Equal('and its file type', 'return "markdown";', Handed(page, 'FileType'))
    g:Check('no diagram goes to plantuml.com', Handed(page, 'Options') =~# '"imagePrefix":"data:,"')
    g:Equal('no output window', 1, winnr('$'))
    g:Check('a message says so', notify.History()->join("\n") =~# 'Preview of notes\.md')
    g:Check('the plugin has no events and commands of its own', !exists('#Previm') && exists(':PrevimOpen') == 0)

    # only a changed text is handed over
    const untouched = Handed(page, 'LastModified')
    normal! G
    doautocmd <nomodeline> CursorHold
    doautocmd <nomodeline> BufWritePost
    doautocmd <nomodeline> BufEnter
    sleep 1300m
    g:Equal('no hand-over without a change', untouched, Handed(page, 'LastModified'))

    # a change arrives when the typing pauses
    Type('# Changed')
    g:Check('not at once', Handed(page, 'Content') !~# 'Changed')
    Type('# Changed twice')
    g:Check('a change is handed over', g:WaitFor(() => Handed(page, 'Content') =~# '# Changed twice', 3000))

    # the page tells texts apart by a time stamp with seconds: never two hand-overs in one second
    for round in range(3)
        const before = Handed(page, 'LastModified')
        Type($'# Hasty {round}')
        g:Check($'the next change arrives ({round})', g:WaitFor(() => Handed(page, 'Content') =~# $'# Hasty {round}', 3000))
        g:Check($'with a time stamp of its own ({round})', Handed(page, 'LastModified') !=# before)
    endfor

    # the same for a page that is opened again
    const before = Handed(page, 'LastModified')
    Type('# Again')
    runner.RunCurrent()
    g:Check('the browser is asked again', g:WaitFor(() => len(Opened()) == 2, 3000))
    g:Equal('for the same page', page, Opened()[1])
    g:Check('which has the text', Handed(page, 'Content') =~# '# Again')
    g:Check('with a time stamp of its own', Handed(page, 'LastModified') !=# before)

    # the buffer is in a window, but not the current one
    Type('# From another window')
    new
    g:Check('handed over from another window', g:WaitFor(() => Handed(page, 'Content') =~# '# From another window', 3000))
    g:Check('which stays the current one', empty(bufname()))
    close

    # the buffer is in no window: the text arrives when it is entered again
    Type('# Hidden')
    const notes = bufnr()
    enew
    sleep 1500m
    g:Check('a hidden buffer is not handed over', Handed(page, 'Content') !~# '# Hidden')
    execute 'buffer' notes
    g:Check('it is when the buffer is entered again', g:WaitFor(() => Handed(page, 'Content') =~# '# Hidden', 3000))

    # every file has a page of its own
    writefile(['# Other'], 'other.md')
    edit other.md
    runner.RunCurrent()
    g:Check('another file gets a page', g:WaitFor(() => len(Opened()) == 3, 3000))
    g:Check('of its own', Opened()[2] !=# page && Handed(Opened()[2], 'Content') =~# '# Other')
    g:Check('the first page keeps its text', Handed(page, 'Content') =~# '# Hidden')

    # a file type without a page is still a matter of the runner
    writefile(['= Title'], 'notes.adoc')
    edit notes.adoc
    runner.RunCurrent()
    g:Check('no page for it', notify.History()->join("\n") =~# 'No runner for file type "asciidoc"' && len(Opened()) == 3)

    # a buffer that is gone takes its timer with it
    execute 'buffer' bufnr('other.md')
    Type('# Gone')
    v:errmsg = ''
    bwipeout!
    sleep 600m
    g:Equal('no error after the buffer was wiped', '', v:errmsg)
enddef

g:RunTest(TestPreview)