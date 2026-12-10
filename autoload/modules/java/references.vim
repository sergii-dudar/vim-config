vim9script
# References for Java that know MapStruct (lua/modules/java/mapstruct/reference_finder.lua and
# reference_resolver.lua in the Neovim config).
#
# For a field of a model class jdtls only finds the getter and setter calls MapStruct wrote into the generated
# *MapperImpl.java: the @Mapping(source = "…", target = "…") lines of the mapper are strings to it. Here every
# such reference is traced back to the line of the mapper that produced it, and those lines are listed first,
# before the references of jdtls.
#
# • References — `gr` in a Java buffer; with a scope `gR` ('all') and `gM` ('main')
# • Sinks — what a position in a generated mapper writes: [{method, params, sink | value, side}]
# • MappingsFor — the @Mapping / @ValueMapping lines of a mapper for such descriptions
# • SiblingNames — a property and the names of its accessors
# • SiblingPositions — where the class of the cursor declares them
#
# How a reference is traced (from the generated code, which is regular: one statement per line, the methods
# of the mapper carry @Override, the helpers MapStruct adds for nested paths do not):
#   address.getCity() in a helper  ->  the statements that call the helper  ->  the @Override method they are in
#   and the property the statement writes there: personDto.setCityName( … ) is "cityName". The mapper method of
#   that name, and of its @Mapping lines the one whose target has that part, is the line that is shown.
# An enum constant in a generated `case NEW: state = State.PENDING;` leads to its @ValueMapping; a use without
# a property that is written (a condition) to the expressions of the method's @Mapping lines.
#
# The search of jdtls is narrowed to the project for one search from a file of the project (the setting
# java.search.scope stays "all", which the symbol search needs): with the libraries it takes minutes.

import autoload 'utils/notify.vim'
import autoload 'modules/java/jdtls.vim'
import autoload 'modules/java/mapstruct.vim'

# what can stand before a dot at the start of a statement without being the object that is written
const keywords = ['return', 'if', 'for', 'while', 'switch', 'else', 'throw', 'new', 'this', 'super', 'do', 'try', 'catch', 'synchronized']
# helpers that call helpers: followed this far
const max_depth = 8
# a method of a generated mapper: a member of the class, its head on one line
const method_head = '\C^\s\{4}\%(public\|protected\|private\)\s.\{-}\<\(\w\+\)\s*(\(.*\))\s*\%(throws\s[^{]*\)\={\s*$'
const type_head = '\C\<\%(class\|interface\|enum\|record\)\s\+\w'
# the declaration of a member up to its name: annotations, modifiers, a type
const member_start = '\C^\s*\%(@[A-Za-z0-9_.]\+\s\+\)*\%(\%(public\|protected\|private\|static\|final\|transient\|volatile\|abstract\|default\|synchronized\)\s\+\)*'
    .. '[A-Za-z_][A-Za-z0-9_<>\[\],.? ]*\s\+\zs'
const scopes = ['all', 'main', 'projectOnly']
const project_scope = 'projectOnly'
# after this long the search scope is put back; the answer is still shown when it comes
const overdue_ms = 30000

# --- the generated implementation ---------------------------------------------------------------------------

def ParamCount(text: string): number
    if text =~# '^\s*$'
        return 0
    endif
    var depth = 0
    var commas = 0
    for char in text->split('\zs')
        if char =~# '[<(]'
            depth += 1
        elseif char =~# '[>)]'
            depth -= 1
        elseif char ==# ',' && depth == 0
            commas += 1
        endif
    endfor
    return commas + 1
enddef

# The method line {lnum} is in: {name, params, override, lnum}; {} outside a method.
def MethodAt(lines: list<string>, lnum: number): dict<any>
    for index in range(min([lnum, len(lines)]) - 1, 0, -1)
        const head = matchlist(lines[index], method_head)
        if empty(head)
            continue
        endif
        var above = index - 1
        while above >= 0 && lines[above] =~# '^\s*$'
            above -= 1
        endwhile
        return {
            name: head[1],
            params: ParamCount(head[2]),
            override: above >= 0 && lines[above] =~# '^\s*@Override\>',
            lnum: index + 1,
        }
    endfor
    return {}
