vim9script
# autoload/modules/java/mapstruct.vim: what the cursor is in (read from the text of the mapper), what the
# server is asked, and — when the server jar and Java are there — a whole lookup against the real server, with
# JDK classes as the mapped types. No language server: the types are resolved by the imports of the file.

import autoload 'modules/java/mapstruct.vim'

const mapper = [
    'package demo;',                                                          # 1
    '',
    'import java.awt.Point;',
    'import java.time.DayOfWeek;',
    'import java.util.Locale;',                                               # 5
    'import java.util.Map;',
    '',
    '@Mapper',
    'public interface PointMapper {',
    '',                                                                       # 10
    '    @Mapping(target = "lo", source = "locale.displayN")',
    '    @Mapping(target = "x", ignore = true)',
    '    Point toPoint(Locale locale);',
    '',
    '    @Mapping(',                                                          # 15
    '        target = "",',
    '        source = "a.")',
    '    void update(Locale a, Point b, @MappingTarget Map.Entry<String, Point> entry, @Context Object ctx);',
    '',
    '    @ValueMapping(source = "MO", target = "")',                          # 20
    '    DayOfWeek toDay(java.time.Month month);',
    '',
    '    default String name(Point point) { return String.valueOf(point.x); }',
    '',
    '    @Mapping(target = "", source = "")',                                 # 25
    '    java.util.AbstractMap.SimpleEntry<String, Point> toEntry(Point point);',
    '}',
]

# The column of the cursor in insert mode when it stands right behind {text} on line {lnum}.
def After(lnum: number, text: string): number
    return stridx(mapper[lnum - 1], text) + len(text) + 1
enddef

