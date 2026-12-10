vim9script
# After jdtls has started: is the build output of the project there?
#
# jdtls keeps the state of its builds in its workspace. When the output went away meanwhile (`mvn clean`, another
# tool, a build during a start in which MapStruct failed: "No implementation was created for ... erroneous
# element"), it does not notice: classes and generated sources stay missing, an incremental build changes
# nothing, and only reloading the build configuration (<leader>jdU) brings them back.
#
# So once per start of the server, when its first build is over, this module looks at the files and reloads the
# configuration itself when, in a Maven module that jdtls has as a project,
#   - there are Java sources and no class file at all, or
#   - a MapStruct mapper has no generated implementation.
# It looks twice before it acts (a build of the start may still be writing), acts at most once per start, and
# says what it did. `let g:java_startup_check = false` switches it off. The Neovim config does the same with more
# signals (lua/utils/java/jdtls-workspace-watcher.lua there).
#
# The editor does not wait for any of it: jdtls is asked with a callback, and the sources are searched by
# ripgrep in the background.
#
# • OnReady — jdtls reported ServiceReady: begin the check
# • OnProjectStatus — jdtls reported the end of a configuration update
# • Missing — what is missing under a root, in the projects of jdtls: {modules: [...], mappers: [...]}
# • ProjectDir — the directory of a project, from the address jdtls gives

import autoload 'utils/notify.vim'

# the first build gets a moment to begin before it is waited for
const settle_ms = 2000
# a verdict "missing" is taken again after this pause and one more build
const recheck_ms = 1500
# how long the end of the configuration update is waited for before the result is looked at anyway
const update_limit_ms = 120000
# of the mappers without implementation, this many are named in a message
const named_max = 3
# where Maven puts what the annotation processors generate, for the main and for the test sources
const generated_dirs = {main: 'target/generated-sources/annotations', test: 'target/generated-test-sources/test-annotations'}
# What ripgrep looks for in the Java sources: the annotation of a mapper at the beginning of a line, and a
# project that names its implementations itself (possibly in a shared @MapperConfig).
const mapper_pattern = '^\s*@Mapper\b'
const own_names_pattern = '\bimplementation(Name|Package)\s*='

# The generated implementation of the mapper in {file}: its path, or '' for a file outside src/main and
# src/test of the {modules}.
def Implementation(file: string, modules: list<string>): string
    const parts = matchlist(file, '^\(.*\)/src/\(main\|test\)/java/\(.*\)/\([^/]\+\)\.java$')
    if empty(parts) || modules->index(parts[1]) < 0
        return ''
    endif
    const [module, kind, package_path, name] = parts[1 : 4]
    return $'{module}/{generated_dirs[kind]}/{package_path}/{name}Impl.java'
enddef

# The mapper of {file} is the type the file is named after: the implementation of a nested one has another
# name, and is not looked for.
def NamesItsFile(file: string): bool
    const declaration = '\%(^\|\n\)\s*\%(public\s\+\)\=\%(abstract\s\+class\|interface\)\s\+' .. fnamemodify(file, ':t:r') .. '\>'
    return filereadable(file) && readfile(file)->join("\n") =~# declaration
enddef

# The mapper of {file} should have an implementation, and has none. The file is only read when the
# implementation is not there: in a project that is built, no file is.
def LacksImplementation(file: string, modules: list<string>): bool
    const implementation = Implementation(file, modules)
    return !empty(implementation) && !filereadable(implementation) && NamesItsFile(file)
enddef

# A file whose name matches {pattern} is somewhere below {dir}.
def HasFile(dir: string, pattern: string): bool
    if !isdirectory(dir)
        return false
    endif
    var subdirs: list<string> = []
    for name in readdir(dir)
        const path = dir .. '/' .. name
        if isdirectory(path)
            subdirs->add(path)
        elseif name =~# pattern
            return true
        endif
    endfor
    return subdirs->indexof((_, subdir) => HasFile(subdir, pattern)) >= 0
