vim9script
# jdtls (the Eclipse Java language server) for yegappan/lsp: the part that nvim-jdtls and
# lua/plugins/editor/java/jdtls-config.lua play in the Neovim config.
#
# • Root — workspace root of the project of this Vim, '' when it was not started inside a Java project
# • Server — the server definition for the LSP plugin, {} without a root or without jdtls
# • Setup — register the commands jdtls leaves to the client (called once the LSP plugin is loaded)
# • OnAttach — keys of a Java buffer that jdtls is attached to
# • Goto — definition / type definition / implementation, also into the classes of libraries
# • ReadClassFile — fill a jdt:// buffer with the source jdtls has for a library class
# • IsOutside — a Java file outside the workspace root: it must not be sent to this jdtls
# • CacheDir — the -configuration / -data directories of a root
# • Settings — the `java.*` settings for a root (from java/jdtls-settings.json)
# • UpdateProjectConfig — re-import the build file of the current module, or of all modules
# • DebugPort — start a debug session inside jdtls and return the port its debug adapter listens on
# • ClassLocations — where classes are, by their fully qualified names: a file, or a jdt:// name for a library
# • CodeAction — the code actions of the exact selection (or the cursor): a menu, or one of them by its title;
#   with the problems of the cursor line, their fixes are among them
# • ClassFileHover / ClassFileReferences — hover and references for the cursor in a class file (jdt:// buffer)
# • QuickfixText — lines for a quickfix window that show the file of a library class instead of its address
# • Running — the jdtls server of this Vim when it runs, else {} (for the other Java modules)
# • Extract — extract the selection (or what is at the cursor) to a variable, a constant, a method
# • LineAction — apply a named action of the current line: missing imports, body block <-> expression, context
# • Compile — build the workspace (incremental or full)
# • Restart / WipeDataAndRestart — restart the server, optionally with a fresh workspace
#
# One jdtls per Vim, rooted at the project Vim was started in. The settings are the ones of the Neovim config:
# java/export-jdtls-settings.sh writes them to java/jdtls-settings.json. `let g:java_jdtls_debug = 1` before the
# server starts makes the LSP plugin log every message (/tmp/lsp-jdtls.log).

import autoload 'utils/notify.vim'
import autoload 'utils/project.vim'
import autoload 'utils/keys.vim'
import autoload 'modules/java/springboot.vim'
import autoload 'modules/java/mapstruct.vim'
import autoload 'modules/java/references.vim'
import autoload 'modules/java/startup.vim'

# The root is the nearest directory with a marker of the first group (the repository or build root); only when
# there is none, the nearest one with a build file. This keeps a multi-module build in one workspace.
const root_markers = [
    ['mvnw', 'gradlew', 'settings.gradle', 'settings.gradle.kts', '.git'],
    ['build.xml', 'pom.xml', 'build.gradle', 'build.gradle.kts'],
]
const maven_markers = ['pom.xml', 'mvnw']
const gradle_markers = ['build.gradle', 'build.gradle.kts', 'settings.gradle', 'settings.gradle.kts', 'gradlew']

# The heap ceiling and GC options of the Neovim config (the launcher itself passes -Xms1G).
const jvm_args = [
    '-Xmx8g',
    '-XX:+UseStringDeduplication',
    '-XX:G1PeriodicGCInterval=300000',
    '-XX:MetaspaceSize=256m',
    '-XX:ReservedCodeCacheSize=512m',
]

const settings_file = g:vim_config_dir .. '/java/jdtls-settings.json'
const lombok_jar = expand('~/.local/share/nvim/mason/share/jdtls/lombok.jar')
const debug_plugin_dir = expand('~/.local/share/nvim/mason/share/java-debug-adapter')
const cache_home = (empty($XDG_CACHE_HOME) ? expand('~/.cache') : $XDG_CACHE_HOME) .. '/vim/jdtls'

# Result of "java/buildWorkspace".
const build_status = {0: 'failed', 1: 'succeeded', 2: 'finished with errors', 3: 'cancelled'}

