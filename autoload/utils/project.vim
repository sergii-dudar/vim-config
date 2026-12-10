vim9script
# Project detection: the same rules as lua/utils/project-util.lua and lua/utils/lang/lang-project.lua in the
# Neovim config.
#
# • IsMultifileProject — Vim was started without a file argument inside a "project" folder: restore the session
# • IsInitOpenTree — the same for opening the file tree at start
# • HasFileArgs — a file (not a directory) was given on the command line
# • GitRoot — top level of the git work tree that holds a path, '' outside git
# • Lang — main language of the working directory ('java', 'rust', 'go', ''), from root marker files
# • Excludes — fd / rg exclude globs for the pickers: common ones plus those of the project language

const multifile_project_dirs = ['dotfiles', 'git', 'work', 'nvim', '.tmux', 'personal', 'serhii.home', 'myforks', 'tools']
const init_open_tree_dirs = ['dotfiles', 'work', 'nvim', 'personal', 'serhii.home']

const lang_markers = [
    ['java', ['pom.xml', 'build.gradle', 'build.gradle.kts', 'settings.gradle', 'settings.gradle.kts']],
    ['rust', ['Cargo.toml']],
    ['go', ['go.mod']],
]

const exclude_common = ['.git', '.idea']
const exclude_by_lang = {
    java: [
        '**/target/classes', '**/target/test-classes', '**/target/maven-*', '**/target/surefire-reports',
        '**/target/failsafe-reports', '**/target/junit-report', '**/target/jacoco-output', '**/target/site',
        '**/target/.cache', '**/target/*.jar', '**/target/*.war', '**/target/*.ear', '.mvn',
        '**/.classpath', '**/.factorypath', '**/.project', '.settings',
    ],
    rust: ['**/target/debug', '**/target/release', '**/target/nextest', '**/target/doc'],
}

var lang_cache: dict<string> = {}

def HasDirSegment(path: string, dirs: list<string>): bool
    for segment in path->split('/')
        if dirs->index(segment) >= 0
            return true
        endif
    endfor
    return false
enddef

export def HasFileArgs(): bool
    for arg in argv()
        if !isdirectory(fnamemodify(arg, ':p'))
            return true
        endif
    endfor
    return false
enddef

def IsProjectStartup(dirs: list<string>): bool
    return HasDirSegment(getcwd(), dirs) && !HasFileArgs()
enddef

export def IsMultifileProject(): bool
    return IsProjectStartup(multifile_project_dirs)
enddef

export def IsInitOpenTree(): bool
    return IsProjectStartup(init_open_tree_dirs)
enddef

export def GitRoot(path: string = ''): string
    var dir = empty(path) ? getcwd() : fnamemodify(path, ':p')
    if !isdirectory(dir)
        dir = fnamemodify(dir, ':h')
    endif
    # without the slash a directory name ends with, the root itself excepted
    dir = dir->substitute('\(.\)/\+$', '\1', '')
    # The nearest directory upwards with a .git directory, or with the .git file of a worktree / submodule.
    # Looked for by hand: finddir() reads # % , [ { $ ' in the name of a directory as its own syntax.
    while true
        if isdirectory(dir .. '/.git') || filereadable(dir .. '/.git')
            return dir
        endif
        const parent = fnamemodify(dir, ':h')
        if parent ==# dir
            return ''
        endif
        dir = parent
    endwhile
    return ''
enddef

export def Lang(dir: string = ''): string
    const root = empty(dir) ? getcwd() : dir
    if lang_cache->has_key(root)
        return lang_cache[root]
    endif
    var lang = ''
    for [name, markers] in lang_markers
        for marker in markers
            if filereadable($'{root}/{marker}')
                lang = name
                break
            endif
        endfor
        if !empty(lang)
            break
        endif
    endfor
    # only a language that was found is remembered: the marker file can appear later (a new pom.xml)
    if !empty(lang)
        lang_cache[root] = lang
    endif
    return lang
enddef

export def Excludes(dir: string = ''): list<string>
    return exclude_common + get(exclude_by_lang, Lang(dir), [])
enddef