vim9script
# The Spring Boot language server beside jdtls (JavaHello/spring-boot.nvim in the Neovim config): completion,
# hover and validation in application.properties / application.yml, and Spring-aware diagnostics in Java.
#
# • Enabled — this Vim is in a Spring Boot project and the server is installed
# • Server — the definition of the server for the LSP plugin
# • Bundles — the jars jdtls has to load to answer the Spring server
# • JdtlsHandlers — the request of jdtls this client answers for it
# • OnJdtlsReady — jdtls is up: what the Spring server asked before is handed on
# • OnServerAttached — the Spring server is up: what jdtls announced before is handed on
# • ConfigFileType — the file type of a Spring configuration file, '' for any other file
# • HasSpringBoot — a directory whose build files name Spring Boot
#
# The server knows nothing about Java on its own: it asks the client, and the client asks jdtls (with the
# extension jars of the same package loaded). That is the bridge here, all of it asynchronous:
#   jdtls --workspace/executeClientCommand "vscode-spring-boot.ls.start" (a Spring Boot project is there)--> client
#       --sts.vscode-spring-boot.enableClasspathListening--> Spring server
#   Spring server --sts/addClasspathListener--> client --sts.java.addClasspathListener--> jdtls
#   jdtls --workspace/executeClientCommand (class path of a project)--> client --workspace/executeCommand--> Spring server
#   Spring server --sts/javaType, sts/javadoc, ...--> client --sts.java.type, ...--> jdtls
#
# A configuration file gets a file type of its own, named like the language id the server expects
# ("spring-boot-properties-yaml", "spring-boot-properties"): the LSP plugin sends the file type as the id, and
# only the Spring server is registered for it. ftplugin/ makes such a buffer behave as YAML / properties.
#
# The server and the jars are the ones Mason installed for Neovim (vscode-spring-boot-tools).
# g:java_spring_boot = false switches all of it off.

import autoload 'modules/java/jdtls.vim'

const mason_share = expand('~/.local/share/nvim/mason/share/vscode-spring-boot-tools')
const server_jar = mason_share .. '/language-server.jar'
const java_bin = expand('~/.sdkman/candidates/java/current/bin/java')
const log_file = g:vim_state_dir .. '/spring-boot-ls.log'
# of the jars of the package, the ones jdtls loads as extensions
const jdtls_bundles = ['io.projectreactor.reactor-core.jar', 'org.reactivestreams.reactive-streams.jar', 'jdt-ls-commons.jar',
    'jdt-ls-extension.jar', 'sts-gradle-tooling.jar']
const build_files = ['pom.xml', 'build.gradle', 'build.gradle.kts']
const spring_markers = '\Cspring-boot\|springframework\.boot'
const ignored_dirs = ['target', 'build', 'node_modules', 'out', 'bin']
const max_depth = 3
const max_build_files = 50
export const yaml_filetype = 'spring-boot-properties-yaml'
export const properties_filetype = 'spring-boot-properties'

# Requests of the Spring server that jdtls answers, and the command of jdtls for each.
const jdtls_commands = {
    'sts/javaType': 'sts.java.type',
    'sts/javadocHoverLink': 'sts.java.javadocHoverLink',
    'sts/javaLocation': 'sts.java.location',
    'sts/javadoc': 'sts.java.javadoc',
    'sts/javaSearchTypes': 'sts.java.search.types',
    'sts/javaSearchPackages': 'sts.java.search.packages',
    'sts/javaSubTypes': 'sts.java.hierarchy.subtypes',
    'sts/javaSuperTypes': 'sts.java.hierarchy.supertypes',
    'sts/javaCodeComplete': 'sts.java.code.completions',
    'sts/project/gav': 'sts.project.gav',
}
# The server gives up on a class path listener after 10 seconds; jdtls only gets to the command when its
# project import is done, which can take longer. The bare answer is enough, the listener is registered anyway.
const listener_answer_ms = 8000
# The settings are sent again once the class path events of a burst have gone quiet: with its projects known
# the server then indexes them from source. Twice at most: later bursts (a changed pom.xml) index anyway.
const settle_ms = 1500
const max_settings_pushes = 2