var root_cache: dict<string> = {}
# The root the server of this Vim was registered for: from then on that is the project, wherever the working
# directory goes (a picker changes it, lazygit does).
var server_root = ''

# The running server: buffers of library classes are not attached to it by the LSP plugin (it skips names that
# look like URLs), so their requests are sent through this reference.
var jdtls_server: dict<any> = {}

def HasAny(dir: string, names: list<string>): bool
    return names->indexof((_, name) => !empty(glob($'{dir}/{name}', true))) >= 0
enddef

# Nearest ancestor of {start} (itself included) that holds one of {markers}.
def Nearest(start: string, markers: list<string>): string
    var dir = start
    while true
        if HasAny(dir, markers)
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

# The root of {dir}. Without it: the root of the project of this Vim, which is the one jdtls was registered
# for, and before that the root of the working directory.
export def Root(dir: string = ''): string
    if empty(dir) && !empty(server_root)
        return server_root
    endif
    const start = empty(dir) ? getcwd() : dir
    if root_cache->has_key(start)
        return root_cache[start]
    endif
    var root = Nearest(start, root_markers[0])
    if empty(root) || project.Lang(root) != 'java'
        # a repository root without a build file is not a Java project: look for a build file instead
        root = Nearest(start, root_markers[1])
    endif
    if !empty(root) && project.Lang(root) != 'java'
        root = ''
    endif
    # only a root that was found is remembered: a project can appear later (git clone, a new pom.xml)
    if !empty(root)
        root_cache[start] = root
    endif
    return root
enddef

# `<basename>-<8 hex of sha256(root)>`: two clones of one repository must never share a workspace.
export def CacheDir(root: string): string
    return $'{cache_home}/{fnamemodify(root, ":t")}-{sha256(root)[: 7]}'
enddef

# "~" at the start of a string value is the home directory (the export writes it that way).
def ExpandHome(value: any): any
    if type(value) == v:t_string
        return value =~# '^\~/' ? expand('~') .. value[1 :] : value
    elseif type(value) == v:t_dict
        return value->mapnew((_, item) => ExpandHome(item))
    elseif type(value) == v:t_list
        return value->mapnew((_, item) => ExpandHome(item))
    endif
    return value
enddef

# The Maven and Gradle importers are enabled only for the build tool present at the root: with both on,
# Buildship boots inside jdtls for every Maven project. A root without a build file keeps both.
export def Settings(root: string): dict<any>
    if !filereadable(settings_file)
        return {}
    endif
    var settings: dict<any> = ExpandHome(json_decode(readfile(settings_file)->join("\n")))
    const maven = HasAny(root, maven_markers)
    const gradle = HasAny(root, gradle_markers)
    if maven || gradle
        settings.java = get(settings, 'java', {})
        settings.java.import = get(settings.java, 'import', {})
        settings.java.import.maven = get(settings.java.import, 'maven', {})->extend({enabled: maven})
        settings.java.import.gradle = get(settings.java.import, 'gradle', {})->extend({enabled: gradle})
    endif
    return settings
enddef

# Extensions jdtls loads at start: the java-debug plugin (the debugger attaches through jdtls). Mason keeps a
# versioned and an unversioned copy of the jar: one of them, or jdtls refuses both.
def Bundles(): list<string>
    const versioned = glob(debug_plugin_dir .. '/com.microsoft.java.debug.plugin-*.jar', false, true)
    if !empty(versioned)
        return [versioned[-1]]
    endif
    const plain = debug_plugin_dir .. '/com.microsoft.java.debug.plugin.jar'
    return filereadable(plain) ? [plain] : []
enddef

def OnStatus(server: dict<any>, reply: dict<any>)
    const type = get(get(reply, 'params', {}), 'type', '')
    if type ==# 'ServiceReady'
        notify.Info('jdtls is ready')
        # is the build output there? (classes, the implementations of MapStruct mappers)
        startup.OnReady(server, Root())
    elseif type ==# 'ProjectStatus'
        startup.OnProjectStatus(server)
    endif
