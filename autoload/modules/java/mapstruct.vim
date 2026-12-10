vim9script
# Completion of the paths in @Mapping(target = "…", source = "…") and of the constants in @ValueMapping
# (lua/modules/java/mapstruct in the Neovim config). The members of a type come from the same helper, the
# mapstruct-path-explorer server: a Java process that is started once per Vim, with the class path of the
# project from jdtls, and is asked over a Unix socket (one JSON object per line).
#
# • Source — the source of the completion menu (utils/completion.vim) for the paths of a mapper
# • OnTextChanged — opens that menu right after the quote that begins a path
# • Lookup — the items for a position, handed to a function
# • GotoPathItem — go to what the part of a path under the cursor names: a field, an accessor, a parameter
# • PathItemAt — the path up to the part under the cursor     • FindMember — where a class declares a member
# • AnnotationContext — the annotation string the cursor is in
# • MethodSignature — the mapper method an annotation belongs to
# • RequestParams — what the server is asked
# • Start / Stop / Restart / Status — the server
#
# What Vim has no tree-sitter for is read from the text: the annotation above the cursor and the declaration
# of the method below it. The types of that method are resolved by jdtls (goto definition); without jdtls by
# the imports of the file.
#
# g:java_mapstruct_jar — the server jar; g:java_mapstruct_classpath — a class path instead of the one of jdtls;
# g:java_mapstruct_debug — every request and answer goes to the log of the server (state directory). When the
# menu stays empty, :MapStructStatus says what went wrong last.

import autoload 'utils/notify.vim'
import autoload 'utils/completion.vim'
import autoload 'modules/java/jdtls.vim'
import autoload 'modules/java/staticimport.vim'

const jar_default = '~/tools/java-extensions/mapstruct/mapstruct-path-explorer-repo/target/mapstruct-path-explorer.jar'
const java_bin = expand('~/.sdkman/candidates/java/current/bin/java')
# a Unix socket path is short (104 bytes on macOS): the state directory can be too deep
const socket_path = $'/tmp/mapstruct-vim-{getpid()}.sock'
const log_file = g:vim_state_dir .. '/mapstruct-server.log'
const connect_timeout_ms = 10000
const request_timeout_ms = 5000
const heartbeat_ms = 10000
const types_ttl_seconds = 300
# logging back ends of the project must not meet the one of the server
const logging_jars = '\%(logback-core\|logback-classic\|log4j-slf4j\|log4j-to-slf4j\|slf4j-simple\|slf4j-jdk14\|slf4j-log4j\|slf4j-reload4j\|slf4j-jcl\|slf4j-nop\)'
const primitives = ['void', 'boolean', 'byte', 'short', 'char', 'int', 'long', 'float', 'double']
const not_sources = ['MappingTarget', 'Context', 'TargetType']
# the kinds of the server as kinds of the completion menu (utils/completion.vim), and the name of this source
const kinds = {FIELD: 'Field', GETTER: 'Field', SETTER: 'Field', PARAMETER: 'Variable'}
const source_name = 'MapStruct'
# how long the menu waits for the server
const source_wait_ms = 1500

# --- the server -------------------------------------------------------------------------------------------------

var server_job: job
var server_channel: channel
var connected = false
var starting = false
var start_waiters: list<func> = []
var pending: dict<func> = {}
var next_id = 0
var heartbeat_timer = 0

def JarPath(): string
    return expand(get(g:, 'java_mapstruct_jar', jar_default))
enddef

