vim9script
# Move and rename Java files and packages the way an IDE does: the type is renamed with its file, the package
# line follows the directory, and imports and other references are updated in the whole project. jdtls works
# out the changes (lua/modules/java/refactor in the Neovim config does it with rg and sed).
#
# • Move — a file or a package directory, from one path to another
# • RenameCurrent — ask for a new name for the class of the current file
# • Command — :JavaMove {path}: move the current file into a directory, or to a new path
# • Mirrors — the tests that would follow a class or a package (Move asks before it takes them along)
#
# g:java_move_tests: 'ask' (default) asks whether the tests of a class or package come along, 'always' takes
# them, 'never' leaves them.
#
# One step is: "workspace/willRenameFiles" → the edit jdtls answers is applied and written → the rename on disk
# → jdtls is told what changed on disk. A new name and a new directory at once are two steps, and a package
# that jdtls does not rename as a whole (one with sub-packages) is moved file by file.

import autoload 'utils/notify.vim'
import autoload 'modules/java/jdtls.vim'

# a search for references in a big project takes its time: no answer within this is a failure, not "no changes"
const request_timeout_ms = 120000
# jdtls learns of a new directory or file a moment after it is told: asked again this often
const retries = 10
const retry_ms = 300
const test_suffixes = ['Test', 'Tests', 'IT', 'ITCase', 'TestCase']
# file change kinds of "workspace/didChangeWatchedFiles"
const created = 1
const changed = 2
const deleted = 3

def Uri(path: string): string
    return lsp#util#LspFileToUri(path)
enddef

def Tell(server: dict<any>, changes: list<list<any>>)
    server.sendNotification('workspace/didChangeWatchedFiles', {
        changes: changes->mapnew((_, change) => ({uri: Uri(change[0]), type: change[1]})),
    })
enddef

# --- one step ---------------------------------------------------------------------------------------------------