enddef

def Ignore(_server: dict<any>, _reply: dict<any>)
enddef

export def Server(): dict<any>
    const root = Root()
    const launcher = exepath('jdtls')
    if empty(root) || empty(launcher)
        return {}
    endif
    server_root = root
    const cache = CacheDir(root)
    const settings = Settings(root)
    var args = jvm_args->mapnew((_, arg) => '--jvm-arg=' .. arg)
    if filereadable(lombok_jar)
        args->insert('--jvm-arg=-javaagent:' .. lombok_jar)
    endif
    # the markers that exist at the root: the LSP plugin takes the nearest directory with one of them
    const first = root_markers[0]->copy()->filter((_, name) => !empty(glob($'{root}/{name}', true)))
    const present = empty(first) ? root_markers[1]->copy()->filter((_, name) => !empty(glob($'{root}/{name}', true))) : first
    # In a Spring Boot project jdtls also loads the extensions the Spring language server talks to, and its
    # requests to run a command of the client carry the class paths for that server.
    const spring = springboot.Enabled()
    return {
        name: 'jdtls',
        filetype: ['java'],
        path: launcher,
        args: args + ['-configuration', cache .. '/config', '-data', cache .. '/workspace'],
        rootSearch: present->mapnew((_, name) => isdirectory($'{root}/{name}') ? name .. '/' : name),
        # The settings go both ways, as in the Neovim config: delivered only by didChangeConfiguration,
        # `java.format.settings.url` makes jdtls run a clean build at every start.
        initializationOptions: {
            bundles: Bundles() + (spring ? springboot.Bundles() : []),
            settings: settings,
            extendedClientCapabilities: {classFileContentsSupport: true},
        },
        workspaceConfig: settings,
        # every message to and from the server, in /tmp/lsp-jdtls.log
        debug: get(g:, 'java_jdtls_debug', false) ? true : false,
        customNotificationHandlers: {
            'language/status': OnStatus,
            'language/progressReport': Ignore,
            'language/actionableNotification': Ignore,
            'language/eventNotification': Ignore,
        },
        customRequestHandlers: spring ? springboot.JdtlsHandlers() : {},
    }
enddef

# jdtls sends some code actions as a command for the client: the edit is in the arguments.
def ApplyWorkspaceEdit(command: dict<any>)
    for edit in get(command, 'arguments', [])
        lsp#textedit#ApplyWorkspaceEdit(edit)
    endfor
enddef

export def Setup()
    g:LspRegisterCmdHandler('java.apply.workspaceEdit', ApplyWorkspaceEdit)
enddef

# {path}: a buffer name. Class files of libraries (jdt://) belong to the server; so does every file under the
# root. Anything else is a Java file of another project.
export def IsOutside(path: string): bool
    if empty(path) || path =~# '^\a\+://'
        return false
    endif
    const root = Root()
    return empty(root) || stridx(fnamemodify(path, ':p'), root .. '/') != 0
enddef

# The keys that end here are global: without a Java file the LSP plugin is not even loaded.
def Client(): dict<any>
    const server = exists('g:loaded_lsp') ? lsp#buffer#CurbufGetServerByName('jdtls') : {}
    if empty(server)
        notify.Warn('jdtls is not attached to this buffer')
    endif
    return server
enddef

def IsClassFile(name: string): bool
    return name =~# '^jdt://'
enddef

# Locations of a "textDocument/<method>" reply as quickfix items. The reply is a Location, a list of them, or a
# list of LocationLinks; a jdt:// uri is kept as it is and becomes the name of the class file buffer.
def Locations(result: any): list<dict<any>>
    var items: list<dict<any>> = []
    for location in type(result) == v:t_list ? result : (empty(result) ? [] : [result])
        const uri: string = get(location, 'uri', get(location, 'targetUri', ''))
        const range: dict<any> = get(location, 'range', get(location, 'targetSelectionRange', {}))
        if empty(uri)
            continue
        endif
        const start = get(range, 'start', {line: 0, character: 0})
        items->add({
            filename: IsClassFile(uri) ? uri : lsp#util#LspUriToFile(uri),
            lnum: start.line + 1,
            col: start.character + 1,
        })
    endfor
    return items
