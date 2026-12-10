vim9script
# Static imports for members jdtls does not offer one for (lua/modules/java/static-import-explorer in the Neovim
# config): the word under the cursor is looked up with ripgrep as a static method, a constant or an enum
# constant, and `import static pkg.Class.member;` is added.
#
# • QuickImport — one candidate: import it; several: a menu; none: the picker
# • Find — a picker of the candidates; its keys widen the search or take the word as a beginning
# • Candidates — what a search finds: [{class, member, file, lnum, text}]
# • SearchPattern — the ripgrep pattern for a word
# • MemberOf — the member a matched line declares
# • ClassAt / TypesAt — the class (with its enclosing classes and its package) of a line of a file
# • Label — how a candidate is shown in the picker and in the menu
# • PreferredDirs — the source directories of the preferred dependencies
#
# Where it looks: the sources of the module of the current file, plus the "preferred" dependencies
# (g:java_static_import_main, and for a test also g:java_static_import_test). An entry is "groupId" or
# "groupId:artifactId"; "!" before it takes a dependency out again; "#org/a/b;org/a/c" behind it restricts it to
# those directories of its sources. The picker can add the filtered dependencies (<C-d>) or all of them (<C-a>)
# of autoload/modules/java/deps.vim.

import autoload 'utils/notify.vim'
import autoload 'modules/java/jdtls.vim'
import autoload 'modules/java/deps.vim'
import autoload 'modules/java/snippets.vim'
import autoload 'modules/java/run.vim' as java

# the defaults are the lists of the Neovim module
const preferred_main = ['org.apache.commons', '!org.apache.commons.commons-compress', 'com.google.guava.guava']
const preferred_test = ['org.assertj:assertj-core#org/assertj/core/util;org/assertj/core/api', 'org.mockito.mockito-core']
# \C: 'ignorecase' is set, and these are about capitals
const type_declaration = '\C^\(\s*\)\%(\%(public\|protected\|private\|static\|final\|abstract\|sealed\|non-sealed\|strictfp\)\s\+\)*'
    .. '\%(class\|interface\|enum\|record\|@interface\)\s\+\([A-Za-z_$][A-Za-z0-9_$]*\)'
const not_methods = ['if', 'for', 'while', 'switch', 'catch']
const scopes = {'': 'preferred', 'ctrl-d': 'filtered', 'ctrl-a': 'all'}

# --- the pattern and what a line declares --------------------------------------------------------------------

def IsConstantName(word: string): bool
    return word =~# '^[A-Z_][A-Z0-9_]*$'
enddef

# {starts_with}: the word is the beginning of the name.
export def SearchPattern(word: string, starts_with: bool = false): string
    if empty(word)
        return ''
    endif
    if IsConstantName(word)
        const tail = starts_with ? '[A-Z0-9_]*' : ''
        # a static field (an interface needs no "static"), or an enum constant at the start of a line or
        # behind a comma
        return $'[^\s]+[\s]+{word}{tail}[\s]*[,=;]|(?:^|,)[\s]*{word}{tail}[\s]*(?:[,;({{]|$)'
    endif
    # a static method: "static" and the name are on one line
    return $'static[\s]+.*[\s]+{word}{starts_with ? "[a-zA-Z0-9_]*" : ""}\('
enddef

# A matched line that is no member one could import.
def IsExcluded(text: string): bool
    return text =~# '\<\%(return\|private\|protected\)\>'
enddef

# The member {text} declares, '' when none is seen. With {word} the name itself wins, then a name it begins.
export def MemberOf(text: string, word: string = ''): string
    const boundary = '\C\%(^\|[^A-Za-z0-9_]\)\zs'
    if !empty(word)
        const tail = IsConstantName(word) ? '[A-Z0-9_]*' : '[A-Za-z0-9_]*'
        # a Java name can have a $ in it
        const name = escape(word, '$')
        for pattern in [$'{name}\ze\s*[,;({{=]', $'{name}\ze\s*$', $'{name}{tail}\ze\s*[,;({{=]', $'{name}{tail}\ze\s*$']
            const found = matchstr(text, boundary .. pattern)
            if !empty(found)
                return found
            endif
        endfor
    endif
    # a field: a name in capitals before = or ;
    const field = matchlist(text, '\C\([A-Z_][A-Z0-9_]\+\)\s*[=;]')
    if !empty(field)
        return field[1]
    endif
    # an enum constant: a name in capitals before , ; ( or {
    const constant = matchlist(text, '\C\s*\([A-Z_][A-Z0-9_]\+\)\s*[,;({]')
    if !empty(constant)
        return constant[1]
    endif
    const method = matchlist(text, '\([A-Za-z_][A-Za-z0-9_]*\)\s*(')
    return !empty(method) && not_methods->index(method[1]) < 0 ? method[1] : ''
enddef