enddef

# setName -> name, setIBAN -> IBAN (two capitals stay); the method of a builder and a field keep their name.
def BeanProperty(identifier: string): string
    const rest = matchstr(identifier, '\C^set\zs\u[A-Za-z0-9_$]*$')
    if empty(rest)
        return identifier
    endif
    return len(rest) > 1 && rest[1] =~# '\u' ? rest : tolower(rest[0]) .. rest[1 :]
enddef

# The property a statement writes: `dto.setName( … )`, `builder.name( … )`, `dto.name = …`; '' for any other line.
def SinkProperty(line: string): string
    const text = line->trim()
    var parts = matchlist(text, '^\(\w\+\)\.\(\w\+\)\s*(')
    if empty(parts)
        parts = matchlist(text, '^\(\w\+\)\.\(\w\+\)\s*=\s*[^=]')
    endif
    return empty(parts) || keywords->index(parts[1]) >= 0 ? '' : BeanProperty(parts[2])
enddef

# A reference at byte index {col} of a statement: at the member that is written ('target') or right of it,
# in what is read ('source'). '' when the line does not begin with such a member.
def ReferenceSide(line: string, col: number): string
    const lead = len(matchstr(line, '^\s*'))
    const object = matchstr(strpart(line, lead), '^\w\+\ze\.\w\+')
    if empty(object) || keywords->index(object) >= 0
        return ''
    endif
    return col > lead + len(object) + 1 ? 'source' : 'target'
enddef

# The enum constant at {col} of a generated `case NEW: state = State.PENDING;`, '' on any other line.
def ValueConstant(line: string, col: number): string
    return line =~# '^\s*case\>' ? matchstr(strpart(line, col), '^\w\+') : ''
enddef

# Where {helper} is called: [[line, byte index], ...], its own declaration left out.
def CallSites(lines: list<string>, helper: string): list<list<number>>
    var sites: list<list<number>> = []
    for index in range(len(lines))
        const column = match(lines[index], '\C\<' .. helper .. '\s*(')
        if column >= 0 && get(MethodAt(lines, index + 1), 'name', helper) !=# helper
            sites->add([index + 1, column])
        endif
    endfor
    return sites
enddef

def Resolve(lines: list<string>, lnum: number, col: number, state: dict<any>, depth: number): list<dict<any>>
    const method = MethodAt(lines, lnum)
    if empty(method)
        return []
    endif
    const line = lines[lnum - 1]
    const own_sink = SinkProperty(line)
    if method.override
        if !empty(own_sink)
            return [{method: method.name, params: method.params, sink: own_sink}]
        endif
        const value = ValueConstant(line, col)
        if !empty(value)
            return [{method: method.name, params: method.params, value: value}]
        endif
        # used where nothing is written: in a condition or another expression of the method
        return [{method: method.name, params: method.params}]
    endif
    if depth <= 0
        state.truncated = true
        return []
    endif
    if state.visited->has_key(method.name)
        return []
    endif
    state.visited[method.name] = true
    var collected: list<dict<any>> = []
    for site in CallSites(lines, method.name)
        for found in Resolve(lines, site[0], site[1], state, depth - 1)
            # the innermost property that is written is the one the path ends in
            var description = {method: found.method, params: found.params}
            const sink = empty(own_sink) ? get(found, 'sink', '') : own_sink
            if !empty(sink)
                description.sink = sink
            elseif found->has_key('value')
                description.value = found.value
            endif
            collected->add(description)
        endfor
    endfor
    state.visited->remove(method.name)
    return collected
enddef

