vim9script
# Java stack traces (lua/utils/java/java-trace.lua in the Neovim config): the frames of a trace become a
# quickfix list. A class of the project is looked up in its source directories; a class of a library is asked
# from jdtls, which serves its source as a jdt:// buffer.
#
# • Frames — the frames in a list of lines: [{class, method, file, lnum}]
# • ToQuickfix — the frames of the lines as a quickfix list
# • Buffer / Selection / Line — the same for the current buffer, the selected lines, the current line
# • OpenFrame — open the class of the frame on the current line
# • Scratch — an empty window to paste a trace into
#
# A trace inside one line (a JSON log with "\n\tat ..." in a string) and a frame that a terminal window broke
# into two lines are both read.

import autoload 'utils/notify.vim'
import autoload 'utils/buffer.vim'
import autoload 'modules/java/jdtls.vim'

# at [loader/][module@version/]package.Class$Inner.method(File.java:123)
const frame_pattern = '\<at \%([^ ()]*/\)\=\([A-Za-z_$][A-Za-z0-9_$.]*\)\.\([A-Za-z0-9_$<>]\+\)(\([^():]*\)\%(:\(\d\+\)\)\=)'
# marks a line as a trace that was folded into one line: an escaped line break followed by a frame
const inline_frame = '\\n[\\tr ]*at\s'
# the escapes that are resolved when such a line is unfolded
const escapes = {n: "\n", r: '', t: "\t", '"': '"', '\': '\', '/': '/'}
const source_root_pattern = '/src/[^/]+/(java|kotlin)$'
const top_frame_mark = '★ '
# jdtls answers one request per class of a library: more than this many are not worth the wait
const max_library_classes = 80

# working directory -> its source directories
var roots_cache: dict<list<string>> = {}

# --- reading the frames ---------------------------------------------------------------------------------------

# "…\n\tat a.B.c(B.java:1)\n\tat …" in one line -> one line per frame.
def Unfold(line: string): list<string>
    if line !~# inline_frame
        return [line]
    endif
    var text = line
    # more than one pass: a trace that was escaped more than once
    for _ in range(3)
        if text !~# inline_frame
            break
        endif
        # left to right, one escape at a time: "\\n" is a backslash and an n, not a line break
        text = text->substitute('\\\(.\)', (match) => get(escapes, match[1], match[0]), 'g')
    endfor
    return text->split("\n")
enddef

# A terminal window breaks a long frame at its width: "at a.B.c(B.ja" + "va:12)". The pieces are put together.
def Rejoin(lines: list<string>): list<string>
    var joined: list<string> = []
    var index = 0
    while index < len(lines)
        var line = lines[index]
        if line =~# '\<at [A-Za-z_$][A-Za-z0-9_$./@]*\%((\=[^()]*\)\=$' && line !~# frame_pattern
            for extra in range(1, 2)
                if index + extra >= len(lines) || lines[index + extra] =~# '^\s*at\s'
                    break
                endif
                const candidate = line .. lines[index + 1 : index + extra]->join('')
                if candidate =~# frame_pattern
                    line = candidate
                    index += extra
                    break
                endif
            endfor
        endif
        joined->add(line)
        index += 1
    endwhile
    return joined
enddef

export def Frames(lines: list<string>): list<dict<any>>
    var unfolded: list<string> = []
    for line in lines
        unfolded->extend(Unfold(line))
    endfor
    var frames: list<dict<any>> = []
    for line in Rejoin(unfolded)
        const parts = matchlist(line, frame_pattern)
        if empty(parts)
            continue
        endif
        frames->add({
            class: parts[1],
            method: parts[2],
            # "Native Method", "Unknown Source" and "<generated>" are not files
            file: parts[3] =~# '^[A-Za-z0-9_$]\+\.[a-z]\+$' ? parts[3] : '',
            lnum: str2nr(parts[4]),
        })
    endfor
    return frames
enddef

# --- where a class is ---------------------------------------------------------------------------------------

def TopLevelClass(class_name: string): string
    return class_name->substitute('\$.*$', '', '')
enddef

# .../src/<set>/java of every module under the working directory, found once: a trace names dozens of classes.
def SourceRoots(): list<string>
    const cwd = getcwd()
    if roots_cache->has_key(cwd)
        return roots_cache[cwd]
    endif
    var roots: list<string> = []
    if executable('fd')
        roots = systemlist($'fd --type d --absolute-path --full-path {shellescape(source_root_pattern)} {shellescape(cwd)} 2>/dev/null')
    else
        roots = globpath(cwd, '**/src/*/java', false, true) + globpath(cwd, '**/src/*/kotlin', false, true)
    endif
    roots = roots->mapnew((_, root) => root->substitute('/\+$', '', ''))
    # only a directory with source roots is remembered: they can be created later
    if !empty(roots)
        roots_cache[cwd] = roots
    endif
    return roots
enddef

# The source file of a frame inside the project: the package of the class and the file name of the frame (a
# class need not be in a file of its own name). '' for a class that is not in the project.
def ProjectFile(frame: dict<any>): string
    const top_level = TopLevelClass(frame.class)
    const package_dir = top_level =~# '\.' ? top_level->substitute('\.[^.]*$', '', '')->tr('.', '/') .. '/' : ''
    const file_name = empty(frame.file) ? top_level->substitute('^.*\.', '', '') .. '.java' : frame.file
    for root in SourceRoots()
        const file = root .. '/' .. package_dir .. file_name
        if filereadable(file)
            return file
        endif
    endfor
    return ''
enddef

# Hand {Done} a dictionary: top-level class -> file or jdt:// name, for every frame that could be located.
def Locate(frames: list<dict<any>>, Done: func)
    var locations: dict<string> = {}
    var unknown: list<string> = []
    for frame in frames
        const top_level = TopLevelClass(frame.class)
        if locations->has_key(top_level) || unknown->index(top_level) >= 0
            continue
        endif
        const file = ProjectFile(frame)
        if empty(file)
            unknown->add(top_level)
        else
            locations[top_level] = file
        endif
    endfor
    jdtls.ClassLocations(unknown[: max_library_classes - 1], (found: dict<string>) => {
        Done(locations->extend(found))
    })
enddef

# --- the quickfix list ---------------------------------------------------------------------------------------

# {locations}: what Locate() found.
def FillQuickfix(frames: list<dict<any>>, locations: dict<string>)
    var items: list<dict<any>> = []
    for frame in frames
        const location = get(locations, TopLevelClass(frame.class), '')
        if empty(location)
            continue
        endif
        # numbered in the order of the trace; the first frame is where the exception was thrown
        const number = len(items) + 1
        items->add({
            filename: location,
            lnum: max([frame.lnum, 1]),
            text: $'{number == 1 ? top_frame_mark : ""}( {number} ) {frame.class}.{frame.method}',
        })
    endfor
    if empty(items)
        notify.Warn($'{len(frames)} frames, but none of their classes was found (jdtls finds the classes of libraries)')
        return
    endif
    # a library class is shown by its file name, not by its jdt:// address
    setqflist([], ' ', {title: 'Java trace', items: items, quickfixtextfunc: jdtls.QuickfixText})
    botright copen
    const missing = len(frames) - len(items)
    if missing > 0
        notify.Info($'{len(items)} frames; {missing} more are in classes that were not found')
    endif
enddef

export def ToQuickfix(lines: list<string>)
    const frames = Frames(lines)
    if empty(frames)
        notify.Info('No stack trace frames in the text')
        return
    endif
    Locate(frames, (locations: dict<string>) => FillQuickfix(frames, locations))
enddef

export def Buffer()
    ToQuickfix(getline(1, '$'))
enddef

# The lines of the selection: called from visual mode, or after it.
export def Selection()
    const visual = mode() =~# "^[vV\<C-v>]"
    const first = visual ? line('v') : line("'<")
    const last = visual ? line('.') : line("'>")
    ToQuickfix(getline(min([first, last]), max([first, last])))
enddef

export def Line()
    ToQuickfix([getline('.')])
enddef

# The window for a file: not a terminal, not the quickfix window, not a scratch window.
def GotoEditWindow()
    if empty(&buftype)
        return
    endif
    wincmd p
    if empty(&buftype)
        return
    endif
    for window in range(1, winnr('$'))
        if empty(getwinvar(window, '&buftype'))
            execute $':{window}wincmd w'
            return
        endif
    endfor
    aboveleft new
enddef

def OpenLocated(frame: dict<any>, locations: dict<string>)
    const location = get(locations, TopLevelClass(frame.class), '')
    if empty(location)
        notify.Warn($'{frame.class} was not found (jdtls finds the classes of libraries)')
        return
    endif
    GotoEditWindow()
    normal! m'
    execute 'edit' fnameescape(location)
    cursor(max([frame.lnum, 1]), 1)
    normal! zz
enddef

export def OpenFrame()
    const frames = Frames([getline('.')])
    if empty(frames)
        notify.Info('No stack trace frame on this line')
        return
    endif
    Locate([frames[0]], (locations: dict<string>) => OpenLocated(frames[0], locations))
enddef

export def Scratch()
    buffer.OpenScratchSplit([''], {name: 'java-trace', filetype: 'log', max_height: 15})
    resize 15
    notify.Info('Paste a stack trace: <leader>jtp lists its frames, <leader>jtb opens the one under the cursor')
enddef