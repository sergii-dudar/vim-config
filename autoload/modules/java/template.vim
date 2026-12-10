vim9script
# Templates for new Java files (lua/modules/java/file-template and its LuaSnip templates in the Neovim config).
# A file that is created empty inside a Java source root gets its package line and a type that fits its name
# and package: FooTest in src/test is a JUnit class, a class in *.service a Spring @Service, in *.dto a Lombok
# value class, anything else a plain class.
#
# • Context — {package, source_set, class} of a path; {} outside src/<set>/java and for package-info / module-info
# • Resolve — [template, choice] the rules give a context
# • Snippet — the lines of a template in snippet syntax: $1, ${1:name}, ${1|a,b|}, $0
# • Plain — the same lines as plain text, and where the cursor belongs
# • OnFileType — fill the buffer when it is a new, empty Java file (called for an empty Java buffer)
# • Insert — put a template into the current buffer, which must be empty
# • Command — :FileTemplate [name] [choice]; without a name: a menu
# • Names / Complete — the names of the templates
#
# The text is expanded by vim-vsnip, so <Tab> walks through its fields; with g:file_template_plain = true (or
# without vim-vsnip) it is inserted as plain text. g:file_template_enabled = false switches the automatic part
# off.

import autoload 'utils/notify.vim'

# The rules are tried from top to bottom and the first match wins. Every field of a rule must match; a rule
# without a field matches everything. The globs of one field are alternatives: `*` is any text (dots too), `?`
# one character, and the whole text must match ("*.listeners" is com.acme.listeners, not com.acme.listeners.x).
#   filename    the class name, as it is written
#   packages    the package, in any case
#   source_set  main, test, integrationTest, ..., in any case
#   choice      the variant of a template that has several (see Snippet)
const rules: list<dict<any>> = [
    # the class name is the strongest signal, it wins over the package
    {snippet: 'test', filename: ['*Test', '*Tests', '*TestCase', '*IT', '*ITCase'], source_set: ['*test*']},
    {snippet: 'exception', filename: ['*Exception', '*Error']},
    {snippet: 'controller', filename: ['*Controller', '*Resource', '*Endpoint']},
    {snippet: 'mapper', filename: ['*Mapper']},
    {snippet: 'repository', filename: ['*Repository', '*Dao']},
    {snippet: 'properties', filename: ['*Properties', '*Props']},
    {snippet: 'component', filename: ['*Config', '*Configuration'], choice: 2},
    {snippet: 'component', filename: ['*Service', '*ServiceImpl'], choice: 3},
    {snippet: 'usecase', filename: ['*UseCase', '*Usecase', '*Interactor']},
    {snippet: 'gateway', filename: ['*Gateway']},
    {snippet: 'util', filename: ['*Util', '*Utils', '*Helper', '*Helpers']},
    # then the package
    {snippet: 'util', packages: ['*.util', '*.utils', '*.helper', '*.helpers', '*.support']},
    {snippet: 'usecase', packages: ['*.usecase', '*.usecases', '*.interaction', '*.interactions', '*.interactor', '*.interactors']},
    {snippet: 'gateway', packages: ['*.gateway', '*.gateways']},
    {snippet: 'controller', packages: ['*.controller', '*.controllers', '*.rest', '*.web', '*.api', '*.endpoint', '*.endpoints',
        '*.resource', '*.resources']},
    {snippet: 'mapper', packages: ['*.mapper', '*.mappers', '*.converter', '*.converters']},
    {snippet: 'repository', packages: ['*.repository', '*.repositories', '*.dao']},
    {snippet: 'properties', packages: ['*.property', '*.properties', '*.prop', '*.props']},
    {snippet: 'component', packages: ['*.config', '*.configs', '*.configuration', '*.configurations'], choice: 2},
    {snippet: 'component', packages: ['*.service', '*.services'], choice: 3},
    {snippet: 'component', choice: 1, packages: ['*.component', '*.components', '*.client', '*.clients', '*.adapter', '*.adapters',
        '*.listener', '*.listeners', '*.consumer', '*.consumers', '*.producer', '*.producers', '*.scheduler', '*.schedulers',
        '*.job', '*.jobs']},
    {snippet: 'immutable', packages: ['*.model', '*.models', '*.domain', '*.value', '*.vo', '*.dto', '*.dtos', '*.request',
        '*.requests', '*.response', '*.responses', '*.payload', '*.payloads', '*.command', '*.commands', '*.query', '*.queries',
        '*.event', '*.events']},
    {snippet: 'mutable', packages: ['*.entity', '*.entities']},
    {snippet: 'enum', packages: ['*.enum', '*.enums', '*.enumeration', '*.enumerations', '*.type', '*.types', '*.status',
        '*.statuses']},
    {snippet: 'interface', packages: ['*.spi', '*.port', '*.ports', '*.contract', '*.contracts', '*.facade', '*.facades']},
    {snippet: 'exception', packages: ['*.exception', '*.exceptions', '*.error', '*.errors']},
    # everything else
    {snippet: 'class'},
]

