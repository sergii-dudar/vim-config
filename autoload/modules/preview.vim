vim9script
# The text of a buffer as a page in the browser, kept up to date while it is edited: what live-preview.nvim does
# in the Neovim config (there with a server, and for AsciiDoc, HTML and SVG too). It is started like a run,
# with <leader>rr in a Markdown buffer (autoload/modules/runner.vim).
#
# The page is the one of the plugin previm: the browser renders the text itself, from files the plugin writes
# next to its own, and asks once a second whether Vim has written a newer text there. No server and no process:
# nothing to stop, and the files are removed when Vim ends.
#
# The plugin can hand the text over itself, on every save or ("realtime") on every rest of the cursor. Its
# events stay off (g:loaded_previm) and the text is handed over here, for two reasons, both measured:
#   • a hand-over costs Vim 22 ms for a text of 60 lines and 150 ms for one of 4000 (every line is searched for
#     links): too much for every rest of the cursor, text changed or not
#   • the page knows a newer text by a time stamp that counts seconds: of two hand-overs in one second it can
#     miss the later one, and then keeps the older text
# So the page gets the text after a change, once the typing pauses, and never twice in one second.
#
# • Shows — a buffer of this file type can be shown
# • Open — open the page of the current buffer in the browser

import autoload 'utils/notify.vim'

# AsciiDoc is not among them, although the plugin has a renderer for it: its page calls `new Asciidoctor()`, a
# name the library it ships (Asciidoctor.js 3.0.4) does not define, so such a page stays empty.
const file_types = ['markdown']
# how long the typing has paused when the page gets the text
const pause_ms = 300

# the plugin is loaded and set up
var loaded = false

export def Shows(filetype: string): bool
    return index(file_types, filetype) >= 0
enddef

# What starts the browser: Brave when it is installed, as in the Neovim config, else the browser of the system.
def Browser(): string
    if has('mac')
        return isdirectory('/Applications/Brave Browser.app') ? 'open -a "Brave Browser"' : 'open'
    endif
    return executable('brave') ? 'brave' : executable('brave-browser') ? 'brave-browser' : 'xdg-open'
enddef

# Load the plugin at the first preview: its page and its renderers, not its events and commands.
def Load()
    if loaded
        return
    endif
    loaded = true
    g:loaded_previm = 1
    # The plugin starts the command with system(), which waits for it: on Linux a browser that was not running
    # yet would hold Vim until it is closed. So the browser goes to the background. The plugin puts the page
    # behind the command, where sh knows it as $0.
    g:previm_open_cmd = $"sh -c '{Browser()} \"$0\" >/dev/null 2>&1 &'"
    # The page turns every `plantuml` block into an image of plantuml.com, with the text of the diagram in the
    # address. With this prefix the text stays on the machine and the block shows as a missing image; the
    # address of a PlantUML server of your own goes here.
    g:previm_plantuml_imageprefix = 'data:,'
    plug#load('previm')
enddef

# The page of {buf} has the text the buffer has now.
def HandedOver(buf: number)
    setbufvar(buf, 'preview_tick', getbufvar(buf, 'changedtick'))
    setbufvar(buf, 'preview_second', localtime())
enddef

# Give the page of {buf} the text of the buffer, unless it has it.
def HandOver(buf: number)
    if !bufexists(buf) || getbufvar(buf, 'changedtick') == getbufvar(buf, 'preview_tick', -1)
        return
    endif
    if localtime() <= getbufvar(buf, 'preview_second', 0)
        # the page could not tell this text from the one it has: in the next second
        setbufvar(buf, 'preview_timer', timer_start(100, (_) => HandOver(buf)))
        return
    endif
    # the plugin takes the text of the current buffer
    if buf == bufnr()
        previm#refresh()
    else
        const windows = win_findbuf(buf)
        if empty(windows)
            # in no window: handed over when the buffer is entered again
            return
        endif
        win_execute(windows[0], 'call previm#refresh()')
    endif
    HandedOver(buf)
enddef

# The text of the current buffer changed, or the buffer is entered again: its page gets the text once the typing
# pauses.
def Later()
    timer_stop(get(b:, 'preview_timer', 0))
    const buf = bufnr()
    b:preview_timer = timer_start(pause_ms, (_) => HandOver(buf))
enddef

export def Open()
    Load()
    # a page of this buffer that is open already takes a text only with a newer time stamp
    while localtime() <= get(b:, 'preview_second', 0)
        sleep 20m
    endwhile
    try
        previm#open(previm#make_preview_file_path('index.html'))
    catch /^Vim\%((\a\+)\)\=:E117:/
        notify.Error('The plugin previm is not installed: :PlugInstall')
        return
    endtry
    HandedOver(bufnr())
    augroup Preview
        autocmd! * <buffer>
        autocmd TextChanged,TextChangedI,TextChangedP,BufEnter <buffer> Later()
    augroup END
    notify.Info($'Preview of {empty(bufname()) ? "the buffer" : expand("%:t")} in the browser')
enddef