enddef

# The Maven module {module} has Java sources and not one class file. A module with a directory that cannot be
# read is not judged.
def LacksClasses(module: string): bool
    try
        return HasFile(module .. '/src/main/java', '\.java$') && !HasFile(module .. '/target/classes', '\.class$')
    catch /^Vim\%((\a\+)\)\=:E484:/
    endtry
    return false
enddef

# Let ripgrep find the mappers of {root} and the names for implementations, in the background. {Then} gets its
# lines, "path:what was found" each; none when ripgrep did not run.
def Search(root: string, Then: func(list<string>))
    var found: list<string> = []
    const search = job_start(['rg', '--no-heading', '--with-filename', '--no-line-number', '--only-matching', '--glob', '*.java',
        '--glob', '!target/', '-e', mapper_pattern, '-e', own_names_pattern, root], {
        in_io: 'null',
        # what ripgrep says about a file it cannot read is not a file that was found
        err_io: 'null',
        out_cb: (_, line) => found->add(line),
        # the output is complete when the channel closes (the process can end before it was all read)
        close_cb: (_) => Then(found),
    })
    if job_status(search) ==# 'fail'
        Then(found)
    endif
enddef

# The mapper files of {found} (the lines of Search) that have no implementation; none in a project that names
# its implementations itself: where those are is not known here.
def WithoutImplementation(found: list<string>, modules: list<string>): list<string>
    var files: list<string> = []
    for line in found
        # neither pattern finds a colon: the last one of the line stands before what was found
        const parts = matchlist(line, '^\(.*\):\([^:]*\)$')
        if empty(parts)
            continue
        elseif parts[2] =~# 'implementation'
            return []
        endif
        files->add(parts[1])
    endfor
    return files->sort()->uniq()->filter((_, file) => LacksImplementation(file, modules))
enddef