# name -> what the menu of :FileTemplate says
const descriptions = {
    class: 'Plain class',
    abstract: 'Abstract class',
    interface: 'Interface',
    enum: 'Enum',
    record: 'Record',
    exception: 'Exception class',
    test: 'JUnit 5 test class',
    util: 'Lombok @UtilityClass',
    immutable: 'Lombok @Value + @Builder  (2: @Value(staticConstructor = "of"))',
    mutable: 'Lombok @Data + @Builder',
    mapper: 'MapStruct @Mapper',
    repository: 'Spring Data repository',
    properties: 'Spring @ConfigurationProperties record',
    controller: 'Spring @RestController',
    component: 'Spring @Component  (2: @Configuration, 3: @Service, 4: @Repository)',
    usecase: 'Use case component  (2: extends a class)',
    gateway: 'Gateway component',
}

const lombok_component_imports = [
    'import lombok.RequiredArgsConstructor;',
    'import lombok.extern.slf4j.Slf4j;',
    'import lombok.AccessLevel;',
    'import lombok.experimental.FieldDefaults;',
]
const lombok_component_annotations = [
    '@RequiredArgsConstructor',
    '@FieldDefaults(level = AccessLevel.PRIVATE, makeFinal = true)',
]
# files of a source root that declare no type named after them
const no_type_files = ['package-info', 'module-info']

# --- which template -----------------------------------------------------------------------------------------

export def Context(path: string): dict<string>
    # the last src/<set>/java of the path: the directory of a module can have a "src" of its own above it
    const parts = matchlist(path, '^.*/src/\([^/]\+\)/java/\(.*\)\.java$')
    if empty(parts)
        return {}
    endif
    const class_name = fnamemodify(parts[2], ':t')
    if no_type_files->index(class_name) >= 0
        return {}
    endif
    const directory = parts[2] =~# '/' ? fnamemodify(parts[2], ':h') : ''
    return {package: directory->tr('/', '.'), source_set: parts[1], class: class_name}
enddef

def MatchesAny(globs: list<string>, text: string, ignore_case: bool): bool
    for glob in globs
        const pattern = glob2regpat(glob)
        if ignore_case ? text =~? pattern : text =~# pattern
            return true
        endif
    endfor
    return false
enddef

export def Resolve(context: dict<string>): list<any>
    for rule in rules
        if rule->has_key('filename') && !MatchesAny(rule.filename, context.class, false)
            continue
        endif
        if rule->has_key('packages') && !MatchesAny(rule.packages, context.package, true)
            continue
        endif
        if rule->has_key('source_set') && !MatchesAny(rule.source_set, context.source_set, true)
            continue
        endif
        return [rule.snippet, get(rule, 'choice', 1)]
    endfor
    return ['class', 1]
enddef

export def Names(): list<string>
    return descriptions->keys()->sort()
enddef

# Completion of :FileTemplate.
export def Complete(arg_lead: string, _cmd_line: string, _cursor_pos: number): list<string>
    return Names()->filter((_, name) => stridx(name, arg_lead) == 0)
enddef

# --- the text of a template -----------------------------------------------------------------------------------