# The settings of the Eclipse client, and on top of them the ones of the Neovim config.
const settings = {
    'boot-java': {
        jpql: true,
        'support-spring-xml-config': {on: false, 'scan-folders': 'src/main', hyperlinks: true, 'content-assist': true},
        'scan-java-test-sources': {on: false},
        'modulith-project-tracking': true,
        java: {
            'beans-structure-tree': true,
            reconcilers: true,
            completions: {'inject-bean': true},
            'codelens-over-query-methods': true,
            'codelens-web-configs-on-controller-classes': true,
        },
        'code-action': {'data-query-multiline': false},
        properties: {completions: {'elide-prefix': false}},
        cron: {'inlay-hints': true},
        # the version check fetches https://api.spring.io/projects at every start and fails behind the proxy
        validation: {java: {'version-validation': 'OFF'}},
    },
    'spring-boot': {
        ls: {
            problem: {
                'application-properties': {PROP_UNKNOWN_PROPERTY: 'IGNORE'},
                'application-yaml': {
                    YAML_UNKNOWN_PROPERTY: 'IGNORE',
                    YAML_SHOULD_ESCAPE: 'IGNORE',
                    YAML_VALUE_TYPE_MISMATCH: 'IGNORE',
                    YAML_INVALID_BEAN_PROPERTY: 'IGNORE',
                },
                boot2: {
                    JAVA_PUBLIC_BEAN_METHOD: 'IGNORE',
                    MISSING_CONFIGURATION_ANNOTATION: 'IGNORE',
                    JAVA_CONSTRUCTOR_PARAMETER_INJECTION: 'IGNORE',
                    JAVA_AUTOWIRED_CONSTRUCTOR: 'IGNORE',
                    DOMAIN_ID_FOR_REPOSITORY: 'IGNORE',
                },
            },
        },
    },
}

# the Spring server, known from its first request
var boot_server: dict<any> = {}
# callback command ids the Spring server registered: jdtls sends its class path events under these names
var callbacks: dict<bool> = {}
# listeners the Spring server asked for before jdtls was up
var waiting_listeners: list<string> = []
var enabled_cache: dict<bool> = {}
var burst = {generation: 0, pushes: 0}
# jdtls has announced a Spring Boot project and the Spring server was not up yet to be told
var listening_wanted = false

# --- is this a Spring Boot project? ---------------------------------------------------------------------------

def MentionsSpringBoot(file: string): bool
    return readfile(file, '', 2000)->match(spring_markers) >= 0
enddef