# What the reference at line {lnum}, byte index {col} of a generated mapper ({lines}) belongs to:
#   [descriptions, truncated]; a description is {method, params, side} with `sink` (the property that is
# written), or `value` (an enum constant), or neither (a use in an expression). `truncated`: helpers were
# nested deeper than is followed.
export def Sinks(lines: list<string>, lnum: number, col: number): list<any>
    var state = {visited: {}, truncated: false}
    const side = ReferenceSide(get(lines, lnum - 1, ''), col)
    var seen: dict<bool> = {}
    var descriptions: list<dict<any>> = []
    for found in Resolve(lines, lnum, col, state, max_depth)
        const key = $'{found.method}#{found.params}#{get(found, "sink", "")}#{get(found, "value", "")}'
        if !seen->has_key(key)
            seen[key] = true
            descriptions->add(found->extend({side: side}))
        endif
    endfor
    return [descriptions, state.truncated]
enddef

# --- the mapper ---------------------------------------------------------------------------------------------

# The @Mapping and @ValueMapping annotations of a mapper: [{kind, lnum, last, text, method, params}]. An
# annotation can span lines; the method is the one declared below it.
def Annotations(lines: list<string>): list<dict<any>>
    var annotations: list<dict<any>> = []
    for index in range(len(lines))
        const kind = matchstr(lines[index], '\C^\s*@\zs\%(Value\)\=Mapping\ze\s*(')
        if empty(kind)
            continue
        endif
        var last = index
        var depth = 0
        while last < len(lines) - 1
            const code = lines[last]->substitute('"\%(\\.\|[^"\\]\)*"', '""', 'g')
            depth += count(code, '(') - count(code, ')')
            if depth <= 0
                break
            endif
            last += 1
        endwhile
        const method = mapstruct.MethodSignature(lines, index + 1)
        if empty(method)
            continue
        endif
        annotations->add({
            kind: kind,
            lnum: index + 1,
            last: last + 1,
            text: lines[index : last]->join(' '),
            method: method.name,
            params: len(method.params),
        })
    endfor
    return annotations
enddef

# The first part of a quoted value of {line} that is one of {names}: [start, end] as byte indexes, [-1, -1]
# when there is none. With {attribute} the value of that attribute is looked at first: a property that stands
# on both sides (target = "iban", source = "iban") is shown on the side the reference was on.
def SegmentSpan(line: string, names: list<string>, attribute: string = ''): list<number>
    var starts: list<number> = []
    if !empty(attribute)
        const preferred = matchend(line, '\C\<' .. attribute .. '\s*=\s*"')
        if preferred >= 0
            starts->add(preferred)
        endif
    endif
    var from = 0
    while true
        const quote = match(line, '"[^"]*"', from)
        if quote < 0
            break
        endif
        starts->add(quote + 1)
        from = matchend(line, '"[^"]*"', from)
    endwhile
    for start in starts
        const value = matchstr(strpart(line, start), '^[^"]*')
        var offset = 0
        while true
            const found = matchstrpos(value, '[A-Za-z0-9_$]\+', offset)
            if found[1] < 0
                break
            endif
            if names->index(found[0]) >= 0
                return [start + found[1], start + found[2]]
            endif
            offset = found[2]
        endwhile
    endfor
    return [-1, -1]
enddef

# The line of an annotation to show, and what to mark on it: the line that has one of {names} in a value
# (else one of {others}), else its first line. {lnum, col, end_col, text}.
def Item(lines: list<string>, annotation: dict<any>, names: list<string>, attribute: string, others: list<string>): dict<any>
    for candidates in [names, others]
        for lnum in range(annotation.lnum, annotation.last)
            const span = SegmentSpan(lines[lnum - 1], candidates, attribute)
            if span[0] >= 0
                return {lnum: lnum, col: span[0], end_col: span[1], text: lines[lnum - 1]->trim()}
            endif
        endfor
    endfor
    const first = lines[annotation.lnum - 1]
    return {lnum: annotation.lnum, col: len(matchstr(first, '^\s*')), end_col: len(first), text: first->trim()}