# [package, [types]] for line {lnum} of {lines}: the types that enclose the line, the outermost first (seen by
# their indentation); a line that declares a type counts as inside it. No type seen: the one named after the file.
export def TypesAt(lines: list<string>, lnum: number, file_name: string): list<any>
    const package_name = matchstr(lines->matchstr('^\s*package\s\+[A-Za-z0-9_.]\+\s*;'), 'package\s\+\zs[A-Za-z0-9_.]\+')
    var types: list<string> = []
    var width = strdisplaywidth(matchstr(get(lines, lnum - 1, ''), '^\s*'))
    for index in range(min([lnum, len(lines)]) - 1, 0, -1)
        const declaration = matchlist(lines[index], type_declaration)
        if empty(declaration)
            continue
        endif
        const declared_at = strdisplaywidth(declaration[1])
        if declared_at < width || (empty(types) && index == lnum - 1)
            types->insert(declaration[2])
            width = declared_at
            if width == 0
                break
            endif
        endif
    endfor
    return [package_name, empty(types) ? [fnamemodify(file_name, ':t:r')] : types]
enddef

# "pkg.Outer.Inner": the class of a line as an import names it.
export def ClassAt(lines: list<string>, lnum: number, file_name: string): string
    const [package_name, types] = TypesAt(lines, lnum, file_name)
    return empty(package_name) ? types->join('.') : $'{package_name}.{types->join(".")}'
enddef

# --- where to look -------------------------------------------------------------------------------------------

