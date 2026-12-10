vim9script
# Search in the sources of the dependencies of a Java project (lua/modules/java/dependencies-search in the Neovim
# config). The jars come from the class path of jdtls; next to a jar of the Maven or Gradle cache lies its
# `-sources.jar`, which is unpacked once into a directory beside it — the same directory the Neovim config uses,
# so what one editor unpacked the other finds.
#
# • Files — pick a source file of a dependency          • Grep / GrepWord — search in them
# • Explore — pick a dependency and open its sources in the file tree
# • Load — find (and unpack) the source directories; the pickers call it
# • LoadJars — the same for a given list of jars
# • Reset — forget what was loaded (after the dependencies of the project changed)
# • SourceDirs — the loaded directories: the filtered ones, or all
#
# Two sets of directories: the filtered one (g:java_deps_include, else everything but g:java_deps_ignore) is
# what the pickers search, because it is faster and has less noise; <C-a> in a picker switches to all of them.
# A dependency is named "groupId" or "groupId:artifactId".
#
# A Java file opens as the class jdtls knows (a jdt:// buffer, where goto, hover and references work); <C-o>
# in a picker opens the plain file instead.

import autoload 'utils/notify.vim'
import autoload 'modules/java/jdtls.vim'

# the defaults are the lists of the Neovim module
const include_default = ['ua.raiffeisen.payments', 'org.assertj:assertj-core']
const ignore_default = ['software.amazon.awssdk', 'org.springdoc', 'org.springframework', 'com.google', 'org.apache']

# <GRADLE_USER_HOME>/caches/modules-<N>/files-<X.Y>/<group>/<artifact>/<version>/<hash>/<file>
const gradle_cache = '/caches/modules-\d\+/files-[0-9.]\+/'
const unpack_at_once = 4
const list_dir = g:vim_state_dir .. '/java-deps'
const files_script = g:vim_config_dir .. '/bin/java-deps-files'
const grep_script = g:vim_config_dir .. '/bin/java-deps-grep'
const prompt = 'Deps> '
const prompt_all = 'Deps [all]> '
const open_commands = {'ctrl-v': 'vsplit', 'ctrl-x': 'split', 'ctrl-t': 'tabedit'}

# {loaded, dirs, dirs_all, modules: [{label, dir}], missing: [jar names]}
var state: dict<any> = {loaded: false, dirs: [], dirs_all: [], modules: [], missing: []}
var loading = false
var waiting: list<func> = []

# --- which directories --------------------------------------------------------------------------------------

# "org.assertj:assertj-core" -> "org/assertj/assertj-core/": a piece of the path of a jar in a repository.
def PathPatterns(dependencies: list<string>): list<string>
    return dependencies->mapnew((_, dependency) => dependency->tr(':.', '//') .. '/')
enddef

# The path of a jar as Maven lays it out, for the patterns: Gradle keeps the group in one directory with dots.
export def CoordinatePath(path: string): string
    const rest = matchstr(path, gradle_cache .. '\zs.\+')
    if empty(rest)
        return path
    endif
    const parts = matchlist(rest, '^\([^/]\+\)/\(.\+\)$')
    return empty(parts) ? rest : parts[1]->tr('.', '/') .. '/' .. parts[2]
enddef

# Not in the filtered set.
export def IsIgnored(jar: string): bool
    const path = CoordinatePath(jar)
    const include = PathPatterns(get(g:, 'java_deps_include', include_default))
    if !empty(include)
        return include->indexof((_, pattern) => stridx(path, pattern) >= 0) < 0
    endif
    return PathPatterns(get(g:, 'java_deps_ignore', ignore_default))->indexof((_, pattern) => stridx(path, pattern) >= 0) >= 0
enddef