enddef

# What stands in the attribute {name} (target, source) of an annotation.
def AttributeValue(annotation: dict<any>, name: string): string
    return matchstr(annotation.text, '\C\<' .. name .. '\s*=\s*"\zs[^"]*')
enddef

# The line of an annotation on which an expression names the property (expression = "java(…)",
# conditionExpression, defaultExpression); {} when none does.
def ExpressionItem(lines: list<string>, annotation: dict<any>, names: list<string>): dict<any>
    for lnum in range(annotation.lnum, annotation.last)
        if lines[lnum - 1] =~# '[Ee]xpression\s*='
            const span = SegmentSpan(lines[lnum - 1], names)
            if span[0] >= 0
                return {lnum: lnum, col: span[0], end_col: span[1], text: lines[lnum - 1]->trim()}
            endif
        endif
    endfor
    return {}
enddef

# The line to show of an annotation that {description} is about; {} when it is about another one. A
# description names the property a mapping writes (sink), a constant of a value mapping (value), or neither:
# then an expression can name the property.
def DescribedItem(lines: list<string>, annotation: dict<any>, description: dict<any>, names: list<string>): dict<any>
    if description->has_key('sink')
        # a nested target is written level by level: any part of it can be the property
        const parts = split(AttributeValue(annotation, 'target'), '[^A-Za-z0-9_$]\+')
        return annotation.kind ==# 'Mapping' && parts->index(description.sink) >= 0
            ? Item(lines, annotation, names, get(description, 'side', ''), [description.sink]) : {}
    elseif description->has_key('value')
        const named = [AttributeValue(annotation, 'source'), AttributeValue(annotation, 'target')]
        return annotation.kind ==# 'ValueMapping' && named->index(description.value) >= 0
            ? Item(lines, annotation, [description.value], '', []) : {}
    endif
    return annotation.kind ==# 'Mapping' ? ExpressionItem(lines, annotation, names) : {}
enddef

# {lines}: a mapper; {descriptions}: of Sinks(); {names}: the property and its accessors. The lines of the
# mapper behind the descriptions: [{lnum, col, end_col, text}], each line once.
export def MappingsFor(lines: list<string>, descriptions: list<dict<any>>, names: list<string>): list<dict<any>>
    const annotations = Annotations(lines)
    var items: list<dict<any>> = []
    var seen: dict<bool> = {}
    for description in descriptions
        for annotation in annotations
            if annotation.method !=# description.method || annotation.params != description.params
                continue
            endif
            # not a constant: that would lock the item for whoever gets the result
            var item = DescribedItem(lines, annotation, description, names)
            if !empty(item) && !seen->has_key(string(item.lnum))
                seen[string(item.lnum)] = true
                items->add(item)
            endif
        endfor
    endfor
    return items
enddef

# --- the property and its accessors ---------------------------------------------------------------------------

# name, getName, setName, isName for any one of them.
export def SiblingNames(word: string): list<string>
    var property = matchstr(word, '\C^\%(get\|set\|is\)\zs\u[A-Za-z0-9_$]*$')
    property = empty(property) ? word : tolower(property[0]) .. property[1 :]
    const capital = toupper(property[0]) .. property[1 :]
    return [word, property, 'get' .. capital, 'set' .. capital, 'is' .. capital]->sort()->uniq()
enddef

def Indent(line: string): number
    return len(matchstr(line, '^\s*'))
enddef