enddef

def Jump(item: dict<any>)
    # so that <C-o> comes back to where the jump started
    normal! m'
    if item.filename !=# expand('%:p') && item.filename !=# bufname()
        execute 'edit' fnameescape(item.filename)
    endif
    setcursorcharpos(item.lnum, item.col)
    normal! zz
enddef

# {method}: 'definition', 'declaration', 'typeDefinition' or 'implementation'. One location: jump there. Several:
# the quickfix list.
export def Goto(method: string)
    # in a mapper, on a path of @Mapping(target = "…", source = "…"): the member the path names
    if method ==# 'definition' && expand('%:t') =~# 'Mapper\.java$' && stridx(getline('.'), '"') >= 0 && mapstruct.GotoPathItem()
        return
    endif
    const class_file = IsClassFile(bufname())
    const server = class_file ? jdtls_server : lsp#buffer#CurbufGetServerByName('jdtls')
    if empty(server) || !get(server, 'running', false)
        notify.Warn('jdtls is not running')
        return
    endif
    listener_flush()
    # in a class file the uri is the buffer name; the plugin would turn it into a file:// uri
    const params = class_file
        ? {textDocument: {uri: bufname()}, position: server.getPosition(false)}
        : server.getTextDocPosition(false)
    const reply = server.rpc('textDocument/' .. method, params)
    # not a constant: LineTexts() adds the text of the lines
    var items = Locations(get(reply, 'result', []))
    if empty(items)
        notify.Info($'No {method} found')
    elseif len(items) == 1
        Jump(items[0])
    else
        LineTexts(items)
        setqflist([], ' ', {title: $'{method}: {expand("<cword>")}', items: items, quickfixtextfunc: QuickfixText})
        botright copen
    endif
enddef

# --- inside a class file -----------------------------------------------------------------------------------------
# The LSP plugin does not attach to a jdt:// buffer (to it that is a remote file). The requests of such a buffer
# are sent from here: goto (above), hover, references.

# The lines of a quickfix window: "<file>|<line>| <text>". The name of a library class is a jdt:// address that
# would fill the whole line: its file name is shown instead. For the `quickfixtextfunc` of a list.
export def QuickfixText(info: dict<any>): list<string>
    const items = getqflist({id: info.id, items: 1}).items
    var lines: list<string> = []
    # both ends count: range(0, 2) is [0, 1, 2]
    for index in range(info.start_idx - 1, info.end_idx - 1)
        const item = items[index]
        const name = bufname(item.bufnr)
        const label = IsClassFile(name) ? matchstr(name, '^jdt://contents/[^/]*/[^/]*/\zs[^?]*') : fnamemodify(name, ':.')
        lines->add($'{label}|{item.lnum}| {item.text}')
    endfor
    return lines
enddef

export def Running(): dict<any>
    return !empty(jdtls_server) && get(jdtls_server, 'running', false) ? jdtls_server : {}
enddef

# The current buffer is a class file and jdtls can be asked about it.
def ClassFileReady(): bool
    if !IsClassFile(bufname())
        return false
    endif
    if empty(jdtls_server) || !get(jdtls_server, 'running', false)
        notify.Warn('jdtls is not running')
        return false
    endif
    return true
enddef

def ClassFileParams(): dict<any>
    return {textDocument: {uri: bufname()}, position: jdtls_server.getPosition(false)}
enddef

export def ClassFileHover()
    if !ClassFileReady()
        return
    endif
    const reply = jdtls_server.rpc('textDocument/hover', ClassFileParams())
    # the popup of the LSP plugin, with its rendering of Markdown
    lsp#hover#HoverReply(jdtls_server, get(reply, 'result', {}), get(reply, 'error', {}))