def TestContext()
    g:Equal('target: what is typed, where it begins, the line of the annotation',
        {annotation: 'Mapping', attribute: 'target', typed: 'lo', start: 23, lnum: 11},
        mapstruct.AnnotationContext(mapper, 11, After(11, 'target = "lo')))
    const source = mapstruct.AnnotationContext(mapper, 11, After(11, 'locale.displayN'))
    g:Equal('source, the second string of the line', ['source', 'locale.displayN'], [source.attribute, source.typed])
    g:Equal('an empty string', '', mapstruct.AnnotationContext(mapper, 12, After(12, 'target = "')).typed)
    g:Equal('behind the closing quote: not in a string', {}, mapstruct.AnnotationContext(mapper, 11, After(11, 'target = "lo"')))
    g:Equal('behind the annotation', {}, mapstruct.AnnotationContext(mapper, 11, len(mapper[10]) + 1))
    g:Equal('in the declaration of a method', {}, mapstruct.AnnotationContext(mapper, 13, After(13, 'Point to')))
    g:Equal('an annotation over several lines', {annotation: 'Mapping', attribute: 'source', typed: 'a.', start: 18, lnum: 15},
        mapstruct.AnnotationContext(mapper, 17, After(17, 'source = "a.')))
    g:Equal('a value mapping', ['ValueMapping', 'source', 'MO'],
        mapstruct.AnnotationContext(mapper, 20, After(20, 'source = "MO'))->values()->filter((_, v) => type(v) == v:t_string)->sort((a, b) => a ==# 'ValueMapping' ? -1 : b ==# 'ValueMapping' ? 1 : a ==# 'source' ? -1 : 1))
    g:Equal('text before it with other letters', 'x',
        mapstruct.AnnotationContext(['    // примітка', '    @Mapping(target = "x")'], 2, 25).typed)

    const to_point = mapstruct.MethodSignature(mapper, 11)
    g:Equal('the method below the annotations', ['Point', 'toPoint', 13], [to_point.return_type, to_point.name, to_point.lnum])
    g:Equal('its parameter', [{type: 'Locale', name: 'locale', annotations: []}], to_point.params)
    const update = mapstruct.MethodSignature(mapper, 15)
    g:Equal('a method with four parameters', ['void', 'update', 4], [update.return_type, update.name, len(update.params)])
    g:Equal('type arguments are left out, the annotation is kept', {type: 'Map.Entry', name: 'entry', annotations: ['MappingTarget']}, update.params[2])
    g:Equal('a type with its package', 'java.time.Month', mapstruct.MethodSignature(mapper, 20).params[0].type)
    const with_body = mapstruct.MethodSignature(['    @Named("n")', '    default String name(Point point) { return String.valueOf(point.x); }'], 1)
    g:Equal('a method with a body: the brackets of its parameters', ['String', 'name', [{type: 'Point', name: 'point', annotations: []}]],
        [with_body.return_type, with_body.name, with_body.params])
    g:Equal('no method below', {}, mapstruct.MethodSignature(['@Mapping(target = "x")'], 1))
enddef

def TestRequest()
    const Resolve = (name: string) => get({Point: 'java.awt.Point', Locale: 'java.util.Locale', 'Map.Entry': 'java.util.Map$Entry', DayOfWeek: 'java.time.DayOfWeek'}, name, name =~# '\.' ? name : '')
    const Request = (lnum: number, text: string): dict<any> => {
        const context = mapstruct.AnnotationContext(mapper, lnum, After(lnum, text))
        return mapstruct.RequestParams(context, mapstruct.MethodSignature(mapper, context.lnum), Resolve)
    }
    g:Equal('target: the type the method returns', {params: {sources: [{name: '$target', type: 'java.awt.Point'}], pathExpression: '', isEnum: false}, prefix: 'lo', start: 23},
        Request(11, 'target = "lo'))
    const source = Request(11, 'locale.displayN')
    g:Equal('source: a path that begins with a parameter goes without its name', [[{name: 'locale', type: 'java.util.Locale'}], '', 'displayN'],
        [source.params.sources, source.params.pathExpression, source.prefix])
    g:Equal('the completed part begins behind the last dot', stridx(mapper[10], 'displayN'), source.start)

    const update_target = Request(16, 'target = "')
    g:Equal('target of an update method: the @MappingTarget parameter, a nested type', [{name: '$target', type: 'java.util.Map$Entry'}], update_target.params.sources)
    const update_source = Request(17, 'source = "a.')
    g:Equal('source: the named one of several parameters', [[{name: 'a', type: 'java.util.Locale'}], ''], [update_source.params.sources, update_source.params.pathExpression])
    const all_sources = mapstruct.RequestParams({annotation: 'Mapping', attribute: 'source', typed: '', start: 5, lnum: 15}, mapstruct.MethodSignature(mapper, 15), Resolve)
    g:Equal('source, nothing typed: the parameters that are sources', ['a', 'b'], all_sources.params.sources->mapnew((_, s) => s.name))

    const value = Request(20, 'source = "MO')
    g:Equal('value mapping: the enum of the parameter, no path', [[{name: 'month', type: 'java.time.Month'}], '', true, 'MO'],
        [value.params.sources, value.params.pathExpression, value.params.isEnum, value.prefix])
    g:Equal('another attribute: nothing to ask', {}, mapstruct.RequestParams({annotation: 'Mapping', attribute: 'qualifiedByName', typed: '', start: 1, lnum: 11}, mapstruct.MethodSignature(mapper, 11), Resolve))

    const result = {completions: [{name: 'location', type: 'java.awt.Point', kind: 'GETTER'}, {name: 'x', type: 'int', kind: 'FIELD'}, {name: 'Lower', type: 'java.util.List<java.lang.String>', kind: 'SETTER'}]}
    g:Equal('items: the members that begin with what is typed, any case', ['location', 'Lower'], mapstruct.Items(result, 'lo')->mapnew((_, item) => item.word))
    g:Equal('the type without its packages', 'List<String>', mapstruct.Items(result, 'Lo')[1].menu)
    g:Check('an icon for the kind', !empty(mapstruct.Items(result, 'Lo')[1].kind) && mapstruct.Items(result, 'Lo')[1].kind_hlgroup ==# 'Identifier')
    g:Equal('nothing typed: all', 3, len(mapstruct.Items(result, '')))
    # a nested type keeps its outer class: only the packages go ('ignorecase' is set in this config)
    const nested = {completions: [{name: 'entry', type: 'java.util.Map.Entry<java.lang.String, org.acme.Outer.Inner>', kind: 'FIELD'}]}
    g:Equal('a nested type: the outer class is no package', 'Map.Entry<String, Outer.Inner>', mapstruct.Items(nested, '')[0].menu)
enddef

# The part of a path under the cursor when the cursor is on the character {offset} of {text} in line {lnum}.
def On(lnum: number, text: string, offset: number = 0): dict<any>
    return mapstruct.PathItemAt(mapper, lnum, stridx(mapper[lnum - 1], text) + 1 + offset)
enddef

def TestGoto()
    g:Equal('on the last part of a path', ['source', 'locale.displayN', 'displayN'],
        [On(11, 'displayN', 3).attribute, On(11, 'displayN', 3).typed, On(11, 'displayN', 3).member])
    g:Equal('on the first part: the path ends there', ['locale', 'locale'], [On(11, 'locale.dis').typed, On(11, 'locale.dis').member])
    g:Equal('on the dot: the part before it', 'locale', On(11, '.displayN').member)
    g:Equal('on a target', ['target', 'lo'], [On(11, 'lo"').attribute, On(11, 'lo"').member])
    g:Equal('on the name of the attribute: not a path', {}, On(11, 'target'))
    g:Equal('in the declaration of a method', {}, On(13, 'toPoint'))

    # where a class declares a member
    const beans = [
        'package demo.model;',                                    # 1
        '',
        'public class Person {',
        '',
        '    private String name;',                               # 5
        '    private boolean active;',
        '',
        '    public String getName() {',                          # 8
        '        return name;',
        '    }',
        '',
        '    public void setName(String name) {',                 # 12
        '        this.name = name;',
        '    }',
        '',
        '    public boolean isActive() {',                        # 16
        '        return active;',
        '    }',
        '',
        '    public static class Inner {',                        # 20
        '',
        '        private String name;',                           # 22
        '    }',
        '}',
        '',
        'enum Status {',                                          # 26
        '    NEW,',
        '    ACTIVE;',                                            # 28
        '',
        '    String label() { return Status.NEW.name(); }',
        '}',
        '',
        'record Point(int x, String label) {',                    # 33
        '}',
    ]
    g:Equal('a source is read: the getter', [8, 19], mapstruct.FindMember(beans, 'Person', 'name', 'source'))
    g:Equal('a target is written: the setter', [12, 17], mapstruct.FindMember(beans, 'Person', 'name', 'target'))
    g:Equal('a boolean getter', [16, 20], mapstruct.FindMember(beans, 'Person', 'active', 'source'))
    g:Equal('no setter (Lombok): the field', [6, 21], mapstruct.FindMember(beans, 'Person', 'active', 'target'))
    g:Equal('a nested class: its own member, not the one of the outer class', [22, 24], mapstruct.FindMember(beans, 'Inner', 'name', 'source'))
    g:Equal('an enum constant, not its use', [28, 5], mapstruct.FindMember(beans, 'Status', 'ACTIVE', 'source', true))
    g:Equal('the first constant', [27, 5], mapstruct.FindMember(beans, 'Status', 'NEW', 'target', true))
    g:Equal('a component of a record', [33, 28], mapstruct.FindMember(beans, 'Point', 'label', 'source'))
    g:Equal('no such member', [0, 0], mapstruct.FindMember(beans, 'Person', 'nothing', 'source'))
    g:Equal('no such class', [0, 0], mapstruct.FindMember(beans, 'Other', 'name', 'source'))

    # a type that is written with its package: nested classes are joined by "$" for the class loader
    g:Equal('a class with its package', 'a.b.model.Charges', mapstruct.QualifiedBinaryName('a.b.model.Charges'))
    g:Equal('a nested class with its package', 'a.b.model.Charges$Charge', mapstruct.QualifiedBinaryName('a.b.model.Charges.Charge'))
    g:Equal('two levels of nesting', 'java.util.Map$Entry$Deep', mapstruct.QualifiedBinaryName('java.util.Map.Entry.Deep'))

    # the name of a parameter is the parameter: no server is asked
    writefile(mapper, 'GotoMapper.java')
    edit GotoMapper.java
    cursor(11, stridx(mapper[10], 'locale.dis') + 2)
    g:Check('on a path: the key is taken', mapstruct.GotoPathItem())
    g:Equal('the parameter of the method', [13, stridx(mapper[12], 'locale)') + 1], [line('.'), col('.')])
    cursor(13, 10)
    g:Check('not on a path: left to the key as it is elsewhere', !mapstruct.GotoPathItem())
    # an annotation inside @Mappings({ ... }) belongs to the method below the container
    const container = ['@Mappings({', '    @Mapping(target = "a", source = "b"),', '    @Mapping(target = "c", source = "d")', '})', 'Point toPoint(Locale locale);']
    g:Equal('inside @Mappings', 'toPoint', mapstruct.MethodSignature(container, 2).name)
    set nomodified
    enew!
enddef

# The source of the completion menu, asked in insert mode right behind {text} of line {lnum} for its column:
# [the column, whether it claimed the place for itself].
def AskSource(lnum: number, text: string): list<any>
    g:test_start = -9
    g:test_claimed = false
    # the expression of <C-r>= is legacy script
    execute $"normal! {lnum}G{After(lnum, text)}|i\<C-r>=execute('let g:test_start = modules#java#mapstruct#Source(1, \"\") | let g:test_claimed = utils#completion#Claimed()')\<CR>\<Esc>"
    return [g:test_start, g:test_claimed]
enddef

# The real server, when it is installed.
def TestServer()
    const jar = expand('~/tools/java-extensions/mapstruct/mapstruct-path-explorer-repo/target/mapstruct-path-explorer.jar')
    if !filereadable(jar) || (!executable(expand('~/.sdkman/candidates/java/current/bin/java')) && !executable('java'))
        return
    endif
    # JDK classes are on every class path
    g:java_mapstruct_classpath = []
    writefile(mapper, 'PointMapper.java')
    edit PointMapper.java
    var answer = {done: false, items: [], start: -1}
    const Wait = (): bool => {
        var waited = 0
        while !answer.done && waited < 20000
            sleep 50m
            waited += 50
        endwhile
        return answer.done == true
    }
    const Ask = (lnum: number, text: string) => {
        answer = {done: false, items: [], start: -1}
        mapstruct.Lookup((items, start, _, _) => {
            answer = {done: true, items: items->mapnew((_, item) => item.word), start: start}
        }, lnum, After(lnum, text))
    }
    Ask(11, 'target = "lo')
    g:Check('the server starts and answers', Wait() && mapstruct.IsConnected())
    g:Equal('target: a member of java.awt.Point', ['location'], answer.items)
    g:Equal('where the completed text begins', 23, answer.start)
    Ask(11, 'locale.displayN')
    g:Check('source: members of java.util.Locale by their beginning', Wait() && answer.items->index('displayName') >= 0 && answer.items->index('country') < 0)
    Ask(16, 'target = "')
    g:Check('target of an update method: a nested type (Map.Entry)', Wait() && answer.items->index('value') >= 0)
    Ask(17, 'source = "')
    g:Check('source without a path: the parameters', Wait() && answer.items == ['a', 'b'])
    Ask(25, 'target = "')
    g:Check('a return type written with its package, a nested class (AbstractMap.SimpleEntry)', Wait() && answer.items->index('value') >= 0)
    Ask(25, 'source = "')
    g:Check('one source parameter: its properties, and the parameter itself', Wait() && answer.items->index('x') >= 0 && answer.items->index('point') >= 0)
    Ask(11, 'source = "loc')
    g:Check('the parameter by its beginning', Wait() && answer.items->index('locale') >= 0)
    Ask(20, 'source = "M')
    g:Check('value mapping, source: the constants of the enum of the parameter', Wait() && answer.items == ['MARCH', 'MAY'])
    Ask(20, 'target = "')
    g:Check('value mapping, target: the constants of the returned enum', Wait() && len(answer.items) == 7 && answer.items->index('MONDAY') >= 0)
    # the source of the completion menu: Vim asks it for the column, then for the items
    g:Equal('the source: the column of the part of the path, and the place is its own',
        [After(11, 'target = "') - 1, true], AskSource(11, 'target = "lo'))
    sleep 500m
    g:Equal('its items for what is typed', ['location'], mapstruct.Source(0, 'lo')->mapnew((_, item) => item.word))
    const every = mapstruct.Source(0, '')->mapnew((_, item) => item.word)
    g:Check('for nothing typed: every member, the menu narrows them down', every->index('location') >= 0 && every->index('x') >= 0)
    g:Check('each with the name of the source', mapstruct.Source(0, 'lo')[0].menu =~# 'MapStruct$')
    g:Equal('outside a path the source has nothing, and the others are free', [-2, false], AskSource(13, 'Point toPo'))

    mapstruct.Stop()
    g:Check('stop', !mapstruct.IsConnected() && getftype($'/tmp/mapstruct-vim-{getpid()}.sock') ==# '')
    set nomodified
    enew!
enddef

def Test()
    TestContext()
    TestRequest()
    TestGoto()
    TestServer()
enddef

g:RunTest(Test)