# The class around line {lnum}: [line of its head, indentation of its members]; [] outside a class. Read from
# the indentation: the head of a block is the nearest line above that is indented less.
def EnclosingType(lines: list<string>, lnum: number): list<number>
    var index = lnum - 1
    while index >= 0 && lines[index] =~# '^\s*$'
        index -= 1
    endwhile
    while index > 0
        const indent = Indent(lines[index])
        var head = index - 1
        while head >= 0 && (lines[head] =~# '^\s*$' || Indent(lines[head]) >= indent)
            head -= 1
        endwhile
        if head < 0
            return []
        endif
        if lines[head] =~# type_head && lines[head] !~# '^\s*\%(//\|\*\)'
            return [head + 1, indent]
        endif
        index = head
    endwhile
    return []
enddef

# Where the class around line {lnum} declares the members named {names}: [[line, byte index], ...]. Only its
# own members: a class nested in it has members of these names of its own.
export def SiblingPositions(lines: list<string>, lnum: number, names: list<string>): list<list<number>>
    const type = EnclosingType(lines, lnum)
    if empty(type)
        return []
    endif
    const [head, indent] = type
    const any_name = '\%(' .. names->mapnew((_, name) => escape(name, '$'))->join('\|') .. '\)'
    var positions: list<list<number>> = []
    # the components of a record are declared in its head
    if lines[head - 1] =~# '\C\<record\s'
        var from = 0
        while true
            const column = match(lines[head - 1], '\C[A-Za-z0-9_>\]]\s\+\zs' .. any_name .. '\ze\s*[,)]', from)
            if column < 0
                break
            endif
            positions->add([head, column])
            from = column + 1
        endwhile
    endif
    for index in range(head, len(lines) - 1)
        const line = lines[index]
        if line =~# '^\s*$'
            continue
        endif
        const line_indent = Indent(line)
        if line_indent < indent
            # the head can go on in the next lines (extends …), the class ends at its bracket
            if line =~# '^\s*}'
                break
            endif
            continue
        endif
        if line_indent == indent
            const column = match(line, member_start .. any_name .. '\ze\s*[;=(]')
            if column >= 0
                positions->add([index + 1, column])
            endif
        endif
    endfor
    return positions
enddef

# --- asking jdtls ---------------------------------------------------------------------------------------------

def Position(lines: list<string>, lnum: number, col: number): dict<number>
    return {line: lnum - 1, character: strutf16len(strpart(get(lines, lnum - 1, ''), 0, col))}
enddef

def LinesOf(file: string): list<string>
    const buf = bufnr(file)
    if buf > 0 && bufloaded(buf)
        return getbufline(buf, 1, '$')
    endif
    return filereadable(file) ? readfile(file) : []
enddef

# The settings of jdtls with another search scope: it takes its preferences from the whole map each time.
def WithScope(settings: dict<any>, scope: string): dict<any>
    var changed = deepcopy(settings)
    changed.java.search = get(changed.java, 'search', {})->extend({scope: scope})
    return changed
enddef

def RestoreScope(server: dict<any>, settings: dict<any>, configured: string, state: dict<any>): number
    if !state.restored
        state.restored = true
        server.sendNotification('workspace/didChangeConfiguration', {settings: WithScope(settings, configured)})
    endif
    return 0
enddef

# Narrow the search of jdtls to {scope} and return the function that puts it back (once). The notification is
# handled before the requests that follow it. The value is put back by name: a key that is missing from the
# map keeps its last value in jdtls.
def OverrideScope(server: dict<any>, scope: string): func
    const settings: any = get(server, 'workspaceConfig', {})
    if empty(scope) || type(settings) != v:t_dict || type(get(settings, 'java', 0)) != v:t_dict
        return () => 0
    endif
    const configured: string = get(get(settings.java, 'search', {}), 'scope', 'all')
    if configured ==# scope
        return () => 0
    endif
    server.sendNotification('workspace/didChangeConfiguration', {settings: WithScope(settings, scope)})
    var state = {restored: false}
    return () => RestoreScope(server, settings, configured, state)
enddef

def LocationKey(location: dict<any>): string
    const uri: string = get(location, 'uri', get(location, 'targetUri', ''))
    const start: dict<any> = get(get(location, 'range', get(location, 'targetSelectionRange', {})), 'start', {})
    return $'{uri}:{get(start, "line", 0)}:{get(start, "character", 0)}'
enddef

# --- one search -----------------------------------------------------------------------------------------------

# The last search: {server, word, names, file, lnum, augment, Restore, pending, requests, locations, seen,
# errors, cancelled, timer, title}. A new search takes the place of one that is still under way.
var latest: dict<any> = {}

# The scope back, the watchdog off.
def Release(search: dict<any>)
    timer_stop(search.timer)
    const Restore: func = search.Restore
    Restore()
enddef

def Abandon(search: dict<any>)
    if empty(search) || search.cancelled
        return
    endif
    search.cancelled = true
    Release(search)
    if search.pending > 0
        for id in search.requests
            search.server.sendNotification('$/cancelRequest', {id: id})
        endfor
    endif
enddef

# jdtls has been silent for long: the scope must not stay narrowed. The answer is still taken when it comes.
def Overdue(search: dict<any>)
    if search.cancelled || search.pending <= 0
        return
    endif
    const Restore: func = search.Restore
    Restore()
    notify.Warn($'References of {search.word}: jdtls is still searching; the result is shown when it comes')
enddef

def Answered(search: dict<any>, result: any, error: any)
    if search.cancelled
        return
    endif
    if type(error) == v:t_dict && !empty(error)
        search.errors->add(get(error, 'message', 'the request failed'))
    elseif type(result) == v:t_list
        for location in result
            const key = LocationKey(location)
            if !search.seen->has_key(key)
                search.seen[key] = true
                search.locations->add(location)
            endif
        endfor
    endif
    search.pending -= 1
    if search.pending <= 0
        Release(search)
        Guarded(search, () => Process(search))
    endif
enddef

# The LSP plugin drops what a callback throws: a search that broke would look like one that never ends.
def Guarded(search: dict<any>, Step: func)
    try
        Step()
    catch
        ClearNote()
        notify.Error($'References of {search.word}: {v:exception}')
    endtry
enddef

# The "searching" note of the command line, unless a command is being typed there.
def ClearNote()
    if mode() !=# 'c'
        echo ''
    endif
enddef

# The class a generated implementation implements or extends: [line, byte index] of its name, [] when the file
# does not look like such an implementation.
def SupertypePosition(lines: list<string>): list<number>
    for index in range(min([len(lines), 400]))
        const class_name = matchstr(lines[index], '\C\<class\s\+\zs[A-Za-z0-9_$]\+')
        if empty(class_name)
            continue
        endif
        if class_name !~# 'Impl$'
            return []
        endif
        var column = matchend(lines[index], '\C\<extends\s\+')
        if column < 0
            column = matchend(lines[index], '\C\<implements\s\+')
        endif
        return column < 0 ? [] : [index + 1, column]
    endfor
    return []
enddef

def IsGenerated(file: string, lines: list<string>): bool
    return file =~# '/target/generated-sources/\|/build/generated/' || lines[: 59]->match('@Generated') >= 0
enddef

# One @Mapping line as a location for the window of the references (positions in characters).
def MappingLocation(file: string, lines: list<string>, item: dict<any>): dict<any>
    const text = lines[item.lnum - 1]
    return {
        uri: lsp#util#LspFileToUri(file),
        range: {
            start: {line: item.lnum - 1, character: charidx(text, item.col)},
            end: {line: item.lnum - 1, character: charidx(text, item.end_col)},
        },
    }
enddef

# The references are in: trace the ones in generated mappers back, then show everything.
def Process(search: dict<any>)
    var native: list<dict<any>> = []
    var file_lines: dict<list<string>> = {}
    # file of a generated implementation -> the references in it, [line, byte index] each
    var implementations: dict<list<list<number>>> = {}
    for location in search.locations
        const uri: string = get(location, 'uri', '')
        if empty(uri) || !location->has_key('range')
            continue
        endif
        if uri =~# '^jdt://'
            search.library = true
            native->add(location)
            continue
        endif
        const file = lsp#util#LspUriToFile(uri)
        const start: dict<any> = location.range.start
        if search.augment && file =~# 'Impl\.java$'
            if !file_lines->has_key(file)
                file_lines[file] = LinesOf(file)
            endif
            # the position of jdtls counts UTF-16 units
            const column = byteidx(get(file_lines[file], start.line, ''), start.character, true)
            implementations[file] = get(implementations, file, [])->add([start.line + 1, max([column, 0])])
        endif
        # the place the search began at is not a reference to show
        if file ==# search.file && start.line + 1 == search.lnum
            continue
        endif
        native->add(location)
    endfor
    var work = {pending: 0, mappings: [], truncated: false}
    var asks: list<list<any>> = []
    for [file, references] in items(implementations)
        const lines = file_lines[file]
        const supertype = IsGenerated(file, lines) ? SupertypePosition(lines) : []
        if empty(supertype)
            continue
        endif
        var descriptions: list<dict<any>> = []
        for reference in references
            const [found, truncated] = Sinks(lines, reference[0], reference[1])
            descriptions->extend(found)
            work.truncated = work.truncated || truncated
        endfor
        if !empty(descriptions)
            asks->add([file, lines, supertype, descriptions])
        endif
    endfor
    if empty(asks)
        Show(search, [], native)
        return
    endif
    # counted before the first request: an answer can come at once
    work.pending = len(asks)
    for [file, lines, supertype, descriptions] in asks
        AskForMapper(search, work, native, file, lines, supertype, descriptions)
    endfor
enddef

# Where the mapper of a generated implementation is: jdtls resolves the name the implementation extends.
def AskForMapper(search: dict<any>, work: dict<any>, native: list<dict<any>>, file: string, lines: list<string>,
        supertype: list<number>, descriptions: list<dict<any>>)
    const id: number = search.server.rpc_a('textDocument/definition', {
        textDocument: {uri: lsp#util#LspFileToUri(file)},
        position: Position(lines, supertype[0], supertype[1]),
    }, (_, result, _) => Guarded(search, () => MapperFound(search, work, native, descriptions, result)))
    if id < 0
        MapperFound(search, work, native, descriptions, null)
    endif
enddef

def MapperFound(search: dict<any>, work: dict<any>, native: list<dict<any>>, descriptions: list<dict<any>>, result: any)
    const location: any = type(result) == v:t_list ? get(result, 0, {}) : result
    const uri: string = type(location) == v:t_dict ? get(location, 'uri', get(location, 'targetUri', '')) : ''
    if !empty(uri) && uri !~# '^jdt://'
        const mapper_file = lsp#util#LspUriToFile(uri)
        const mapper_lines = LinesOf(mapper_file)
        # only a type that is a mapper: other generators write *Impl classes too
        if mapper_lines[: 399]->match('\C@Mapper\>') >= 0
            for item in MappingsFor(mapper_lines, descriptions, search.names)
                work.mappings->add(MappingLocation(mapper_file, mapper_lines, item))
            endfor
        endif
    endif
    work.pending -= 1
    if work.pending <= 0
        if work.truncated
            notify.Warn($'MapStruct: some mappings may be missing (paths nested deeper than {max_depth} levels)')
        endif
        # in the order of the mapper, whatever order the references came in
        var mappings: list<dict<any>> = work.mappings
        Show(search, mappings->sort(ByFileAndLine), native)
    endif
enddef

def ByFileAndLine(first: dict<any>, second: dict<any>): number
    if first.uri !=# second.uri
        return first.uri ># second.uri ? 1 : -1
    endif
    return first.range.start.line - second.range.start.line
enddef

def IsTest(location: dict<any>): bool
    return tolower(get(location, 'uri', '')) =~# '/test/'
enddef

# The lines of the mappers first, then the references of the production code, then the ones of the tests: in
# the window `gr` has in every language. With classes of libraries among them: in the quickfix list, which
# can name such a class.
def Show(search: dict<any>, mappings: list<dict<any>>, native: list<dict<any>>)
    if search.cancelled
        return
    endif
    ClearNote()
    var seen: dict<bool> = {}
    var locations: list<dict<any>> = []
    for location in mappings + native->copy()->filter((_, item) => !IsTest(item)) + native->copy()->filter((_, item) => IsTest(item))
        const key = LocationKey(location)
        if !seen->has_key(key)
            seen[key] = true
            locations->add(location)
        endif
    endfor
    const failure = empty(search.errors) ? '' : search.errors[0]
    if empty(locations)
        if empty(failure)
            notify.Info($'No references to {search.word} found')
        else
            notify.Error($'jdtls could not search the references of {search.word}: {failure}')
        endif
        return
    endif
    if !empty(failure)
        notify.Warn($'References of {search.word}: a part of the search failed ({failure}), the list can be incomplete')
    endif
    const title = 'References' .. (empty(mappings) ? '' : $' ({len(mappings)} in mappers)') .. search.title
    if get(search, 'library', false)
        jdtls.QuickfixLocations(locations, $'{title}: {search.word}')
        return
    endif
    const server: dict<any> = search.server
    if get(server, 'needOffsetEncoding', false)
        # the lines of the mappers are counted in characters already
        for location in native
            server.decodeLocation(location)
        endfor
    endif
    lsp#symbol#ShowLocations(server, locations, true, title)
enddef

# `gr` in a Java buffer. {scope}: what jdtls searches, 'all' (with the libraries), 'main' (without the
# tests) or 'projectOnly'; without it a file of the project is searched for in the project only.
export def References(scope: string = '')
    const server = exists('g:loaded_lsp') ? lsp#buffer#CurbufGetServerByName('jdtls') : {}
    if empty(server) || !get(server, 'running', false)
        notify.Warn('jdtls is not attached to this buffer')
        return
    endif
    if !empty(scope) && scopes->index(scope) < 0
        notify.Warn($'Unknown search scope {scope} ({scopes->join(", ")})')
        return
    endif
    const word = expand('<cword>')
    if empty(word)
        notify.Info('No symbol under the cursor')
        return
    endif
    Abandon(latest)
    listener_flush()
    const lines = getline(1, '$')
    const file = expand('%:p')
    const lnum = line('.')
    const word_start = col('.') - 1 - len(matchstr(strpart(getline('.'), 0, col('.') - 1), '\k*$'))
    # a type has no accessors and is not a part of a path
    const augment = word !~# '^\u' || word =~# '^[A-Z0-9_]\+$'
    const names = augment ? SiblingNames(word) : [word]
    var positions = [[lnum, col('.') - 1]]
    if augment
        for sibling in SiblingPositions(lines, lnum, names)
            if sibling != [lnum, word_start]
                positions->add(sibling)
            endif
        endfor
    endif
    # a file of the project: without the libraries. Code of a library keeps the configured scope.
    const in_project = file !~# '^\a[A-Za-z0-9+.-]*://' && !jdtls.IsOutside(file)
    const wanted = empty(scope) ? (in_project ? project_scope : '') : scope
    var search = {
        server: server,
        word: word,
        names: names,
        file: file,
        lnum: lnum,
        augment: augment,
        title: empty(scope) ? '' : $' [{scope}]',
        Restore: OverrideScope(server, wanted),
        pending: len(positions),
        requests: [],
        locations: [],
        seen: {},
        errors: [],
        cancelled: false,
        timer: 0,
    }
    latest = search
    search.timer = timer_start(overdue_ms, (_) => Overdue(search))
    echo $'References of {word}: searching…'
    const uri = lsp#util#LspFileToUri(file)
    for position in positions
        const id: number = server.rpc_a('textDocument/references', {
            textDocument: {uri: uri},
            position: Position(lines, position[0], position[1]),
            context: {includeDeclaration: true},
        }, (_, result, error) => Answered(search, result, error))
        if id < 0
            Answered(search, null, {message: 'jdtls is not running'})
        else
            search.requests->add(id)
        endif
    endfor
enddef