# What is missing under {workspace_root}, in the directories {projects} that jdtls has as its projects: the
# Maven modules with Java sources and not one class file, and the MapStruct mappers without their generated
# implementation (paths relative to the root, in the order of their names; the root module by its name). Only
# Maven modules are judged: where another build tool puts its output is not known here.
#
# {Then} gets the answer, {modules: [...], mappers: [...]}, when ripgrep has searched the sources: the caller
# does not wait for it.
export def Missing(workspace_root: string, projects: list<string>, Then: func(dict<list<string>>))
    var missing: dict<list<string>> = {modules: [], mappers: []}
    # jdtls names its projects by their real paths: a root behind a symbolic link is compared as that
    const root = resolve(workspace_root)
    const modules = projects->mapnew((_, dir) => resolve(dir))
        ->filter((_, dir) => (dir ==# root || stridx(dir, root .. '/') == 0) && filereadable(dir .. '/pom.xml'))
    # the root module goes by the name of its directory
    const Relative = (path: string): string => path ==# root ? fnamemodify(root, ':t') : strpart(path, len(root) + 1)
    missing.modules = modules->copy()->filter((_, module) => LacksClasses(module))->map((_, module) => Relative(module))
    if empty(modules) || !executable('rg')
        Then(missing)
        return
    endif
    Search(root, (found) => {
        missing.mappers = WithoutImplementation(found, modules)->map((_, file) => Relative(file))
        Then(missing)
    })
enddef

def Complete(missing: dict<list<string>>): bool
    return empty(missing.modules) && empty(missing.mappers)
enddef

def Describe(missing: dict<list<string>>): string
    var parts: list<string> = []
    if !empty(missing.modules)
        parts->add('no class files in ' .. missing.modules->join(', '))
    endif
    if !empty(missing.mappers)
        const names = missing.mappers->mapnew((_, file) => fnamemodify(file, ':t:r'))
        const more = len(names) > named_max ? $' and {len(names) - named_max} more' : ''
        parts->add('no MapStruct implementation of ' .. names[: named_max - 1]->join(', ') .. more)
    endif
    return parts->join('; ')
enddef

def Alive(server: dict<any>, started: string): bool
    return get(server, 'running', false) && get(server, 'startupCheck', '') ==# started
enddef

# Run {Then} when jdtls has finished building: its build request answers at the end of the build.
def AfterBuild(server: dict<any>, started: string, Then: func())
    if Alive(server, started)
        server.rpc_a('java/buildWorkspace', false, (_, _, _) => Then())
    endif
enddef

# The directory of a project of jdtls. It writes the address as "file:/path/", which the LSP plugin does not
# read as a file: with three slashes it does.
export def ProjectDir(uri: string): string
    return lsp#util#LspUriToFile(uri->substitute('^file:/\+', 'file:///', ''))->substitute('/$', '', '')
enddef

def Reload(server: dict<any>, started: string, root: string, uris: list<string>, missing: dict<list<string>>)
    notify.Info($'jdtls: {Describe(missing)}: reloading the build configuration')
    # the end of the update is reported by jdtls (OnProjectStatus); the result is looked at anyway after a while
    var waiting = {done: false}
    const AfterUpdate = () => {
        if !waiting.done
            waiting.done = true
            AfterBuild(server, started, () => Look(server, started, root, 2))
        endif
    }
    server.startupCheckAfterUpdate = AfterUpdate
    timer_start(update_limit_ms, (_) => AfterUpdate())
    server.sendNotification('java/projectConfigurationsUpdate', {identifiers: uris->mapnew((_, uri) => ({uri: uri}))})
enddef

# What follows from a look. {round}: 0 the first look, 1 the second one (it acts), 2 after the reload.
def Judge(server: dict<any>, started: string, root: string, round: number, uris: list<string>, missing: dict<list<string>>)
    if !Alive(server, started)
        return
    endif
    if Complete(missing)
        if round == 2
            notify.Info('jdtls: the build output is complete again')
        endif
    elseif round == 0
        timer_start(recheck_ms, (_) => AfterBuild(server, started, () => Look(server, started, root, 1)))
    elseif round == 1
        Reload(server, started, root, uris, missing)
    else
        notify.Warn($'jdtls: still {Describe(missing)} after reloading the build configuration: see the errors of the build')
    endif
enddef

# {projects}: what jdtls answered when it was asked for its projects, their addresses.
def Scan(server: dict<any>, started: string, root: string, round: number, projects: any)
    const uris: list<string> = type(projects) == v:t_list ? projects : []
    Missing(root, uris->mapnew((_, uri) => ProjectDir(uri)), (missing) => Judge(server, started, root, round, uris, missing))
enddef

# A look: jdtls is asked for its projects, then their files are looked at. Its answer only starts that, through
# a timer: the LSP plugin drops an error inside the callback of an answer without a word.
def Look(server: dict<any>, started: string, root: string, round: number)
    if Alive(server, started)
        server.rpc_a('workspace/executeCommand', {command: 'java.project.getAll', arguments: []},
            (_, projects, _) => timer_start(0, (_) => Scan(server, started, root, round, projects)))
    endif
enddef

# {root}: the workspace root of the server.
export def OnReady(server: dict<any>, root: string)
    if !get(g:, 'java_startup_check', true) || empty(root)
        return
    endif
    # one check per start: a restarted server is another job
    const started = string(get(server, 'job', ''))
    if get(server, 'startupCheck', '') ==# started
        return
    endif
    server.startupCheck = started
    server.startupCheckAfterUpdate = null_function
    timer_start(settle_ms, (_) => AfterBuild(server, started, () => Look(server, started, root, 0)))
enddef

export def OnProjectStatus(server: dict<any>)
    const AfterUpdate: func = get(server, 'startupCheckAfterUpdate', null_function)
    if AfterUpdate != null_function
        server.startupCheckAfterUpdate = null_function
        AfterUpdate()
    endif
enddef