# The build files of {root} and of its directories, a few levels down, name Spring Boot.
export def HasSpringBoot(root: string): bool
    if !isdirectory(root)
        return false
    endif
    var queue = [[root, 0]]
    var read = 0
    while !empty(queue) && read < max_build_files
        const [dir, depth] = queue->remove(0)
        for name in build_files
            const file = $'{dir}/{name}'
            if filereadable(file)
                read += 1
                if MentionsSpringBoot(file)
                    return true
                endif
            endif
        endfor
        if depth < max_depth
            var entries: list<string> = []
            try
                entries = readdir(dir, (name) => name !~# '^\.' && ignored_dirs->index(name) < 0 && isdirectory($'{dir}/{name}') ? 1 : 0)
            catch
                # a directory that cannot be listed is passed over
            endtry
            for entry in entries
                queue->add([$'{dir}/{entry}', depth + 1])
            endfor
        endif
    endwhile
    return false
enddef

export def Enabled(): bool
    if !get(g:, 'java_spring_boot', true) || !filereadable(server_jar)
        return false
    endif
    const root = jdtls.Root()
    if empty(root)
        return false
    endif
    if !enabled_cache->has_key(root)
        enabled_cache[root] = HasSpringBoot(root)
    endif
    return enabled_cache[root]
enddef

# application.yml, application-dev.yaml, bootstrap.properties, ...: by the name of the file itself.
export def ConfigFileType(path: string): string
    const name = fnamemodify(path, ':t')
    if name =~# '^\%(application\|bootstrap\).*\.ya\=ml$'
        return yaml_filetype
    elseif name =~# '^\%(application\|bootstrap\).*\.properties$'
        return properties_filetype
    endif
    return ''
enddef

export def Bundles(): list<string>
    return jdtls_bundles->mapnew((_, name) => $'{mason_share}/jdtls/{name}')->filter((_, jar) => filereadable(jar))
enddef

# --- the bridge -----------------------------------------------------------------------------------------------

# jdtls: the running one, or what a test put in its place.
def Jdt(): dict<any>
    return exists('g:java_spring_boot_test_jdtls') ? g:java_spring_boot_test_jdtls : jdtls.Running()
enddef

# The Spring server: known from its first request, else looked for among the servers of the loaded buffers.
def Boot(): dict<any>
    if !empty(boot_server)
        return boot_server
    endif
    for info in getbufinfo({bufloaded: 1})
        for server in lsp#buffer#BufLspServersGet(info.bufnr)
            if get(server, 'name', '') ==# 'spring-boot' && get(server, 'ready', false)
                boot_server = server
                return server
            endif
        endfor
    endfor
    return {}
enddef

# The start of the class path exchange: the Spring server is told to listen, and then asks for its listener.
def EnableClasspathListening()
    const boot = Boot()
    if empty(boot)
        listening_wanted = true
        return
    endif
    listening_wanted = false
    boot.rpc_a('workspace/executeCommand', {command: 'sts.vscode-spring-boot.enableClasspathListening', arguments: [true]}, (_, _, _) => 0)
enddef

# When Vim ends the LSP plugin asks every server to shut down and does not wait. The Spring server then stays
# for most of a minute (it only notices later that its parent is gone) with its gigabyte of heap. It has
# nothing to save: it is ended at once.
def EndServer()
    const job: any = get(boot_server, 'job', v:null)
    if type(job) == v:t_job && job_status(job) ==# 'run'
        job_stop(job, 'kill')
    endif
enddef

# In YAML the server puts the whole key of an item into its filterText ("server.address" for `address` under
# `server:`), and the completion of the LSP plugin keeps the items whose filterText begins with the word that
# is typed: none of them. What is typed is the beginning of the label, so the label is put there.
def FixCompletionItems(result: any)
    const items: any = type(result) == v:t_dict ? get(result, 'items', []) : result
    if type(items) != v:t_list
        return
    endif
    for item in items
        if type(item) == v:t_dict && item->has_key('filterText') && item->has_key('label')
            item.filterText = item.label
        endif
    endfor
enddef

def CompletionAnswered(Callback: func, server: dict<any>, result: any, rest: list<any>)
    FixCompletionItems(result)
    call(Callback, [server, result] + rest)
enddef

# In place of the request function of the Spring server object: a completion request gets its answer mended.
def RequestWithMendedCompletion(Original: func, method: string, params: any, Callback: func): number
    if method !=# 'textDocument/completion'
        return Original(method, params, Callback)
    endif
    return Original(method, params, (server, result, ...rest) => CompletionAnswered(Callback, server, result, rest))
enddef

# The Spring server is up (plugins/java.vim calls this when it attaches to a buffer).
export def OnServerAttached()
    const boot = Boot()
    if empty(boot)
        return
    endif
    if !get(boot, 'completionMended', false) && boot->has_key('rpc_a')
        boot.rpc_a = function(RequestWithMendedCompletion, [boot.rpc_a])
        boot.completionMended = true
    endif
    augroup JavaSpringBootServer
        autocmd!
        autocmd VimLeavePre * EndServer()
    augroup END
    if listening_wanted
        EnableClasspathListening()
    endif
enddef

def PushSettings(generation: number)
    if generation != burst.generation || empty(boot_server) || burst.pushes >= max_settings_pushes
        return
    endif
    burst.pushes += 1
    boot_server.sendNotification('workspace/didChangeConfiguration', {settings: settings})
enddef

# A class path event passed through: when no other follows for a while, the settings are sent.
def SettingsWhenSettled()
    if burst.pushes >= max_settings_pushes
        return
    endif
    burst.generation += 1
    const generation = burst.generation
    timer_start(settle_ms, (_) => PushSettings(generation))
enddef

def RegisterListener(jdt: dict<any>, id: string, Done: func)
    jdt.rpc_a('workspace/executeCommand', {command: 'sts.java.addClasspathListener', arguments: [id]}, (_, result, _) => Done(result))
enddef

# Answer {request} of {server} once: the first of the result and the time limit.
def AnswerOnce(state: dict<any>, server: dict<any>, request: dict<any>, result: any)
    if !state.answered
        state.answered = true
        server.sendResponse(request, result, {})
    endif
enddef

# "sts/addClasspathListener": jdtls is asked to report the class paths of its projects under the id.
def AddClasspathListener(boot: dict<any>, request: dict<any>)
    boot_server = boot
    const id: string = get(get(request, 'params', {}), 'callbackCommandId', '')
    if empty(id)
        boot.sendResponse(request, v:null, {})
        return
    endif
    callbacks[id] = true
    var state = {answered: false}
    timer_start(listener_answer_ms, (_) => AnswerOnce(state, boot, request, v:null))
    const jdt = Jdt()
    if empty(jdt)
        # jdtls is still starting: OnJdtlsReady() registers the listener
        waiting_listeners->add(id)
    else
        RegisterListener(jdt, id, (result) => AnswerOnce(state, boot, request, result))
    endif
enddef

def RemoveClasspathListener(boot: dict<any>, request: dict<any>)
    const id: string = get(get(request, 'params', {}), 'callbackCommandId', '')
    if callbacks->has_key(id)
        callbacks->remove(id)
    endif
    const jdt = Jdt()
    if empty(jdt) || empty(id)
        boot.sendResponse(request, v:null, {})
        return
    endif
    jdt.rpc_a('workspace/executeCommand', {command: 'sts.java.removeClasspathListener', arguments: [id]},
        (_, result, _) => boot.sendResponse(request, result, {}))
enddef

# The other requests carry the arguments jdtls needs: one command of jdtls each.
def Forward(command: string, boot: dict<any>, request: dict<any>)
    boot_server = boot
    const jdt = Jdt()
    if empty(jdt)
        boot.sendResponse(request, v:null, {})
        return
    endif
    jdt.rpc_a('workspace/executeCommand', {command: command, arguments: get(request, 'params', [])},
        (_, result, _) => boot.sendResponse(request, result, {}))
enddef

def Ignore(_server: dict<any>, _message: dict<any>)
enddef

# "workspace/executeClientCommand" of jdtls: a class path event for the Spring server goes on to it, and
# jdtls gets its answer. Any other command is not one of this client.
def ExecuteClientCommand(jdt: dict<any>, request: dict<any>)
    const params: dict<any> = get(request, 'params', {})
    const command: string = get(params, 'command', '')
    if command ==# 'vscode-spring-boot.ls.start'
        # jdtls has imported a Spring Boot project. In vscode this starts the Spring server; here it runs
        # already, or is about to, and has to be told to listen for class paths.
        EnableClasspathListening()
        jdt.sendResponse(request, v:null, {})
        return
    endif
    if !callbacks->has_key(command) || empty(boot_server)
        jdt.sendResponse(request, v:null, {code: -32601, message: $'Command {command} not supported on client'})
        return
    endif
    boot_server.rpc_a('workspace/executeCommand', {command: command, arguments: get(params, 'arguments', [])},
        (_, result, _) => jdt.sendResponse(request, result, {}))
    SettingsWhenSettled()
enddef

export def JdtlsHandlers(): dict<func>
    return {'workspace/executeClientCommand': ExecuteClientCommand}
enddef

# jdtls is up (plugins/java.vim calls this when it attaches): the listeners asked for before are registered.
export def OnJdtlsReady()
    const jdt = Jdt()
    if empty(jdt) || empty(waiting_listeners)
        return
    endif
    const ids = waiting_listeners
    waiting_listeners = []
    for id in ids
        RegisterListener(jdt, id, (_) => 0)
    endfor
enddef

# --- the server -------------------------------------------------------------------------------------------------

def RequestHandlers(): dict<func>
    var handlers: dict<func> = {
        'sts/addClasspathListener': AddClasspathListener,
        'sts/removeClasspathListener': RemoveClasspathListener,
    }
    for [method, command] in items(jdtls_commands)
        handlers[method] = function(Forward, [command])
    endfor
    return handlers
enddef

export def Server(): dict<any>
    const java = executable(java_bin) ? java_bin : 'java'
    return {
        name: 'spring-boot',
        filetype: ['java', yaml_filetype, properties_filetype],
        path: java,
        # web-application-type=NONE, as the vscode client starts it: without it the server opens a port for its
        # embedded MCP server (an experimental feature that is off in vscode)
        args: ['-XX:TieredStopAtLevel=1', '-Xmx1G', '-XX:+UseZGC', '-Dsts.lsp.client=vscode', '-Dsts.log.file=' .. log_file,
            '-Dspring.profiles.active=file-logging', '-Dlogging.file.name=' .. log_file, '-Dlogging.level.root=warn',
            '-Dspring.main.web-application-type=NONE', '-jar', resolve(server_jar)],
        rootSearch: ['.git', 'mvnw', 'gradlew'],
        # Not a field of the protocol: by it the server decides to offer "workspace/executeCommand" at all, and
        # without that it fails while it initializes (its class path events arrive as such commands).
        clientCapabilities: {workspace: {executeCommand: {value: true}}},
        # the class paths come from jdtls, not from a scan of its own; the folders as an array of addresses,
        # the shape the vscode client sends
        initializationOptions: {enableJdtClasspath: false, workspaceFolders: [lsp#util#LspFileToUri(jdtls.Root())]},
        workspaceConfig: settings,
        # jdtls is defined first and stays the one for a Java buffer; what both would draw is left to it
        features: {inlayHint: false, documentHighlight: false, semanticTokens: false, codeLens: false},
        customRequestHandlers: RequestHandlers(),
        customNotificationHandlers: {
            'sts/progress': Ignore,
            'sts/highlight': Ignore,
            'sts/moveCursor': Ignore,
            'sts/didChangeSymbols': Ignore,
            'sts/liveprocess/connected': Ignore,
            'sts/liveprocess/disconnected': Ignore,
            'sts/liveprocess/updated': Ignore,
            'sts/liveprocess/gcpauses/metrics/updated': Ignore,
            'sts/liveprocess/memory/metrics/updated': Ignore,
        },
    }
enddef

# What a test looks at.
export def State(): dict<any>
    return {callbacks: callbacks->keys()->sort(), waiting: waiting_listeners->copy(), pushes: burst.pushes, listening_wanted: listening_wanted}
enddef

export def ResetForTest()
    boot_server = {}
    callbacks = {}
    waiting_listeners = []
    enabled_cache = {}
    burst = {generation: 0, pushes: 0}
    listening_wanted = false
enddef