# A field with a list to pick from; {preferred} (from 1) comes first and is what stands in the text.
def Choice(field: number, options: list<string>, preferred: number): string
    const first = options[max([0, min([preferred, len(options)]) - 1])]
    const ordered = [first] + options->copy()->filter((_, option) => option !=# first)
    return '${' .. field .. '|' .. ordered->mapnew((_, option) => escape(option, ',|\'))->join(',') .. '|}'
enddef

# The type itself, without the package line. {choice} is the variant: the stereotype of `component`, the
# annotations of `immutable`, `implements UseCase` or `extends` of `usecase`, the first annotation of `mapper`.
def Body(name: string, class_name: string, choice: number): list<string>
    const empty_type = ['', "\t$0", '}']
    if name ==# 'abstract'
        return [$'public abstract class {class_name} {{'] + empty_type
    elseif name ==# 'interface'
        return [$'public interface {class_name} {{'] + empty_type
    elseif name ==# 'enum'
        return [$'public enum {class_name} {{', '', "\t${1:VALUE};"] + empty_type
    elseif name ==# 'record'
        return [$'public record {class_name}($1) {{'] + empty_type
    elseif name ==# 'exception'
        return [
            $'public class {class_name} extends ' .. Choice(1, ['RuntimeException', 'Exception', 'ParentException'], choice) .. ' {',
            '',
            $"\tpublic {class_name}(String message) {{",
            "\t\tsuper(message);",
            "\t}",
            '',
            $"\tpublic {class_name}(String message, Throwable cause) {{",
            "\t\tsuper(message, cause);",
            "\t}",
        ] + empty_type
    elseif name ==# 'test'
        return [
            'import org.assertj.core.api.Assertions;',
            'import org.junit.jupiter.api.Test;',
            '',
            $'class {class_name} {{',
            '',
            "\t@Test",
            "\tvoid ${1:shouldDoSomething}() {",
            "\t\t$0",
            "\t}",
            '}',
        ]
    elseif name ==# 'util'
        return [
            'import lombok.experimental.UtilityClass;',
            '',
            '@UtilityClass',
            $'public class {class_name} {{',
            '',
            "\tpublic static ${1:Result} ${2:methodName}(${3:Input} ${4:param}) {",
            "\t\t$0",
            "\t}",
            '}',
        ]
    elseif name ==# 'immutable'
        return ['import lombok.Builder;', 'import lombok.Value;', '']
            + (choice == 2 ? ['@Value(staticConstructor = "of")'] : ['@Value', '@Builder'])
            + [$'public class {class_name} {{'] + empty_type
    elseif name ==# 'mutable'
        return ['import lombok.Builder;', 'import lombok.Data;', '', '@Data', '@Builder', $'public class {class_name} {{'] + empty_type
    elseif name ==# 'mapper'
        return [
            'import org.mapstruct.Mapper;',
            'import org.mapstruct.ReportingPolicy;',
            '',
            Choice(1, ['@Mapper(unmappedTargetPolicy = ReportingPolicy.ERROR)', '@Mapper'], choice),
            'public ' .. Choice(2, ['interface', 'abstract class'], 1) .. $' {class_name} {{',
        ] + empty_type
    elseif name ==# 'repository'
        return [
            'import org.springframework.data.jpa.repository.JpaRepository;',
            'import org.springframework.stereotype.Repository;',
            '',
            '@Repository',
            $'public interface {class_name} extends JpaRepository<${{1:Entity}}, ${{2:Long}}> {{',
        ] + empty_type
    elseif name ==# 'properties'
        return [
            'import org.springframework.boot.context.properties.ConfigurationProperties;',
            'import org.springframework.validation.annotation.Validated;',
            '',
            '@Validated',
            '@ConfigurationProperties',
            $'public record {class_name}($0) {{',
            '',
            '}',
        ]
    elseif name ==# 'controller'
        return lombok_component_imports + ['import org.springframework.web.bind.annotation.RestController;', '', '@Slf4j', '@RestController']
            + lombok_component_annotations + [$'public class {class_name} {{'] + empty_type
    elseif name ==# 'component'
        return lombok_component_imports + [
            'import org.springframework.stereotype.Component;',
            'import org.springframework.context.annotation.Configuration;',
            'import org.springframework.stereotype.Repository;',
            'import org.springframework.stereotype.Service;',
            '',
            '@Slf4j',
            Choice(1, ['@Component', '@Configuration', '@Service', '@Repository'], choice),
        ] + lombok_component_annotations + [$'public class {class_name} {{'] + empty_type
    elseif name ==# 'usecase'
        const parent = choice == 2 ? 'extends $1' : 'implements UseCase$1<$2>'
        return lombok_component_imports + ['import org.springframework.stereotype.Component;', '', '@Slf4j', '@Component']
            + lombok_component_annotations + [
            $'public class {class_name} {parent} {{',
            '',
            "\t@Override",
            "\tpublic ${3:Output} execute(${4:Input} ${5:input}) {",
            "\t\t$0",
            "\t}",
            '}',
        ]
    elseif name ==# 'gateway'
        return lombok_component_imports + ['import org.springframework.stereotype.Component;', '', '@Slf4j', '@Component']
            + lombok_component_annotations + [$'public class {class_name} implements ${{1}}Gateway {{'] + empty_type
    endif
    return [$'public class {class_name} {{'] + empty_type
enddef

# The whole file of {context} in snippet syntax.
export def Snippet(name: string, context: dict<string>, choice: number = 1): list<string>
    const package_lines = empty(context.package) ? [] : [$'package {context.package};', '']
    return package_lines + Body(name, context.class, choice)
enddef

# [lines, line, column]: the snippet as plain text (the first of every list, the default of every field) and the
# place of $0.
export def Plain(snippet: list<string>): list<any>
    const indent = &expandtab ? repeat(' ', shiftwidth()) : "\t"
    var lines: list<string> = []
    var cursor = [1, 1]
    for line in snippet
        var text = line
            ->substitute('\${\d\+|\(\%(\\.\|[^,|\\]\)*\)\%(\\.\|[^|\\]\)*|}', '\=substitute(submatch(1), "\\\\\\(.\\)", "\\1", "g")', 'g')
            ->substitute('\${\d\+:\([^}]*\)}', '\1', 'g')
            ->substitute('\${[1-9]\d*}\|\$[1-9]\d*', '', 'g')
            ->substitute("\t", indent, 'g')
        const stop = match(text, '\$0\|\${0}')
        if stop >= 0
            text = text->substitute('\$0\|\${0}', '', '')
            # a line that only waits for text stays empty: no white space is left behind
            text = text =~# '^\s*$' ? '' : text
            cursor = [len(lines) + 1, min([stop + 1, max([len(text), 1])])]
        endif
        lines->add(text)
    endfor
    return [lines, cursor[0], cursor[1]]
enddef

# --- putting it into the buffer ---------------------------------------------------------------------------------

# Nothing can be lost: a normal buffer that can be written, with no text and no change.
def IsBlankBuffer(): bool
    return empty(&buftype) && &modifiable && !&readonly && !&modified && line('$') == 1 && empty(getline(1))
enddef

def UseSnippets(): bool
    if get(g:, 'file_template_plain', false) || !exists('g:plugs') || !g:plugs->has_key('vim-vsnip')
        return false
    endif
    if !exists('g:loaded_vsnip')
        # the snippet plugins come with the first insert (plugins/lsp.vim): here they are needed before it
        plug#load('vim-vsnip', 'vim-vsnip-integ')
    endif
    return exists('g:loaded_vsnip')
enddef

# {name} into the current buffer, which is empty. Returns false, with a message, when it cannot be done.
export def Insert(name: string, choice: number = 1): bool
    if !descriptions->has_key(name)
        notify.Warn($'No file template "{name}": {Names()->join(", ")}')
        return false
    endif
    const context = Context(expand('%:p'))
    if empty(context)
        notify.Warn('A file template needs a Java file inside src/<set>/java (and not package-info / module-info)')
        return false
    endif
    if line('$') > 1 || !empty(getline(1))
        notify.Warn('The buffer is not empty: a file template is for a new file')
        return false
    endif
    const snippet = Snippet(name, context, choice)
    if UseSnippets()
        cursor(1, 1)
        # A snippet of another buffer that was left unfinished is still "active": the new text would be merged
        # into it and <Tab> would no longer find the fields.
        vsnip#deactivate()
        vsnip#anonymous(snippet->join("\n"))
    else
        const [lines, lnum, column] = Plain(snippet)
        setline(1, lines)
        cursor(lnum, column)
    endif
    b:file_template_applied = name
    return true
enddef

# The automatic part: {buf} is a Java buffer that may be a new file. It is looked at once Vim is idle, when
# the buffer is read and shown.
export def OnFileType(buf: number)
    if !get(g:, 'file_template_enabled', true) || getbufvar(buf, 'file_template_applied', '') !=# ''
        return
    endif
    timer_start(0, (_) => {
        if bufnr() != buf || !IsBlankBuffer() || getbufvar(buf, 'file_template_applied', '') !=# ''
            return
        endif
        const path = expand('%:p')
        # the file is missing or empty: getfsize() is -1 or 0
        if empty(path) || getfsize(path) > 0 || getfsize(path) == -2
            return
        endif
        const context = Context(path)
        if empty(context)
            return
        endif
        const [name, choice] = Resolve(context)
        Insert(name, choice)
    })
enddef

def Menu()
    const names = Names()
    const width = max(names->mapnew((_, name) => len(name)))
    popup_menu(names->mapnew((_, name) => printf($'%-{width}s  %s', name, descriptions[name])), {
        title: ' File template ',
        callback: (_, picked) => {
            if picked > 0
                Insert(names[picked - 1])
            endif
        },
    })
enddef

# :FileTemplate [name] [choice]
export def Command(...args: list<string>)
    if empty(args)
        Menu()
    else
        Insert(args[0], len(args) > 1 ? max([str2nr(args[1]), 1]) : 1)
    endif
enddef