# The files a workspace edit changes.
def TouchedFiles(edit: dict<any>): list<string>
    var uris: list<string> = get(edit, 'changes', {})->keys()
    for change in get(edit, 'documentChanges', [])
        const uri: string = get(get(change, 'textDocument', {}), 'uri', '')
        if !empty(uri)
            uris->add(uri)
        endif
    endfor
    return uris->sort()->uniq()->mapnew((_, uri) => lsp#util#LspUriToFile(uri))
enddef

# Ask jdtls what the rename changes: {failed: true} without an answer, else {edit: {...}} ({} = no changes).
# {expect_changes}: the answer cannot be empty (a Java file that changes its name or its package); an empty one
# means jdtls has not caught up with the disk yet, and it is asked again.
def WillRename(server: dict<any>, from: string, to: string, expect_changes: bool): dict<any>
    var edit: dict<any> = {}
    for attempt in range(retries)
        const reply = server.rpc('workspace/willRenameFiles', {files: [{oldUri: Uri(from), newUri: Uri(to)}]},
            {timeout: request_timeout_ms})
        if !reply->has_key('result')
            return {failed: true}
        endif
        const result: any = reply.result
        edit = type(result) == v:t_dict ? result : {}
        if !expect_changes || !empty(TouchedFiles(edit))
            break
        endif
        execute $'sleep {retry_ms}m'
    endfor
    return {edit: edit}
enddef

# What is in the buffer goes to its file, without a window that shows it and without the autocommands of a
# normal write (no formatting of twenty files that only got a new import).
#
# To Vim the file then changed behind the back of the buffer: the next :write of that buffer would ask whether
# to overwrite a file that "has been changed since reading it". So Vim looks at the file once more: it takes
# the new date, and the text, the cursor and the marks stay as they are.
def WriteBuffer(file: string)
    const buf = bufnr(file)
    if buf <= 0 || !bufloaded(buf) || !getbufvar(buf, '&modified')
        return
    endif
    var lines = getbufline(buf, 1, '$')
    if getbufvar(buf, '&fileformat') ==# 'dos'
        lines = lines->mapnew((_, line) => line .. "\r")
    endif
    # binary: no line break behind the last line, as the buffer says
    const no_final_newline = !getbufvar(buf, '&endofline') && !getbufvar(buf, '&fixendofline')
    writefile(lines, file, no_final_newline ? 'b' : '')
    setbufvar(buf, '&modified', false)
    execute 'silent! noautocmd checktime' buf
enddef

# Buffers of {from} (a file, or everything under a directory) show {to} from now on.
def MoveBuffers(from: string, to: string)
    for info in getbufinfo()
        var target = ''
        if info.name ==# from
            target = to
        elseif stridx(info.name, from .. '/') == 0
            target = to .. strpart(info.name, len(from))
        else
            continue
        endif
        for winid in info.windows
            const position = getcurpos(winid)
            win_execute(winid, $'keepalt edit {fnameescape(target)}')
            win_execute(winid, $'call cursor({position[1]}, {position[2]})')
        endfor
        execute 'silent! bwipeout!' info.bufnr
    endfor
enddef

# Make the directory and tell jdtls about every level that is new: it can only move a class into a package
# it knows. Returns the directories that were made, the outermost first.
def EnsureDirectory(server: dict<any>, dir: string): list<string>
    var missing: list<string> = []
    var current = dir
    while !isdirectory(current) && current !=# fnamemodify(current, ':h')
        missing->insert(current)
        current = fnamemodify(current, ':h')
    endwhile
    if empty(missing)
        return []
    endif
    mkdir(dir, 'p')
    Tell(server, missing->mapnew((_, path) => [path, created]))
    return missing
enddef

# Take directories back that were made for a move that did not happen (the innermost first; one that has got
# something in it stays).
def RemoveDirectories(server: dict<any>, dirs: list<string>)
    for dir in dirs->copy()->reverse()
        if delete(dir, 'd') != 0
            break
        endif
        Tell(server, [[dir, deleted]])
    endfor
enddef

# One rename of a file or of a directory. Returns the number of other files that were changed, -1 when the
# step was not done (a message says why).
def Step(server: dict<any>, from: string, to: string): number
    const is_java_file = !isdirectory(from) && from =~# '\.java$'
    listener_flush()
    const answer = WillRename(server, from, to, is_java_file)
    if get(answer, 'failed', false)
        notify.Error('jdtls did not answer: nothing was moved')
        return -1
    endif
    const touched = TouchedFiles(answer.edit)
    if is_java_file && empty(touched)
        if confirm($"jdtls has no changes for\n{fnamemodify(from, ':.')} -> {fnamemodify(to, ':.')}\nMove it anyway? References are not updated.", "&Yes\n&No", 2) != 1
            return -1
        endif
    endif
    if !empty(touched)
        lsp#textedit#ApplyWorkspaceEdit(answer.edit)
        for file in touched
            # The LSP plugin hands a change over to the server before the next redraw, and only for a buffer
            # that is shown. The next step must find the references as they are now: handed over here.
            const buf = bufnr(file)
            if buf > 0
                listener_flush(buf)
            endif
            WriteBuffer(file)
        endfor
    endif
    if rename(from, to) != 0
        notify.Error($'Could not rename {from} to {to}')
        return -1
    endif
    MoveBuffers(from, to)
    Tell(server, [[from, deleted], [to, created]] + touched
        ->copy()->filter((_, file) => file !=# from && stridx(file, from .. '/') != 0)->mapnew((_, file) => [file, changed]))
    return len(touched->copy()->filter((_, file) => file !=# from && stridx(file, from .. '/') != 0))
enddef

# --- a file, a directory ---------------------------------------------------------------------------------------

# A new name and a new directory are two steps for jdtls: first the type gets its name, then its package.
def MoveFile(server: dict<any>, from: string, to: string): number
    var current = from
    var updated = 0
    const renamed = fnamemodify(from, ':h') .. '/' .. fnamemodify(to, ':t')
    if renamed !=# current
        const count = Step(server, current, renamed)
        if count < 0
            return -1
        endif
        updated += count
        current = renamed
    endif
    if current !=# to
        const made = EnsureDirectory(server, fnamemodify(to, ':h'))
        const count = Step(server, current, to)
        if count < 0
            RemoveDirectories(server, made)
            return -1
        endif
        updated += count
    endif
    return updated
enddef

def RegularFiles(dir: string): list<string>
    return glob(dir .. '/**/*', true, true)->filter((_, path) => !isdirectory(path))
enddef

# jdtls renames a package without sub-packages in one go. Any other directory is moved file by file: every
# Java file as a move of its own, the other files as they are.
def MoveDirectory(server: dict<any>, from: string, to: string): number
    if empty(glob(from .. '/*/', true, true)) && fnamemodify(from, ':h') ==# fnamemodify(to, ':h')
        listener_flush()
        const answer = WillRename(server, from, to, false)
        if !get(answer, 'failed', false) && !empty(TouchedFiles(answer.edit))
            return Step(server, from, to)
        endif
    endif
    var updated = 0
    const files = RegularFiles(from)
    if len(files) > 5
        notify.Info($'Moving {len(files)} files, one by one')
    endif
    for file in files
        const target = to .. strpart(file, len(from))
        if file =~# '\.java$'
            const count = MoveFile(server, file, target)
            if count < 0
                notify.Warn($'Stopped at {fnamemodify(file, ":.")}: what was moved so far stays moved')
                return -1
            endif
            updated += count
        else
            mkdir(fnamemodify(target, ':h'), 'p')
            rename(file, target)
            MoveBuffers(file, target)
        endif
    endfor
    # only directories are left
    if empty(RegularFiles(from))
        delete(from, 'rf')
    endif
    return updated
enddef

# --- tests that follow -----------------------------------------------------------------------------------------

# [[from, to], ...]: the test classes of a class of the production code (FooTest, FooTests, FooIT, ...; the
# same package, the test source sets of the same module), or the test package of a package. Only what is named
# after the thing that moves: nothing is guessed.
export def Mirrors(from: string, to: string): list<list<string>>
    const source = matchlist(from, '^\(.*/src/\)main\(/java/.*\)$')
    const target = matchlist(to, '^\(.*/src/\)main\(/java/.*\)$')
    if empty(source) || empty(target) || source[1] !=# target[1]
        return []
    endif
    var mirrors: list<list<string>> = []
    for test_root in glob(source[1] .. '*/', true, true)->mapnew((_, dir) => dir->substitute('/$', '', ''))
        if test_root =~# '/main$' || fnamemodify(test_root, ':t') !~? 'test'
            continue
        endif
        if isdirectory(from)
            if isdirectory(test_root .. source[2])
                mirrors->add([test_root .. source[2], test_root .. target[2]])
            endif
            continue
        endif
        for suffix in test_suffixes
            const test_file = test_root .. source[2]->substitute('\.java$', suffix .. '.java', '')
            if filereadable(test_file)
                mirrors->add([test_file, test_root .. target[2]->substitute('\.java$', suffix .. '.java', '')])
            endif
        endfor
    endfor
    return mirrors
enddef

# --- entry points ----------------------------------------------------------------------------------------------

# What is wrong with a move, '' when nothing is. Checked before anything is touched: a path that was typed can
# be anything.
def Problem(from: string, to: string): string
    const source_root = '^\(.*/src/[^/]\+/java\)\%(/\(.*\)\)\=$'
    const target = matchlist(to, source_root)
    if empty(matchlist(from, source_root)) || empty(target)
        return 'Both paths must be inside a Java source directory (src/<set>/java)'
    endif
    var packages = split(target[2], '/')
    if isdirectory(from)
        if stridx(to .. '/', from .. '/') == 0
            return 'A package cannot be moved into itself'
        elseif to =~# '\.java$'
            return 'A package is moved to a directory, not to a .java file'
        endif
    else
        if to !~# '\.java$'
            return 'The new path of a class must end in .java'
        endif
        const class_name = fnamemodify(to, ':t:r')
        if class_name !~# '^[A-Za-z_$][A-Za-z0-9_$]*$'
            return $'"{class_name}" is not a class name'
        endif
        packages = packages[: -2]
    endif
    for segment in packages
        if segment !~# '^[A-Za-z_][A-Za-z0-9_]*$'
            return $'"{segment}" is not a package name'
        endif
    endfor
    return ''
enddef

def MoveOne(server: dict<any>, from: string, to: string): number
    return isdirectory(from) ? MoveDirectory(server, from, to) : MoveFile(server, from, to)
enddef

# {from} -> {to}: full paths of a Java file or of a directory of Java packages. Returns true when it was moved.
export def Move(from_path: string, to_path: string): bool
    const from = fnamemodify(from_path, ':p')->substitute('/$', '', '')
    const to = fnamemodify(to_path, ':p')->substitute('/$', '', '')
    if from ==# to
        return false
    endif
    if !filereadable(from) && !isdirectory(from)
        notify.Warn($'No such file: {from}')
        return false
    endif
    if filereadable(to) || isdirectory(to)
        notify.Warn($'{fnamemodify(to, ":.")} exists already')
        return false
    endif
    const problem = Problem(from, to)
    if !empty(problem)
        notify.Warn(problem)
        return false
    endif
    const server = jdtls.Running()
    if empty(server)
        notify.Warn('jdtls is not running: it updates the package, the imports and the references of a move')
        return false
    endif
    silent! wall
    const mirrors = Mirrors(from, to)->filter((_, pair) => !filereadable(pair[1]) && !isdirectory(pair[1]))
    var with_tests = false
    if !empty(mirrors)
        const policy = get(g:, 'java_move_tests', 'ask')
        if policy ==# 'ask'
            const listed = mirrors->mapnew((_, pair) => $'  {fnamemodify(pair[0], ":.")} -> {fnamemodify(pair[1], ":.")}')->join("\n")
            with_tests = confirm($"Move the tests along?\n{listed}", "&Yes\n&No", 1) == 1
        else
            with_tests = policy ==# 'always'
        endif
    endif
    var updated = MoveOne(server, from, to)
    if updated < 0
        return false
    endif
    if with_tests
        for pair in mirrors
            const count = MoveOne(server, pair[0], pair[1])
            updated += max([count, 0])
        endfor
    endif
    notify.Info($'{fnamemodify(from, ":t")} -> {fnamemodify(to, ":.")}' .. (updated > 0 ? $', {updated} other files updated' : ''))
    return true
enddef

# <leader>cR: the class of the current file gets a new name.
export def RenameCurrent()
    const from = expand('%:p')
    if from !~# '\.java$'
        notify.Info('Not a Java file')
        return
    endif
    const name = input('New class name: ', expand('%:t:r'))
    if empty(name) || name ==# expand('%:t:r')
        return
    endif
    if name !~# '^[A-Za-z_$][A-Za-z0-9_$]*$'
        notify.Warn($'"{name}" is not a class name')
        return
    endif
    Move(from, fnamemodify(from, ':h') .. '/' .. name .. '.java')
enddef

# :JavaMove {path}: an existing directory, or a path that does not end in .java, is where the file goes; a
# path that ends in .java is its new place and name.
export def Command(target: string)
    const from = expand('%:p')
    if from !~# '\.java$'
        notify.Info('Not a Java file')
        return
    endif
    const path = fnamemodify(target, ':p')->substitute('/$', '', '')
    Move(from, path =~# '\.java$' ? path : path .. '/' .. fnamemodify(from, ':t'))
enddef