# [sources jar, directory it is unpacked into] of a jar, [] when a Gradle cache has no sources for it. Maven
# keeps the sources jar beside the jar; Gradle in another hash directory of the same version.
export def ResolveSources(jar: string): list<string>
    if jar =~# gradle_cache
        const name = fnamemodify(jar, ':t')->substitute('\.jar$', '-sources.jar', '')
        const found = glob(fnamemodify(jar, ':h:h') .. '/*/' .. name, false, true)
        return empty(found) ? [] : [found[0], found[0]->substitute('\.jar$', '', '')]
    endif
    const base = jar->substitute('\.jar$', '', '')
    return [base .. '-sources.jar', base .. '-sources']
enddef

# "group:artifact:version" of a directory of unpacked sources ('' for a path outside the two caches).
export def ModuleLabel(dir: string): string
    const gradle = matchstr(dir, gradle_cache .. '\zs.\+')
    if !empty(gradle)
        const parts = split(gradle, '/')
        return len(parts) < 4 ? '' : parts[0 : 2]->join(':')
    endif
    const parts = split(matchstr(dir, '\.m2/repository/\zs.\+'), '/')
    # group directories..., artifact, version, directory
    return len(parts) < 4 ? '' : $'{parts[: -4]->join(".")}:{parts[-3]}:{parts[-2]}'
enddef

def ListFile(kind: string): string
    return $'{list_dir}/{sha256(getcwd())[: 7]}-{kind}.txt'
enddef

# --- loading ------------------------------------------------------------------------------------------------

def Finish()
    mkdir(list_dir, 'p')
    writefile(state.dirs, ListFile('filtered'))
    writefile(state.dirs_all, ListFile('all'))
    state.loaded = true
    loading = false
    if !empty(state.missing)
        notify.Info($'{len(state.missing)} dependencies have no sources jar (mvn dependency:sources downloads them)')
    endif
    const callbacks = waiting
    waiting = []
    for Callback in callbacks
        Callback()
    endfor
enddef

# Start as many of the waiting unpack jobs as may run at once.
def StartUnpacking(progress: dict<any>, queue: list<list<string>>, Done: func)
    while progress.running < unpack_at_once && !empty(queue)
        const [sources_jar, dir] = queue->remove(0)
        progress.running += 1
        job_start(['unzip', '-q', '-o', sources_jar, '-d', dir], {exit_cb: (_, _) => UnpackDone(progress, queue, Done)})
    endwhile
enddef

def UnpackDone(progress: dict<any>, queue: list<list<string>>, Done: func)
    progress.running -= 1
    if empty(queue) && progress.running == 0
        Done()
    else
        StartUnpacking(progress, queue, Done)
    endif
enddef

# Unpack {jobs} ([sources jar, directory] each), a few at a time, then call {Done}.
def Unpack(jobs: list<list<string>>, Done: func)
    if empty(jobs)
        Done()
        return
    endif
    notify.Info($'Unpacking the sources of {len(jobs)} dependencies')
    StartUnpacking({running: 0}, jobs->copy(), Done)
enddef