enddef

# The text of a quickfix line: the line of the file, for files that can be read from disk.
def LineTexts(items: list<dict<any>>)
    var files: dict<list<string>> = {}
    for item in items
        const name: string = item.filename
        if IsClassFile(name)
            continue
        endif
        if !files->has_key(name)
            files[name] = filereadable(name) ? readfile(name) : []
        endif
        item.text = get(files[name], item.lnum - 1, '')->trim()
    endfor
enddef

# Into the quickfix list: the class files of libraries and the files of the project.
export def ClassFileReferences()
    if !ClassFileReady()
        return
    endif
    const word = expand('<cword>')
    const reply = jdtls_server.rpc('textDocument/references', ClassFileParams()->extend({context: {includeDeclaration: true}}))
    const result = get(reply, 'result', [])
    if empty(Locations(result))
        notify.Info($'No references to {word} found')
        return
    endif
    QuickfixLocations(result, $'references: {word}')
enddef

# Locations of a reply into the quickfix list: the class files of libraries and the files of the project.
export def QuickfixLocations(result: any, title: string)
    # not a constant: LineTexts() adds the text of the lines
    var items = Locations(result)
    LineTexts(items)
    setqflist([], ' ', {title: title, items: items, quickfixtextfunc: QuickfixText})
    botright copen
enddef

def MapGoto()
    nnoremap <buffer> <silent> gd <ScriptCmd>Goto('definition')<CR>
    nnoremap <buffer> <silent> gD <ScriptCmd>Goto('declaration')<CR>
    nnoremap <buffer> <silent> gy <ScriptCmd>Goto('typeDefinition')<CR>
    nnoremap <buffer> <silent> gI <ScriptCmd>Goto('implementation')<CR>
enddef

# --- code actions on an exact range ---------------------------------------------------------------------------
# The LSP plugin asks for the actions of whole lines (from the cursor to the end of the line). The refactorings
# of jdtls — extract variable, constant, method — are about one expression: the selection itself is sent. And
# what jdtls offers at one place (a lambda body as block or expression, a method reference) it offers for the
# cursor alone, not for the rest of the line: the cursor is sent, as Neovim does it.