def ClassPath(): list<string>
    if exists('g:java_mapstruct_classpath')
        return g:java_mapstruct_classpath->copy()
    endif
    const server = lsp#buffer#CurbufGetServerByName('jdtls')
    if empty(server)
        return []
    endif
    var entries: list<string> = []
    for scope in ['runtime', 'test']
        const reply = server.rpc('workspace/executeCommand', {
            command: 'java.project.getClasspaths',
            arguments: [lsp#util#LspFileToUri(expand('%:p')), json_encode({scope: scope})],
        })
        const result: any = get(reply, 'result', {})
        if type(result) == v:t_dict
            entries->extend(get(result, 'classpaths', [])->mapnew((_, path) => $'{path}'))
        endif
    endfor
    return entries->filter((_, path) => fnamemodify(path, ':t') !~# '^' .. logging_jars)->sort()->uniq()
enddef

def OnMessage(_channel: channel, message: string)
    var reply: dict<any> = {}
    Log('<- ' .. strpart(message, 0, 600))
    try
        reply = json_decode(message)
    catch
        return
    endtry
    const id = $'{get(reply, "id", "")}'
    if pending->has_key(id)
        const Callback: func = pending->remove(id)
        Callback(get(reply, 'result', {}), get(reply, 'error', ''))
    endif
enddef

def Disconnected()
    connected = false
    timer_stop(heartbeat_timer)
    # nobody answers what was asked
    const callbacks = pending->values()
    pending = {}
    for Callback in callbacks
        Callback({}, 'the MapStruct server is gone')
    endfor
enddef

# {Callback} is called with the result (a dictionary) and an error text ('' when there is none).
def Request(method: string, params: dict<any>, Callback: func)
    if !connected
        Callback({}, 'not connected')
        return
    endif
    next_id += 1
    const id = string(next_id)
    pending[id] = Callback
    Log('-> ' .. json_encode({id: next_id, method: method, params: params}))
    try
        ch_sendraw(server_channel, json_encode({id: next_id, method: method, params: params}) .. "\n")
    catch
        pending->remove(id)
        Disconnected()
        Callback({}, 'the MapStruct server does not take requests')
        return
    endtry
    timer_start(request_timeout_ms, (_) => RequestTimedOut(id))
enddef

def RequestTimedOut(id: string)
    if pending->has_key(id)
        const Callback: func = pending->remove(id)
        Callback({}, 'timeout')
    endif
enddef

def Ignore(_result: any, _error: string)
enddef

# The server takes one request at a time: no heartbeat while one is on its way, that one shows it is alive.
def Heartbeat(_timer: number)
    if connected && empty(pending)
        Request('heartbeat', {}, HeartbeatAnswered)
    endif
enddef

def HeartbeatAnswered(_result: any, error: string)
    if !empty(error)
        Disconnected()
    endif
enddef

def StartFinished(ok: bool)
    starting = false
    const waiters = start_waiters
    start_waiters = []
    for Waiter in waiters
        Waiter(ok)
    endfor
enddef

# The server makes its socket when it is up: looked for until it is there, then connected to.
def Connect(waited_ms: number)
    if job_status(server_job) !=# 'run'
        notify.Warn($'The MapStruct server did not start (log: {fnamemodify(log_file, ":~")})')
        StartFinished(false)
        return
    endif
    if getftype(socket_path) ==# 'socket'
        try
            server_channel = ch_open('unix:' .. socket_path, {mode: 'nl', callback: OnMessage, close_cb: (_) => Disconnected()})
            if ch_status(server_channel) ==# 'open'
                connected = true
                heartbeat_timer = timer_start(heartbeat_ms, Heartbeat, {repeat: -1})
                StartFinished(true)
                return
            endif
        catch
            # the socket is there but not listened on yet: once more
        endtry
    endif
    if waited_ms >= connect_timeout_ms
        notify.Warn('The MapStruct server does not answer')
        Stop()
        StartFinished(false)
        return
    endif
    timer_start(50, (_) => Connect(waited_ms + 50))
enddef

# Call {Done} with true when the server can be asked. It is started on first use.
export def Start(Done: func = null_function)
    var Callback: func = Done
    if Callback == null_function
        Callback = (_) => 0
    endif
    if connected
        Callback(true)
        return
    endif
    start_waiters->add(Callback)
    if starting
        return
    endif
    const jar = JarPath()
    if !filereadable(jar)
        notify.Warn($'MapStruct completion: no server jar at {fnamemodify(jar, ":~")}')
        StartFinished(false)
        return
    endif
    const java = executable(java_bin) ? java_bin : 'java'
    if !executable(java)
        StartFinished(false)
        return
    endif
    # Without the class path of the project the server knows no class of it, and it keeps the class path it
    # was started with: it is started once jdtls can tell.
    const classpath = ClassPath()
    if empty(classpath) && !exists('g:java_mapstruct_classpath')
        Problem('the class path of the project is not known yet: jdtls is not ready')
        StartFinished(false)
        return
    endif
    starting = true
    delete(socket_path)
    server_job = job_start([java, '-Dmapstruct.log.level=WARN', '-Dmapstruct.log.file=' .. log_file,
        '-cp', ([jar] + classpath)->join(':'), 'com.dsm.mapstruct.IpcServer', socket_path], {
        out_io: 'null',
        err_io: 'null',
        stoponexit: 'term',
    })
    augroup JavaMapStructServer
        autocmd!
        autocmd VimLeavePre * Stop()
    augroup END
    Connect(0)
enddef

export def Stop()
    if connected
        try
            ch_sendraw(server_channel, json_encode({id: 0, method: 'shutdown', params: {}}) .. "\n")
        catch
        endtry
    endif
    Disconnected()
    if job_status(server_job) ==# 'run'
        job_stop(server_job)
    endif
    delete(socket_path)
enddef

# With the class path as it is now (after a dependency was added, or a class of another module was built).
export def Restart()
    Stop()
    Start((ok) => notify.Info(ok ? 'MapStruct server: started again' : 'MapStruct server: not started'))
enddef

export def Status()
    notify.Info((connected ? $'MapStruct server: running, socket {socket_path}' : 'MapStruct server: not running')
        .. (empty(last_problem) ? '' : "\nLast problem: " .. last_problem))
enddef

# Why the last completion that came to nothing did so, for :MapStructStatus: no popup is the only other sign.
var last_problem = ''

def Problem(text: string)
    last_problem = $'{strftime("%H:%M:%S")} {text}'
    Log('problem: ' .. text)
enddef

# With g:java_mapstruct_debug: what is asked and answered, in the log of the server.
def Log(text: string)
    if get(g:, 'java_mapstruct_debug', false)
        writefile([$'{strftime("%H:%M:%S")} [vim] {text}'], log_file, 'a')
    endif
enddef

export def IsConnected(): bool
    return connected
enddef

# --- what the cursor is in ------------------------------------------------------------------------------------

# The annotation string that ends at column {col} of line {lnum} ({lines}: the buffer, {col}: the cursor column
# in insert mode, 1 = before the first character):
#   {annotation: 'Mapping' | 'ValueMapping', attribute, typed, start, lnum}
# `typed` is what stands between the opening quote and the cursor, `start` the byte index of its first
# character in the line, `lnum` the line of the annotation. {} when the cursor is not in such a string.
export def AnnotationContext(lines: list<string>, lnum: number, col: number): dict<any>
    const first = max([lnum - 10, 1])
    var text = lines[first - 1 : lnum - 2]->join("\n")
    const before_cursor = strpart(get(lines, lnum - 1, ''), 0, col - 1)
    text = empty(text) ? before_cursor : text .. "\n" .. before_cursor
    # the last annotation that begins before the cursor
    var at = -1
    var name = ''
    var from = 0
    while true
        const found = matchstrpos(text, '\C@\%(Value\)\=Mapping\s*(', from)
        if found[1] < 0
            break
        endif
        at = found[1]
        name = found[0] =~# 'Value' ? 'ValueMapping' : 'Mapping'
        from = found[2]
    endwhile
    if at < 0
        return {}
    endif
    # From its bracket to the cursor, character by character: still inside the bracket, and inside a string?
    const chars = strpart(text, stridx(text, '(', at))->split('\zs')
    var depth = 0
    var in_string = false
    var string_start = -1
    var index = 0
    while index < len(chars)
        const char = chars[index]
        if in_string
            if char ==# '\'
                index += 1
            elseif char ==# '"'
                in_string = false
            endif
        elseif char ==# '"'
            in_string = true
            string_start = index + 1
        elseif char ==# '('
            depth += 1
        elseif char ==# ')'
            depth -= 1
            if depth == 0
                return {}
            endif
        endif
        index += 1
    endwhile
    if !in_string || depth < 1
        return {}
    endif
    const attribute = matchstr(chars[: string_start - 2]->join(''), '\(\w\+\)\ze\s*=\s*$')
    const typed = chars[string_start :]->join('')
    if empty(attribute) || typed =~# "\n"
        return {}
    endif
    return {
        annotation: name,
        attribute: attribute,
        typed: typed,
        start: len(before_cursor) - len(typed),
        lnum: first + count(strpart(text, 0, at), "\n"),
    }
enddef

# "List<Foo>" -> "List", "Foo[]" -> "Foo", "Foo..." -> "Foo"
def EraseTypeArguments(type_name: string): string
    var erased = type_name
    while erased =~# '<[^<>]*>'
        erased = erased->substitute('<[^<>]*>', '', 'g')
    endwhile
    return erased->substitute('\[\]\|\.\.\.', '', 'g')->trim()
enddef

# Split at the commas that are not inside <> or ().
def SplitArguments(text: string): list<string>
    var parts: list<string> = []
    var depth = 0
    var current = ''
    for char in text->split('\zs')
        if char =~# '[<(]'
            depth += 1
        elseif char =~# '[>)]'
            depth -= 1
        endif
        if char ==# ',' && depth == 0
            parts->add(current)
            current = ''
        else
            current ..= char
        endif
    endfor
    if current !~# '^\_s*$'
        parts->add(current)
    endif
    return parts
enddef

# One parameter: {type, name, annotations: ['MappingTarget', ...]}.
def Parameter(text: string): dict<any>
    var annotations: list<string> = []
    var rest = text->substitute('\_s\+', ' ', 'g')->trim()
    while rest =~# '^@'
        annotations->add(matchstr(rest, '^@\zs[A-Za-z0-9_.]\+')->substitute('^.*\.', '', ''))
        rest = rest->substitute('^@[A-Za-z0-9_.]\+\s*\%(([^()]*)\)\=\s*', '', '')
    endwhile
    rest = rest->substitute('^final\s\+', '', '')
    const parts = matchlist(rest, '^\(.*\S\)\s\+\([A-Za-z_$][A-Za-z0-9_$]*\)$')
    return empty(parts) ? {} : {type: EraseTypeArguments(parts[1]), name: parts[2], annotations: annotations}
enddef

# The method that the annotation on line {from_lnum} belongs to: the first declaration below the annotations.
#   {return_type, name, params: [{type, name, annotations}], lnum, last_lnum}   ({} when none is found)
export def MethodSignature(lines: list<string>, from_lnum: number): dict<any>
    var lnum = from_lnum
    var depth = 0
    # past the annotations, which can span lines
    while lnum <= len(lines) && lnum < from_lnum + 60
        const line = lines[lnum - 1]
        if depth == 0 && line !~# '^\s*\%(@\|//\|/\?\*\|$\)'
            break
        endif
        # brackets outside of strings; never below zero: inside @Mappings({ ... }) the bracket that closes the
        # container comes after the annotation the search began at
        const code = line->substitute('"\%(\\.\|[^"\\]\)*"', '""', 'g')
        depth = max([depth + count(code, '(') - count(code, ')'), 0])
        lnum += 1
    endwhile
    if lnum > len(lines)
        return {}
    endif
    const first = lnum
    var declaration = ''
    while lnum <= len(lines) && lnum < first + 15
        declaration ..= ' ' .. lines[lnum - 1]
        if lines[lnum - 1] =~# '[;{]'
            break
        endif
        lnum += 1
    endwhile
    # the bracket of the parameters and the one that closes it (a body on the same line has brackets too)
    const open = stridx(declaration, '(')
    var close = -1
    var level = 0
    for position in range(max([open, 0]), len(declaration) - 1)
        const char = strpart(declaration, position, 1)
        if char ==# '('
            level += 1
        elseif char ==# ')'
            level -= 1
            if level == 0
                close = position
                break
            endif
        endif
    endfor
    if open < 0 || close < open
        return {}
    endif
    const head = strpart(declaration, 0, open)->substitute('\_s\+', ' ', 'g')->trim()
        ->substitute('^\%(\%(public\|protected\|private\|abstract\|default\|static\|final\|synchronized\)\s\+\)*', '', '')
        ->substitute('^<[^>]*>\s*', '', '')
    const parts = matchlist(head, '^\(.*\S\)\s\+\([A-Za-z_$][A-Za-z0-9_$]*\)$')
    if empty(parts)
        return {}
    endif
    return {
        return_type: EraseTypeArguments(parts[1]),
        name: parts[2],
        params: SplitArguments(strpart(declaration, open + 1, close - open - 1))->mapnew((_, text) => Parameter(text))->filter((_, param) => !empty(param)),
        lnum: first,
        last_lnum: min([lnum, len(lines)]),
    }
enddef

# --- types ------------------------------------------------------------------------------------------------------

# "a.b.Outer$Inner": the name Java loads a class by.
def BinaryName(package_name: string, types: list<string>): string
    return empty(package_name) ? types->join('$') : $'{package_name}.{types->join("$")}'
enddef

# The class a location of jdtls is in ('' when it cannot be told).
def ClassOfLocation(server: dict<any>, location: dict<any>): string
    const uri: string = get(location, 'uri', get(location, 'targetUri', ''))
    const range: dict<any> = get(location, 'range', get(location, 'targetSelectionRange', {}))
    const lnum = get(get(range, 'start', {}), 'line', 0) + 1
    if uri =~# '^jdt://'
        # jdt://contents/<jar or module>/<package>/<Name>.class?...
        const parts = matchlist(uri, '^jdt://contents/[^/]*/\([^/]*\)/\([^/?]*\)\.\(class\|java\)')
        if empty(parts)
            return ''
        endif
        if parts[3] ==# 'class'
            return empty(parts[1]) ? parts[2] : $'{parts[1]}.{parts[2]}'
        endif
        # a source file of a library: the nested type is seen in its text
        const reply = server.rpc('java/classFileContents', {uri: uri})
        const content: string = get(reply, 'result', '')
        const [package_name, types] = staticimport.TypesAt(content->split("\n", true), lnum, parts[2] .. '.java')
        return BinaryName(empty(package_name) ? parts[1] : package_name, types)
    endif
    const file = lsp#util#LspUriToFile(uri)
    if !filereadable(file)
        return ''
    endif
    const buf = bufnr(file)
    const lines = buf > 0 && bufloaded(buf) ? getbufline(buf, 1, '$') : readfile(file)
    const [package_name, types] = staticimport.TypesAt(lines, lnum, file)
    return BinaryName(package_name, types)
enddef

# By the imports of the buffer: for when jdtls cannot be asked.
def ResolveByImports(type_name: string): string
    const outer = type_name->substitute('\..*$', '', '')
    const nested = type_name =~# '\.' ? '$' .. type_name->substitute('^[^.]*\.', '', '')->tr('.', '$') : ''
    const lines = getline(1, min([line('$'), 200]))
    const imported = lines->matchstr('\C^\s*import\s\+[A-Za-z0-9_.]*\.' .. outer .. '\s*;')
    if !empty(imported)
        return matchstr(imported, 'import\s\+\zs[A-Za-z0-9_.]\+') .. nested
    endif
    const package_name = matchstr(lines->matchstr('^\s*package\s\+[A-Za-z0-9_.]\+\s*;'), 'package\s\+\zs[A-Za-z0-9_.]\+')
    return (empty(package_name) ? outer : $'{package_name}.{outer}') .. nested
enddef

# A type that is written with its package, as the class loader of the server wants it: the parts from the
# first capital on are classes, a nested one is joined by "$" (a.b.Outer.Inner -> a.b.Outer$Inner).
export def QualifiedBinaryName(type_name: string): string
    const package_name = matchstr(type_name, '\C^\%(\l[A-Za-z0-9_]*\.\)\+')
    return package_name .. strpart(type_name, len(package_name))->tr('.', '$')
enddef

# The full name of a type that is written in lines {first}..{last} of the current buffer. '' for a type that
# has none (int) or cannot be found.
def ResolveType(type_name: string, first: number, last: number): string
    if empty(type_name) || primitives->index(type_name) >= 0
        return ''
    endif
    if type_name =~# '\C^\l[a-z0-9_]*\.'
        return QualifiedBinaryName(type_name)
    endif
    var cache: dict<any> = get(b:, 'mapstruct_types', {})
    const cached: list<any> = get(cache, type_name, [])
    if !empty(cached) && localtime() - cached[1] < types_ttl_seconds
        return cached[0]
    endif
    var resolved = ''
    const server = lsp#buffer#CurbufGetServerByName('jdtls')
    if !empty(server)
        const outer = type_name->substitute('\..*$', '', '')
        for lnum in range(first, last)
            # not the last part of a name that is written with its package: that can be another class
            const column = match(getline(lnum), '\C\.\@1<!\<' .. outer .. '\>')
            if column < 0
                continue
            endif
            listener_flush()
            const reply = server.rpc('textDocument/definition', {
                textDocument: {uri: lsp#util#LspFileToUri(expand('%:p'))},
                position: {line: lnum - 1, character: strutf16len(strpart(getline(lnum), 0, column))},
            })
            const result: any = get(reply, 'result', [])
            const location: any = type(result) == v:t_list ? get(result, 0, {}) : result
            if type(location) == v:t_dict && !empty(location)
                resolved = ClassOfLocation(server, location)
                # Outer.Inner was written: the definition is the one of Outer
                if !empty(resolved) && type_name =~# '\.'
                    resolved ..= '$' .. type_name->substitute('^[^.]*\.', '', '')->tr('.', '$')
                endif
            endif
            break
        endfor
    endif
    if empty(resolved)
        resolved = ResolveByImports(type_name)
    endif
    cache[type_name] = [resolved, localtime()]
    b:mapstruct_types = cache
    return resolved
enddef

# --- the request ------------------------------------------------------------------------------------------------

# What to ask for {context} (of AnnotationContext) in {method} (of MethodSignature); {Resolve}: type name ->
# full name. Returns {params, prefix, start}: the parameters of "explore_path", what is typed of the last part
# of the path, and the byte index in the line where that part begins. {} when there is nothing to ask.
export def RequestParams(context: dict<any>, method: dict<any>, Resolve: func): dict<any>
    const typed: string = context.typed
    const prefix = matchstr(typed, '[^.]*$')
    # the path up to its last dot: the server lists what is there, the popup narrows it down
    var path = strpart(typed, 0, len(typed) - len(prefix))
    const is_enum = context.annotation ==# 'ValueMapping'
    const target_param = method.params->copy()->filter((_, param) => param.annotations->index('MappingTarget') >= 0)
    var sources: list<dict<string>> = []
    if context.attribute ==# 'target'
        const target_type = Resolve(empty(target_param) ? method.return_type : target_param[0].type)
        if empty(target_type)
            return {}
        endif
        sources = [{name: '$target', type: target_type}]
    elseif context.attribute ==# 'source'
        for param in method.params
            if param.annotations->indexof((_, annotation) => not_sources->index(annotation) >= 0) >= 0
                continue
            endif
            const source_type = Resolve(param.type)
            if !empty(source_type)
                sources->add({name: param.name, type: source_type})
            endif
        endfor
        if empty(sources)
            return {}
        endif
        # "person.address." with a parameter named person: only that one is asked, without its name
        const root = matchstr(path, '^\w\+\ze\.')
        const named = sources->copy()->filter((_, source) => source.name ==# root)
        if !empty(named)
            sources = named
            path = strpart(path, len(root) + 1)
        endif
    else
        return {}
    endif
    if is_enum
        # the constants of the enum: no path
        path = ''
    endif
    return {
        params: {sources: sources, pathExpression: path, isEnum: is_enum},
        prefix: prefix,
        start: context.start + len(typed) - len(prefix),
    }
enddef

# {type_name} without its packages; an outer class stays (Map.Entry). A package is a run of names in lower
# case that begins a word: \C because 'ignorecase' is set, \< because the end of "Map." is such a name too.
def SimpleType(type_name: string): string
    return type_name->substitute('\C\<\%([a-z_][a-z0-9_]*\.\)\+', '', 'g')
enddef

# One item of the menu: {kind}: a kind of utils/completion.vim, {type_name}: the type of the member.
def Item(name: string, kind: string, type_name: string): dict<any>
    return completion.Decorate({word: name, icase: 1, dup: 0}, kind, SimpleType(type_name))
enddef

# The completion items for the members the server returned, the ones that begin with {prefix}. {is_enum}:
# they are the constants of an enum.
export def Items(result: dict<any>, prefix: string, is_enum: bool = false): list<dict<any>>
    var items: list<dict<any>> = []
    for member in get(result, 'completions', [])
        const name: string = get(member, 'name', '')
        if empty(name) || stridx(tolower(name), tolower(prefix)) != 0
            continue
        endif
        items->add(Item(name, is_enum ? 'EnumMember' : get(kinds, get(member, 'kind', ''), 'Field'), get(member, 'type', '')))
    endfor
    return items
enddef

# --- completion -------------------------------------------------------------------------------------------------

# The request for the cursor ({lnum}, {col}: as in AnnotationContext), {} when the cursor is not in a path.
def RequestAt(lnum: number, col: number): dict<any>
    const lines = getline(1, '$')
    const context = AnnotationContext(lines, lnum, col)
    Log($'at {lnum}:{col} context {string(context)}')
    if empty(context) || (context.attribute !=# 'target' && context.attribute !=# 'source')
        return {}
    endif
    const method = MethodSignature(lines, context.lnum)
    if empty(method)
        Problem($'no method below the annotation of line {context.lnum}')
        return {}
    endif
    const request = RequestParams(context, method, (name) => ResolveType(name, method.lnum, method.last_lnum))
    if empty(request)
        Problem($'the types of {method.name}() could not be resolved ({context.attribute} of line {context.lnum})')
    endif
    return request
enddef

# Hand {Done} the items for the cursor and the byte index where the completed text begins: Done(items, start,
# result, request). The items are none when the server has no answer (:MapStructStatus says why); nothing is
# called when the cursor is in no path.
export def Lookup(Done: func, lnum: number = line('.'), col: number = col('.'))
    const request = RequestAt(lnum, col)
    if empty(request)
        return
    endif
    Ask(request, Done)
enddef

def Ask(request: dict<any>, Done: func)
    Start((ok) => ok ? AskServer(request, Done) : NoAnswer(request, Done))
enddef

def AskServer(request: dict<any>, Done: func): number
    Request('explore_path', request.params, (result, error) => Answered(request, Done, result, error))
    return 0
enddef

def NoAnswer(request: dict<any>, Done: func): number
    Done([], request.start, {}, request)
    return 0
enddef

def Answered(request: dict<any>, Done: func, result: any, error: string)
    if !empty(error) || type(result) != v:t_dict
        Problem($'the server answered "{error}" to {json_encode(request.params)}')
        NoAnswer(request, Done)
        return
    endif
    Done(Offered(result, request, request.prefix), request.start, result, request)
enddef

# The items for an answer of the server, the ones that begin with {prefix}.
def Offered(result: dict<any>, request: dict<any>, prefix: string): list<dict<any>>
    return WithParameter(Items(result, prefix, request.params.isEnum), request, prefix)
enddef

# A method with one source parameter: its properties are offered without its name, and the parameter itself
# is a source too (source = "person"). The server lists only the properties: the name is added here.
def WithParameter(items: list<dict<any>>, request: dict<any>, prefix: string): list<dict<any>>
    const sources: list<dict<string>> = request.params.sources
    if len(sources) != 1 || sources[0].name ==# '$target' || !empty(request.params.pathExpression) || request.params.isEnum
        return items
    endif
    const name = sources[0].name
    if stridx(tolower(name), tolower(prefix)) != 0 || items->indexof((_, item) => item.word ==# name) >= 0
        return items
    endif
    return items + [Item(name, kinds.PARAMETER, sources[0].type->substitute('^.*\$', '', ''))]
enddef

# The source of the completion menu for the paths of a mapper (autoload/utils/completion.vim): it stands first
# in 'complete' of such a buffer and, inside a path, is the only one that offers anything.

# what was asked when the source was called for its column: {done, items}
var asked: dict<any> = {}

def SourceAnswered(state: dict<any>, items: list<dict<any>>)
    state.items = items
    state.done = true
enddef

export def Source(findstart: number, base: string): any
    if findstart == 1
        completion.Begin()
        asked = {}
        if stridx(getline('.'), '"') < 0
            return -2
        endif
        const request = RequestAt(line('.'), col('.'))
        if empty(request)
            return -2
        endif
        completion.Claim()
        var state = {done: false, items: []}
        asked = state
        # everything of this part of the path: Vim narrows the menu down as the name is typed
        Ask(request->extendnew({prefix: ''}), (items, _, _, _) => SourceAnswered(state, items))
        return request.start
    endif
    const state = asked
    if empty(state)
        return v:none
    endif
    # the server answers within milliseconds; its first start takes a second
    var waited = 0
    while !state.done && waited < source_wait_ms
        if complete_check()
            return v:none
        endif
        sleep 2m
        waited += 2
    endwhile
    const items: list<dict<any>> = state.items
    return completion.Table(items->copy()->filter((_, item) => stridx(tolower(item.word), tolower(base)) == 0), source_name)
enddef

# For TextChangedI of a mapper. The quote that opens a path was typed: its closing one came with it (lexima),
# and after the keys of a mapping Vim does not start the autocompletion. The menu is opened for the empty path.
export def OnTextChanged()
    if pumvisible() || strpart(getline('.'), col('.') - 2, 1) !=# '"'
        return
    endif
    const context = AnnotationContext(getline(1, '$'), line('.'), col('.'))
    if !empty(context) && empty(context.typed) && (context.attribute ==# 'target' || context.attribute ==# 'source')
        # <C-n> alone would take the first item
        feedkeys("\<C-n>\<C-p>", 'n')
    endif
enddef

# --- going to what a path names -----------------------------------------------------------------------------

# The annotation string under the cursor, cut behind the part of the path the cursor is on: the context of
# AnnotationContext() for that position, with `member` (the part) added. {col}: the column of the cursor in
# normal mode (the character it is on). {} when the cursor is not on a part of a path.
export def PathItemAt(lines: list<string>, lnum: number, col: number): dict<any>
    const line = get(lines, lnum - 1, '')
    var index = col - 1
    # on a dot: the part before it
    if strpart(line, index, 1) ==# '.'
        index -= 1
    endif
    if strpart(line, index, 1) !~# '[A-Za-z0-9_$]'
        return {}
    endif
    while strpart(line, index + 1, 1) =~# '[A-Za-z0-9_$]'
        index += 1
    endwhile
    var context = AnnotationContext(lines, lnum, index + 2)
    if empty(context) || (context.attribute !=# 'target' && context.attribute !=# 'source')
        return {}
    endif
    context.member = matchstr(context.typed, '[^.]*$')
    return empty(context.member) ? {} : context
enddef

# [line, column] of the declaration of {member} in the class {class_name} (its simple name: the class can be a
# nested one) of {lines}; [0, 0] when it is not found. Which declaration, when there are several: for a source
# the getter, for a target the setter, for a value mapping the enum constant; the field when there is no such
# accessor (a class with Lombok has only fields).
export def FindMember(lines: list<string>, class_name: string, member: string, side: string, is_enum: bool = false): list<number>
    const name = escape(member, '$')
    const capital = toupper(member[0]) .. member[1 :]->escape('$')
    const patterns = {
        field: '\C[^"][A-Za-z0-9_>\]]\s\+\zs' .. name .. '\ze\s*[;=,)]',
        getter: '\C\<\%(get\|is\)' .. capital .. '\s*(',
        setter: '\C\<set' .. capital .. '\s*(',
        # a record component read, or a getter without "get"
        accessor: '\C\<' .. name .. '\s*(\s*)',
        # a setter of a builder: the name with an argument
        fluent: '\C\<' .. name .. '\s*(\s*[A-Za-z0-9_@]',
        # not a qualified use (Status.NEW.name()): a declaration is never followed by a dot
        constant: '\C\<' .. name .. '\>\%(\s*\.\)\@!',
    }
    var order = ['field', 'getter', 'accessor', 'setter', 'fluent']
    if is_enum
        order = ['constant', 'getter', 'accessor', 'field']
    elseif side ==# 'source'
        order = ['getter', 'accessor', 'field', 'fluent', 'setter']
    elseif side ==# 'target'
        order = ['setter', 'fluent', 'field', 'accessor', 'getter']
    endif
    const class_pattern = '\C\<\%(class\|interface\|record\|enum\)\s\+' .. escape(class_name, '$') .. '\>'
    var inside = false
    var class_depth = 0
    var depth = 0
    var hits: dict<list<number>> = {}
    for index in range(len(lines))
        const line = lines[index]
        if !inside && line =~# class_pattern
            inside = true
            class_depth = depth
            # the components of a record are declared in its head
            if line =~# '\C\<record\>'
                const column = match(line, '\C[A-Za-z0-9_>\]]\s\+\zs' .. name .. '\ze\s*[,)]')
                if column >= 0
                    hits.field = [index + 1, column + 1]
                endif
                depth += count(line, '{') + count(line, '(') - count(line, '}') - count(line, ')')
                continue
            endif
        endif
        depth += count(line, '{') + count(line, '(') - count(line, '}') - count(line, ')')
        if inside
            for kind in order
                if !hits->has_key(kind)
                    const column = match(line, patterns[kind])
                    if column >= 0
                        hits[kind] = [index + 1, column + 1]
                    endif
                endif
            endfor
            if depth < class_depth || (depth == class_depth && line =~# '}')
                inside = false
            endif
        endif
    endfor
    for kind in order
        if hits->has_key(kind)
            return hits[kind]
        endif
    endfor
    return [0, 0]
enddef

def ShowMember(location: string, class_name: string, member: string, side: string, is_enum: bool)
    normal! m'
    if location !=# expand('%:p') && location !=# bufname()
        execute 'edit' fnameescape(location)
    endif
    const [lnum, column] = FindMember(getline(1, '$'), class_name, member, side, is_enum)
    if lnum == 0
        notify.Info($'{class_name} is open, but {member} was not found in it')
        return
    endif
    cursor(lnum, column)
    normal! zz
enddef

# The server said which class the path leads to: open it and go to the member.
def GotoAnswered(item: dict<any>, result: any, error: string)
    if !empty(error) || type(result) != v:t_dict || empty(get(result, 'className', ''))
        notify.Warn('MapStruct: the path could not be followed' .. (empty(error) ? '' : $' ({error})'))
        return
    endif
    const class_name: string = result.className
    const top_level = class_name->substitute('\$.*$', '', '')
    const simple_name: string = get(result, 'simpleName', class_name->substitute('^.*[.$]', '', ''))
    jdtls.ClassLocations([top_level], (found: dict<string>) => {
        const location = get(found, top_level, '')
        if empty(location)
            notify.Warn($'{top_level} was not found (jdtls opens the classes)')
        else
            ShowMember(location, simple_name, item.member, item.attribute, item.annotation ==# 'ValueMapping')
        endif
    })
enddef

# Go to what the part of the path under the cursor names. Returns false when the cursor is not on a path of a
# mapping annotation: the caller then does what the key does elsewhere.
export def GotoPathItem(): bool
    const lines = getline(1, '$')
    const item = PathItemAt(lines, line('.'), col('.'))
    if empty(item)
        return false
    endif
    const method = MethodSignature(lines, item.lnum)
    if empty(method)
        notify.Info('MapStruct: no mapper method below this annotation')
        return true
    endif
    # the name of a parameter, alone: the parameter itself
    if item.attribute ==# 'source' && item.typed ==# item.member
        const parameter = method.params->indexof((_, param) => param.name ==# item.member)
        if parameter >= 0
            for lnum in range(method.lnum, method.last_lnum)
                const open = lnum == method.lnum ? stridx(getline(lnum), '(') : 0
                const column = match(getline(lnum), '\C\<' .. item.member .. '\>\ze\s*[,)]', max([open, 0]))
                if column >= 0
                    normal! m'
                    cursor(lnum, column + 1)
                    return true
                endif
            endfor
        endif
    endif
    const request = RequestParams(item, method, (name) => ResolveType(name, method.lnum, method.last_lnum))
    if empty(request)
        notify.Info('MapStruct: the types of this method could not be resolved')
        return true
    endif
    Start((ok) => ok ? AskForMember(request, item) : 0)
    return true
enddef

def AskForMember(request: dict<any>, item: dict<any>): number
    Request('explore_path', request.params, (result, error) => GotoAnswered(item, result, error))
    return 0
enddef