# {jars}: the jars of a class path. {Done} is called when their source directories are known and unpacked.
export def LoadJars(jars: list<string>, Done: func)
    var dirs: list<string> = []
    var dirs_all: list<string> = []
    var missing: list<string> = []
    var to_unpack: list<list<string>> = []
    for jar in jars->copy()->filter((_, path) => path =~# '\.jar$')->sort()->uniq()
        const sources = ResolveSources(jar)
        if empty(sources) || (!isdirectory(sources[1]) && !filereadable(sources[0]))
            missing->add(fnamemodify(jar, ':t'))
            continue
        endif
        if dirs_all->index(sources[1]) >= 0
            continue
        endif
        if !isdirectory(sources[1])
            to_unpack->add(sources)
        endif
        dirs_all->add(sources[1])
        if !IsIgnored(jar)
            dirs->add(sources[1])
        endif
    endfor
    state = {
        loaded: false,
        dirs: dirs,
        dirs_all: dirs_all,
        modules: dirs_all->mapnew((_, dir) => ({label: ModuleLabel(dir), dir: dir}))->filter((_, module) => !empty(module.label)),
        missing: missing,
    }
    waiting->add(Done)
    loading = true
    Unpack(to_unpack, Finish)
enddef

# A Java file of the project that is open: the class path is the one of its module.
def ProjectFile(): string
    const current = expand('%:p')
    if current =~# '\.java$' && filereadable(current) && !jdtls.IsOutside(current)
        return current
    endif
    for info in getbufinfo({buflisted: 1})
        if info.name =~# '\.java$' && filereadable(info.name) && !jdtls.IsOutside(info.name)
            return info.name
        endif
    endfor
    return ''
enddef

def ClassPathJars(server: dict<any>, file: string): list<string>
    var jars: list<string> = []
    for scope in ['runtime', 'test']
        const reply = server.rpc('workspace/executeCommand', {
            command: 'java.project.getClasspaths',
            arguments: [lsp#util#LspFileToUri(file), json_encode({scope: scope})],
        })
        const result: any = get(reply, 'result', {})
        if type(result) == v:t_dict
            jars->extend(get(result, 'classpaths', [])->mapnew((_, path) => $'{path}'))
        endif
    endfor
    return jars
enddef

# Call {Done} with the source directories loaded. Nothing is called, and a message says why, when they cannot
# be loaded.
export def Load(Done: func)
    if state.loaded
        Done()
        return
    endif
    if loading
        waiting->add(Done)
        return
    endif
    const server = jdtls.Running()
    if empty(server)
        notify.Warn('jdtls is not running: it knows the dependencies of the project')
        return
    endif
    const file = ProjectFile()
    if empty(file)
        notify.Warn('Open a Java file of the project first: the dependencies are the ones of its module')
        return
    endif
    const jars = ClassPathJars(server, file)
    if empty(jars)
        notify.Warn('jdtls returned no class path (is the project still being imported?)')
        return
    endif
    LoadJars(jars, () => {
        if empty(state.dirs_all)
            notify.Info('No dependency of this module has sources')
        else
            Done()
        endif
    })
enddef

export def Reset()
    state = {loaded: false, dirs: [], dirs_all: [], modules: [], missing: []}
    notify.Info('Dependency sources: forgotten, the next search loads them again')
enddef

export def SourceDirs(all: bool = false): list<string>
    return (all ? state.dirs_all : state.dirs)->copy()
enddef

# --- opening ------------------------------------------------------------------------------------------------

def ShowFile(path: string, lnum: number, column: number, command: string)
    execute command fnameescape(path)
    if lnum > 0
        cursor(lnum, max([column, 1]))
        normal! zz
    endif
enddef

# {path}: a file in a directory of unpacked sources. {plain}: the file itself, even when it is a Java class.
def Open(path: string, lnum: number, column: number, command: string, plain: bool)
    const inside = matchstr(path, '-sources/\zs.*\.java$')
    if plain || empty(inside) || empty(jdtls.Running())
        ShowFile(path, lnum, column, command)
        # sources of a library: to read, not to change
        setlocal readonly nomodifiable
        return
    endif
    const class_name = inside->substitute('\.java$', '', '')->tr('/', '.')
    jdtls.ClassLocations([class_name], (found: dict<string>) => {
        const location = get(found, class_name, '')
        ShowFile(empty(location) ? path : location, lnum, column, command)
        if empty(location)
            setlocal readonly nomodifiable
        endif
    })
enddef

# --- pickers ------------------------------------------------------------------------------------------------

# <C-a>: the filtered directories <-> all of them. The prompt is the state, and the scripts read it. What
# was typed ({q} in {command}) is put in by fzf when it runs the command again: it never passes through the
# shell that works out the prompt. The parts are set off with ~, which none of them contains.
def ToggleAll(command: string): string
    return $'ctrl-a:transform-prompt~case "$FZF_PROMPT" in *"[all]"*) echo "{prompt}";; *) echo "{prompt_all}";; esac~+reload~{command}~'
enddef

def Lists(): string
    return $'{shellescape(ListFile("filtered"))} {shellescape(ListFile("all"))}'
enddef

# The first line is the key that ended the picker ('' for <CR>).
def FilesSink(lines: list<string>)
    if len(lines) < 2
        return
    endif
    const command = get(open_commands, lines[0], 'edit')
    for line in lines[1 :]
        const path = get(split(line, "\t"), 2, '')
        if !empty(path)
            Open(path, 0, 0, command, lines[0] ==# 'ctrl-o')
        endif
    endfor
enddef

def RunFiles()
    const command = $'{shellescape(files_script)} {Lists()}'
    fzf#run(fzf#wrap({
        # the files are listed by fzf itself, at its start: only then the script can read the prompt
        source: ':',
        sinklist: FilesSink,
        options: ['--prompt', empty(state.dirs) ? prompt_all : prompt, '--multi', '--delimiter', "\t", '--with-nth', '1,2',
            '--tabstop', '4', '--expect', 'ctrl-o,ctrl-v,ctrl-x,ctrl-t', '--bind', $'start:reload:{command}',
            '--bind', ToggleAll(command),
            '--preview', 'bat --style=numbers --color=always --line-range :300 {3} 2>/dev/null || cat {3}',
            '--preview-window', 'right,55%,border-left',
            '--header', '<C-a> all dependencies   <C-o> the plain file'],
    }))