# Titles of jdtls (patterns) for Extract() and LineAction().
const extract_actions = {
    variable: '^Extract to local variable (replace all occurrences)$',
    constant: '^Extract to constant$',
    method: '^Extract to method$',
}
# 'context': the first of these that jdtls offers on the line (the list of the Neovim config)
const context_actions = [
    'Add all missing imports',
    'Convert to static import (replace all occurrences)',
    'Correct package declaration',
    'Rename file to',
    'Convert to method reference',
    'Convert to lambda expression',
    'Change body block to expression',
    'Change body expression to block',
    "Change type of '",
    "Create method '",
    'Add unimplemented methods',
    'Remove all unused imports',
]
const line_actions = {
    imports: '^Add all missing imports$',
    body: '^Change body \%(expression to block\|block to expression\)$',
    context: '^\%(' .. context_actions->mapnew((_, name) => escape(name, '.*[]~\'))->join('\|') .. '\)',
}

# LSP position of a byte column of a line: jdtls counts UTF-16 units.
def Position(lnum: number, byte_col: number): dict<number>
    return {line: lnum - 1, character: strutf16len(strpart(getline(lnum), 0, byte_col - 1))}
enddef

# {visual}: called from visual mode, the range is the selection. Else it is the cursor.
def ActionRange(visual: bool): dict<any>
    if !visual
        const cursor = Position(line('.'), col('.'))
        return {start: cursor, end: cursor}
    endif
    # leaving visual mode sets the marks of the selection and what kind of selection it was
    execute "normal! \<Esc>"
    const first = getpos("'<")
    const last = getpos("'>")
    if visualmode() ==# 'V'
        return {start: Position(first[1], 1), end: Position(last[1], col([last[1], '$']))}
    endif
    # the end of a range is behind its last character
    const last_char = strpart(getline(last[1]), last[2] - 1)->strcharpart(0, 1)
    return {start: Position(first[1], first[2]), end: Position(last[1], last[2] + len(last_char))}
enddef

# The problems jdtls reported for the cursor line, as it sent them (the LSP plugin keeps their positions in
# characters of the buffer).
def LineDiagnostics(server: dict<any>): list<dict<any>>
    var diagnostics: list<dict<any>> = lsp#diag#GetDiagsByLine(bufnr(), line('.'), server)->deepcopy()
    if server.needOffsetEncoding
        for diagnostic in diagnostics
            server.encodeRange(bufnr(), diagnostic.range)
        endfor
    endif
    return diagnostics
enddef

# {title}: a pattern; the first action whose title matches is applied. Without it: a menu of all actions.
# {visual}: for the selection (the caller is a visual mode mapping). {of_line}: the problems of the cursor
# line go along, so that their fixes (a missing import, a method to create) are among the actions.
export def CodeAction(title: string = '', visual: bool = false, of_line: bool = false)
    const server = Client()
    if empty(server)
        return
    endif
    # the server must have the text as it is now: the LSP plugin hands changes over before a redraw
    listener_flush()
    const reply = server.rpc('textDocument/codeAction', {
        textDocument: {uri: lsp#util#LspFileToUri(expand('%:p'))},
        range: ActionRange(visual),
        context: {diagnostics: of_line ? LineDiagnostics(server) : [], triggerKind: 1},
    })
    const actions: any = get(reply, 'result', [])
    if type(actions) != v:t_list || empty(actions)
        notify.Info('jdtls has no code action here')
        return
    endif
    if !empty(title) && actions->indexof((_, action) => get(action, 'title', '') =~# title) < 0
        notify.Info(of_line ? 'jdtls does not offer this at the cursor' : 'jdtls does not offer this here (select the expression first)')
        return
    endif
    lsp#codeaction#ApplyCodeAction(server, actions, empty(title) ? '' : '/' .. title)
enddef

# {kind}: 'variable' (all occurrences), 'constant' or 'method'; {visual}: of the selection.
export def Extract(kind: string, visual: bool = false)
    CodeAction(extract_actions[kind], visual)
enddef

# An action of the cursor or of a problem of its line (a missing import, a method to create). {name}:
# 'imports', 'body' (expression <-> block) or 'context' (the first one of the list that jdtls offers).
#
# Not through :LspCodeAction of the LSP plugin: it asks for the rest of the line, where jdtls does not offer
# what belongs to one place, and in the argument of that command Vim takes the backslash off every `\|`, so
# that a pattern with alternatives matches no title.
export def LineAction(name: string)
    CodeAction(line_actions[name], false, true)
enddef

# "workspace/configuration" for jdtls. When it writes code itself (an extracted variable, generated getters) it
# asks for two values, java.format.insertSpaces and java.format.tabSize: the answer is how the current buffer is
# indented, as nvim-jdtls does it. The LSP plugin can only answer with sections that are dictionaries, and
# without an answer jdtls indents with tabs. Everything else goes to the function of the plugin.
def WorkspaceConfig(Original: func, item: dict<any>): any
    const section = get(item, 'section', '')
    if section ==# 'java.format.insertSpaces'
        return &expandtab
    elseif section ==# 'java.format.tabSize'
        return shiftwidth()
    endif
    return Original(item)
enddef

export def OnAttach()
    const server = lsp#buffer#CurbufGetServerByName('jdtls')
    if empty(server)
        return
    endif
    jdtls_server = server
    if !get(server, 'indentConfigAnswered', false) && server->has_key('workspaceConfigGet')
        server.workspaceConfigGet = function(WorkspaceConfig, [server.workspaceConfigGet])
        server.indentConfigAnswered = true
    endif
    MapGoto()
    # references that know MapStruct, searched in the project only; with a wider scope: all (the libraries too),
    # main (the libraries, no tests)
    nnoremap <buffer> <silent> gr <ScriptCmd>references.References()<CR>
    nnoremap <buffer> <silent> gR <ScriptCmd>references.References('all')<CR>
    nnoremap <buffer> <silent> gM <ScriptCmd>references.References('main')<CR>
    # instead of the key of plugins/lsp.vim: the actions of the selection itself, not of its lines
    xnoremap <buffer> <silent> <leader>ca <ScriptCmd>CodeAction('', true)<CR>
enddef

# The BufReadCmd of jdt://* buffers: the source (attached or decompiled) of a library class, read-only.
export def ReadClassFile()
    const uri = expand('<amatch>')
    setlocal buftype=nofile bufhidden=hide noswapfile
    if empty(jdtls_server) || !get(jdtls_server, 'running', false)
        setline(1, '// jdtls is not running: the class file cannot be shown')
    else
        const reply = jdtls_server.rpc('java/classFileContents', {uri: uri})
        const content = get(reply, 'result', '')
        # lockmarks: a quickfix entry made for this buffer before it was read (a frame of a stack trace, one of
        # several definitions) keeps its line; the lines that arrive here would push it to the end
        lockmarks setline(1, empty(content) ? ['// jdtls has no source for this class'] : content->split("\n", true))
    endif
    setlocal nomodified nomodifiable readonly
    # the plain file type: no outside-file guard and no template for this buffer
    noautocmd setlocal filetype=java
    setlocal syntax=java
    MapGoto()
    # the keys of plugins/lsp.vim, for a buffer the LSP plugin does not know
    nnoremap <buffer> <silent> K <ScriptCmd>ClassFileHover()<CR>
    nnoremap <buffer> <silent> <leader>k <ScriptCmd>ClassFileHover()<CR>
    nnoremap <buffer> <silent> gr <ScriptCmd>ClassFileReferences()<CR>
    nnoremap <buffer> <silent> gR <ScriptCmd>ClassFileReferences()<CR>
    nnoremap <buffer> <silent> <nowait> q <Cmd>bdelete<CR>
enddef

# The build file changed: jdtls re-reads it for the module of the current buffer (a Java file or the build
# file itself), or for every module with {all}.
export def UpdateProjectConfig(all: bool = false)
    const server = Client()
    if empty(server)
        return
    endif
    if &modified && expand('%:t') =~# '^\%(pom\.xml\|build\.gradle\%(\.kts\)\=\)$'
        silent update
    endif
    var uris = [lsp#util#LspFileToUri(expand('%:p'))]
    if all
        const projects = server.rpc('workspace/executeCommand', {command: 'java.project.getAll', arguments: []})
        uris = get(projects, 'result', uris)
    endif
    server.sendNotification('java/projectConfigurationsUpdate', {
        identifiers: uris->mapnew((_, uri) => ({uri: uri})),
    })
    notify.Info($'jdtls: updating the configuration of {all ? "all modules" : "this module"}')
enddef

# The symbol of {class_name} in a "workspace/symbol" reply: its file, or the jdt:// name of its class file.
def SymbolLocation(result: any, class_name: string): string
    if type(result) != v:t_list
        return ''
    endif
    const simple_name = class_name->substitute('^.*\.', '', '')
    const package_name = class_name =~# '\.' ? class_name->substitute('\.[^.]*$', '', '') : ''
    for symbol in result
        if get(symbol, 'name', '') ==# simple_name && get(symbol, 'containerName', '') ==# package_name
            const uri: string = get(get(symbol, 'location', {}), 'uri', '')
            if !empty(uri)
                return IsClassFile(uri) ? uri : lsp#util#LspUriToFile(uri)
            endif
        endif
    endfor
    return ''
enddef

# One class of ClassLocations(). It is asked by its qualified name, which is exact; for the classes of a project
# whose index is still being built jdtls answers that with nothing, so the simple name is asked next.
def AskLocation(state: dict<any>, class_name: string, query: string, Finish: func)
    jdtls_server.rpc_a('workspace/symbol', {query: query}, (_, result, _) => {
        const location = SymbolLocation(result, class_name)
        const simple_name = class_name->substitute('^.*\.', '', '')
        if empty(location) && query !=# simple_name
            AskLocation(state, class_name, simple_name, Finish)
            return
        endif
        if !empty(location)
            state.locations[class_name] = location
        endif
        state.pending -= 1
        if state.pending <= 0
            Finish()
        endif
    })
enddef

# Ask jdtls where {class_names} (fully qualified, top-level) are and call {Done} with a dictionary class ->
# file or jdt:// name. Classes it does not know are left out; without a running jdtls the dictionary is empty.
# The requests run side by side; {Done} is called once, after the last reply or after {limit_ms}.
export def ClassLocations(class_names: list<string>, Done: func, limit_ms: number = 5000)
    if empty(class_names) || empty(jdtls_server) || !get(jdtls_server, 'running', false)
        Done({})
        return
    endif
    var state = {pending: len(class_names), done: false, locations: {}}
    const Finish = () => {
        if !state.done
            state.done = true
            Done(state.locations)
        endif
    }
    for class_name in class_names
        AskLocation(state, class_name, class_name, Finish)
    endfor
    timer_start(limit_ms, (_) => Finish())
enddef

# 0 when jdtls is not running or runs without the java-debug plugin. Whatever the current buffer is: the
# debugger attaches when the JVM is up, some time after the key was pressed.
export def DebugPort(): number
    const server = Running()
    if empty(server)
        notify.Warn('jdtls is not running: the debugger of Java attaches through it')
        return 0
    endif
    const reply = server.rpc('workspace/executeCommand', {command: 'vscode.java.startDebugSession', arguments: []})
    const port: any = get(reply, 'result', 0)
    if type(port) != v:t_number || port <= 0
        notify.Warn('jdtls did not start a debug session (is the java-debug-adapter installed in Mason?)')
        return 0
    endif
    return port
enddef

export def Compile(full: bool = false)
    const server = Client()
    if empty(server)
        return
    endif
    notify.Info($'jdtls: {full ? "full" : "incremental"} build started')
    server.rpc_a('java/buildWorkspace', full, (_, result, _) => {
        # an error of the request has no result at all
        const succeeded = type(result) == v:t_number && result == 1
        const status = get(build_status, string(result), $'ended ({string(result)})')
        if succeeded
            notify.Info('jdtls: build ' .. status)
        else
            notify.Warn('jdtls: build ' .. status)
        endif
    })
enddef

export def Restart()
    if !empty(Client())
        execute 'LspServer restart'
    endif
enddef

def JavaBuffers(which: dict<any> = {}): list<number>
    return getbufinfo(which)->filter((_, info) => getbufvar(info.bufnr, '&filetype') ==# 'java')->mapnew((_, info) => info.bufnr)
enddef

# For a workspace that is out of step with the build (wiped ~/.m2, moved modules): throw its data away and let
# jdtls import the project again. {confirmed}: do not ask.
#
# As the restart of the LSP plugin goes, with the deletion in between: the Java buffers are taken from the
# server before it stops and given to the new one, which is told of every open file again. A server that is
# only stopped and started keeps none of them.
export def WipeDataAndRestart(confirmed: bool = false)
    const server = Client()
    if empty(server)
        return
    endif
    const cache = CacheDir(Root())
    if !confirmed && confirm($"Delete the jdtls workspace and restart?\n{cache}", "&Yes\n&No", 2) != 1
        return
    endif
    for buf in JavaBuffers()
        lsp#lsp#RemoveFile(buf)
    endfor
    # a Java file that is opened meanwhile must not start the server before its workspace is gone
    server.stoppedByUser = true
    server.stopServer(() => {
        delete(cache, 'rf')
        server.stoppedByUser = false
        for buf in JavaBuffers({bufloaded: 1})
            lsp#lsp#AddFile(buf)
        endfor
        notify.Info('jdtls: workspace deleted, importing the project again')
    })
enddef