# Entries -> the directories of {all_dirs} they name. See the head of this file for what an entry can be.
export def PreferredDirs(entries: list<string>, all_dirs: list<string>): list<string>
    var dirs: list<string> = []
    var excluded: list<string> = []
    for entry in entries->copy()->filter((_, item) => item =~# '^!')
        excluded->add(entry[1 :]->tr(':.', '//') .. '/')
    endfor
    for entry in entries->copy()->filter((_, item) => item !~# '^!')
        const [coordinate, subpaths] = (entry .. '#')->split('#', true)[0 : 1]
        const pattern = coordinate->tr(':.', '//') .. '/'
        for dir in all_dirs
            const path = deps.CoordinatePath(dir)
            if stridx(path, pattern) < 0 || excluded->indexof((_, other) => stridx(path, other) >= 0) >= 0
                continue
            endif
            if empty(subpaths)
                dirs->add(dir)
            else
                dirs->extend(subpaths->split(';')->mapnew((_, sub) => $'{dir}/{sub}')->filter((_, sub) => isdirectory(sub)))
            endif
        endfor
    endfor
    return dirs->sort()->uniq()
enddef

# The source directories of the module of {file}: the production code, and the tests for a file of the tests.
def ModuleDirs(file: string): list<string>
    const module = matchstr(file, '^.*\ze/src/[^/]\+/java/')
    if empty(module)
        return []
    endif
    const is_test = file !~# '/src/main/java/'
    return glob(module .. '/src/*/java', false, true)->filter((_, dir) => is_test || dir =~# '/src/main/java$')
enddef

# {scope}: 'preferred' (module + preferred dependencies), 'filtered' or 'all' (the dependencies of deps.vim too).
def SearchDirs(file: string, scope: string): list<string>
    var dirs = ModuleDirs(file)
    const all = deps.SourceDirs(true)
    var entries = get(g:, 'java_static_import_main', preferred_main)->copy()
    if file !~# '/src/main/java/'
        entries->extend(get(g:, 'java_static_import_test', preferred_test))
    endif
    dirs->extend(PreferredDirs(entries, all))
    if scope ==# 'filtered'
        dirs->extend(deps.SourceDirs())
    elseif scope ==# 'all'
        dirs->extend(all)
    endif
    return dirs->sort()->uniq()
enddef

# --- searching -------------------------------------------------------------------------------------------------

export def Candidates(word: string, dirs: list<string>, starts_with: bool = false): list<dict<any>>
    const pattern = SearchPattern(word, starts_with)
    if empty(pattern) || empty(dirs)
        return []
    endif
    const command = ['rg', '--line-number', '--no-heading', '--color=never', '--glob', '*.java', '-e', pattern, '--']
        ->extend(dirs)->mapnew((_, argument) => shellescape(argument))->join(' ')
    var found: list<dict<any>> = []
    var seen: dict<bool> = {}
    var sources: dict<list<string>> = {}
    for line in systemlist(command)
        const parts = matchlist(line, '^\(.\{-}\.java\):\(\d\+\):\(.*\)$')
        if empty(parts) || IsExcluded(parts[3])
            continue
        endif
        const member = MemberOf(parts[3], word)
        if empty(member)
            continue
        endif
        const file = parts[1]
        if !sources->has_key(file)
            sources[file] = readfile(file)
        endif
        const class_name = ClassAt(sources[file], str2nr(parts[2]), file)
        const key = $'{class_name}.{member}'
        if !seen->has_key(key)
            seen[key] = true
            found->add({class: class_name, member: member, file: file, lnum: str2nr(parts[2]), text: parts[3]->trim()})
        endif
    endfor
    return found
enddef

# --- applying --------------------------------------------------------------------------------------------------

# {target}: {buf, lnum, start, word}: where the word was when the search began (start: byte index in the line).
def Apply(target: dict<any>, candidate: dict<any>)
    if bufnr() != target.buf
        execute 'buffer' target.buf
    endif
    # the beginning of a name was typed: it becomes the name. Before the import: that moves the line.
    if candidate.member !=# target.word
        const line = getline(target.lnum)
        if strpart(line, target.start, len(target.word)) ==# target.word
            setline(target.lnum, strpart(line, 0, target.start) .. candidate.member .. strpart(line, target.start + len(target.word)))
        endif
    endif
    const import_line = $'import static {candidate.class}.{candidate.member};'
    if snippets.AddImportLines([import_line]) > 0
        notify.Info('Added: ' .. import_line)
    else
        notify.Info('It is there already: ' .. import_line)
    endif
enddef

export def Label(candidate: dict<any>): string
    # Class.member (package): what reads first is what is picked by
    # \C: the parts of a package are in lower case, and 'ignorecase' is set
    const outer = matchlist(candidate.class, '\C^\([a-z0-9_.]*\)\.\(\u.*\)$')
    return empty(outer) ? $'{candidate.class}.{candidate.member}' : $'{outer[2]}.{candidate.member}  ({outer[1]})'
enddef

# The word under the cursor and where it stands.
def Target(): dict<any>
    const word = expand('<cword>')
    const line = getline('.')
    # <cword> is the word at or after the cursor
    var start = match(line, '\C\<' .. escape(word, '\') .. '\>', max([col('.') - len(word), 0]))
    if start < 0
        start = match(line, '\C\<' .. escape(word, '\') .. '\>')
    endif
    return {buf: bufnr(), lnum: line('.'), start: start, word: word, file: expand('%:p')}
enddef

# Run {Next} with the dependency sources loaded when they can be; without jdtls the module alone is searched.
def WithDependencies(Next: func)
    if empty(jdtls.Running())
        Next()
    else
        deps.Load(Next)
    endif
enddef

# --- the picker ------------------------------------------------------------------------------------------------

def PickerSink(target: dict<any>, state: dict<any>, candidates: list<dict<any>>, lines: list<string>)
    if empty(lines)
        return
    endif
    const key = lines[0]
    if key ==# 'ctrl-s'
        Pick(target, state.scope, !state.starts_with)
    elseif key ==# 'ctrl-d' || key ==# 'ctrl-a'
        # the same key again goes back to the narrow search
        Pick(target, state.scope ==# scopes[key] ? 'preferred' : scopes[key], state.starts_with)
    else
        for line in lines[1 :]
            const index = str2nr(matchstr(line, '^\d\+'))
            if index > 0 && index <= len(candidates)
                Apply(target, candidates[index - 1])
            endif
        endfor
    endif
enddef

def Pick(target: dict<any>, scope: string, starts_with: bool)
    const candidates = Candidates(target.word, SearchDirs(target.file, scope), starts_with)
    const state = {scope: scope, starts_with: starts_with}
    const lines = candidates->mapnew((index, candidate) => $"{index + 1}\t{Label(candidate)}\t{candidate.file}\t{candidate.lnum}")
    const title = $'Static import {target.word}{starts_with ? "…" : ""} [{scope}]> '
    fzf#run(fzf#wrap({
        source: lines,
        sinklist: (picked) => PickerSink(target, state, candidates, picked),
        options: ['--prompt', title, '--multi', '--delimiter', "\t", '--with-nth', '2', '--expect', 'ctrl-d,ctrl-a,ctrl-s',
            '--preview', 'bat --style=numbers --color=always --highlight-line {4} {3} 2>/dev/null || cat {3}',
            '--preview-window', 'down,55%,border-top,+{4}-/2',
            '--header', '<C-d> + filtered dependencies   <C-a> + all dependencies   <C-s> names that begin with the word'],
    }))
enddef

export def Find()
    const target = Target()
    if empty(target.word)
        notify.Info('No word under the cursor')
        return
    endif
    WithDependencies(() => Pick(target, 'preferred', false))
enddef

# --- the quick way ---------------------------------------------------------------------------------------------

def ApplyPicked(target: dict<any>, candidates: list<dict<any>>, picked: number)
    if picked > 0
        Apply(target, candidates[picked - 1])
    endif
enddef

def Quick(target: dict<any>)
    const candidates = Candidates(target.word, SearchDirs(target.file, 'preferred'))
    if empty(candidates)
        # nothing in the module and the preferred dependencies: the picker can look further
        Pick(target, 'preferred', false)
    elseif len(candidates) == 1
        Apply(target, candidates[0])
    else
        popup_menu(candidates->mapnew((_, candidate) => Label(candidate)), {
            title: $' import static … {target.word} ',
            callback: (_, picked) => ApplyPicked(target, candidates, picked),
        })
    endif
enddef

export def QuickImport()
    const target = Target()
    if empty(target.word)
        notify.Info('No word under the cursor')
        return
    endif
    WithDependencies(() => Quick(target))
enddef