enddef

export def Files()
    Load(RunFiles)
enddef

def GrepSink(lines: list<string>)
    if len(lines) < 2
        return
    endif
    var matches: list<dict<any>> = []
    for line in lines[1 :]
        # <full path> <line> <shown path>:<line>:<column>:<text>, the text can have tabs of its own
        const parts = matchlist(line, '^\([^\t]*\)\t\(\d\+\)\t[^:]*:\d\+:\(\d\+\):\(.*\)$')
        if !empty(parts)
            matches->add({filename: parts[1], lnum: str2nr(parts[2]), col: str2nr(parts[3]), text: parts[4]->trim()})
        endif
    endfor
    if len(matches) == 1
        Open(matches[0].filename, matches[0].lnum, matches[0].col, get(open_commands, lines[0], 'edit'), lines[0] ==# 'ctrl-o')
    elseif len(matches) > 1
        # several: the quickfix list, with the plain files
        setqflist([], ' ', {title: 'Dependencies grep', items: matches})
        botright copen
    endif
enddef

def RunGrep(query: string)
    const command = $'{shellescape(grep_script)} {Lists()}'
    fzf#run(fzf#wrap({
        source: ':',
        sinklist: GrepSink,
        options: ['--prompt', empty(state.dirs) ? prompt_all : prompt, '--multi', '--disabled', '--query', query,
            '--delimiter', "\t", '--with-nth', '3..', '--tabstop', '4', '--expect', 'ctrl-o,ctrl-v,ctrl-x,ctrl-t',
            '--bind', $'start:reload:{command} {shellescape(query)}', '--bind', $'change:reload:{command} {{q}} || :',
            '--bind', ToggleAll(command .. ' {q}'),
            '--preview', 'bat --style=numbers --color=always --highlight-line {2} {1} 2>/dev/null || cat {1}',
            '--preview-window', 'down,55%,border-top,+{2}-/2',
            '--header', '<C-a> all dependencies   <C-o> the plain file'],
    }))
enddef

export def Grep(query: string = '')
    Load(() => RunGrep(query))
enddef

export def GrepWord()
    Grep(expand('<cword>'))
enddef

def ExploreSink(line: string)
    const index = state.modules->indexof((_, module) => module.label ==# line)
    if index >= 0
        execute 'Fern' fnameescape(state.modules[index].dir)
    endif
enddef

def RunExplore()
    fzf#run(fzf#wrap({
        source: state.modules->mapnew((_, module) => module.label)->sort(),
        sink: ExploreSink,
        options: ['--prompt', 'Dependency> '],
    }))
enddef

export def Explore()
    Load(RunExplore)
enddef