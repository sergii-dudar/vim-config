vim9script
# autoload/modules/java/jdtls.vim against a real jdtls and a small Maven project: root and server definition,
# attach, diagnostics, definition, library classes (jdt://), completion, formatting, actions of a line, a run
# right after a save, rename and move, a wiped workspace. Skipped without jdtls or java.

import autoload 'modules/java/jdtls.vim'
import autoload 'modules/java/trace.vim'
import autoload 'modules/java/move.vim'
import autoload 'modules/java/mapstruct.vim'
import autoload 'modules/runner.vim'
import autoload 'utils/langserver.vim'
import autoload 'utils/format.vim'
# The LSP plugin comes with the first file of a language (plugins/lsp.vim): here it is imported before that.
plug#load('lsp')
import autoload 'lsp/lsp.vim'

def WriteProject()
    mkdir('src/main/java/demo', 'p')
    mkdir('.git')
    writefile([
        '<?xml version="1.0" encoding="UTF-8"?>',
        '<project xmlns="http://maven.apache.org/POM/4.0.0">',
        '    <modelVersion>4.0.0</modelVersion>',
        '    <groupId>demo</groupId>',
        '    <artifactId>demo</artifactId>',
        '    <version>1.0</version>',
        '    <properties>',
        '        <maven.compiler.source>21</maven.compiler.source>',
        '        <maven.compiler.target>21</maven.compiler.target>',
        '        <project.build.sourceEncoding>UTF-8</project.build.sourceEncoding>',
        '    </properties>',
        '</project>',
    ], 'pom.xml')
    writefile([
        'package demo;',
        '',
        'public class Greeter {',
        '',
        '    public String greet(String name) {',
        '        return "hello " + name;',
        '    }',
        '}',
    ], 'src/main/java/demo/Greeter.java')
    writefile([
        'package demo;',
        '',
        'import java.util.List;',
        '',
        'public class App {',
        '',
        '    public static void main(String[] args) {',
        '        Greeter greeter = new Greeter();',
        '        List<String> names = List.of("a", "b");',
        '        System.out.println(greeter.greet(names.get(0)));',
        '        int unused = undefinedSymbol;',
        '    }',
        '}',
    ], 'src/main/java/demo/App.java')
    # a test class that follows its class when that is renamed or moved
    mkdir('src/test/java/demo', 'p')
    writefile([
        'package demo;',
        '',
        'class GreeterTest {',
        '',
        '    private final Greeter greeter = new Greeter();',
        '}',
    ], 'src/test/java/demo/GreeterTest.java')
enddef

def Test()
    langserver.EnsureToolPath()
    # --- without a project
    g:Equal('no root outside a Java project', '', jdtls.Root('/'))
    g:Equal('no server definition without a root', {}, jdtls.Server())
    g:Check('cache directory is keyed by name and path', jdtls.CacheDir('/a/proj') =~# '/vim/jdtls/proj-[0-9a-f]\{8}$')
    g:Check('two clones do not share a workspace', jdtls.CacheDir('/a/proj') !=# jdtls.CacheDir('/b/proj'))

    if !executable('jdtls') || !executable('java')
        return
    endif

    # --- a Maven project; the root is found from a directory below it as well
    const root = getcwd()
    WriteProject()
    g:Equal('root from a source directory', root, jdtls.Root(root .. '/src/main/java/demo'))
    const settings = jdtls.Settings(root)
    g:Equal('importers follow the build tool', [true, false],
        [settings.java.import.maven.enabled, settings.java.import.gradle.enabled])
    g:Check('paths of the settings are expanded', settings.java.home !~# '^\~')
    g:Check('a file of another project is outside', jdtls.IsOutside('/tmp/Other.java'))
    g:Check('a file of this project is inside', !jdtls.IsOutside(root .. '/src/main/java/demo/App.java'))
    g:Check('a library class belongs to the server', !jdtls.IsOutside('jdt://contents/x/Y.class'))

    const server = jdtls.Server()
    if empty(server)
        g:Check('server definition for the project', false)
        return
    endif
    g:Equal('server name', 'jdtls', server.name)
    g:Check('workspace directories in the arguments', server.args->index('-data') > 0)
    g:Equal('the plugin finds the same root', ['.git/'], server.rootSearch)

    # the project stays where the server was registered, wherever the working directory goes
    execute 'cd' fnameescape($TEST_TMP)
    g:Equal('the root does not follow the working directory', root, jdtls.Root())
    g:Check('a file of the project is still inside', !jdtls.IsOutside(root .. '/src/main/java/demo/App.java'))
    g:Check('a file of the new working directory is outside', jdtls.IsOutside($TEST_TMP .. '/Other.java'))
    execute 'cd' fnameescape(root)

    # --- the real server
    g:LspEnable()
    edit src/main/java/demo/App.java
    g:Equal('file type', 'java', &filetype)
    g:Check('jdtls gets ready', g:WaitFor(() => g:LspServerReady(), 90000))
    g:Equal('attached server', 'jdtls', langserver.Names())
    g:Check('the error is reported', g:WaitFor(() => get(langserver.DiagnosticCounts(), 'Error', 0) > 0, 120000))
    g:Check('gd goes through the Java module', maparg('gd', 'n') =~# 'Goto')

    cursor(10, 36)
    jdtls.Goto('definition')
    g:Equal('definition in the project', ['Greeter.java', 5], [expand('%:t'), line('.')])

    buffer App.java
    cursor(9, 9)
    jdtls.Goto('definition')
    g:Check('definition in a library opens a class file', bufname() =~# '^jdt://contents/java.base/java.util/List')
    g:Check('the class file has its source', line('$') > 100 && getline('.') =~# 'interface List')
    g:Equal('the class file is read-only java', ['java', false], [&filetype, &modifiable])
    search('\<Collection\>', 'c')
    jdtls.Goto('definition')
    g:Check('from a class file into another one', bufname() =~# '^jdt://contents/java.base/java.util/Collection')

    buffer App.java
    cursor(10, 36)
    const client = lsp.Server()
    const completion = client.rpc('textDocument/completion', client.getTextDocPosition(false))
    const result: any = get(completion, 'result', {})
    const items: list<any> = type(result) == v:t_dict ? get(result, 'items', []) : result
    g:Check('completion offers greet', items->indexof((_, item) => item.label =~# '^greet') >= 0)

    # the formatter of Java buffers is the server (Eclipse profile of the settings)
    g:Equal('no command-line formatter for java', [], format.Formatter())
    setline(8, '        Greeter   greeter=new Greeter( );')
    format.Buffer()
    g:Equal('formatted by jdtls', '        Greeter greeter = new Greeter();', getline(8))
    set nomodified

    # --- classes by name: a class of the project is a file, a class of the JDK a jdt:// buffer
    # The index of a project that was just imported is still being built: asked again until the project class
    # is in it.
    var lookup = {answered: false, found: {}}
    for _ in range(20)
        lookup.answered = false
        jdtls.ClassLocations(['demo.Greeter', 'java.util.ArrayList', 'no.such.Clazz'], (found: dict<string>) => {
            lookup.found = found
            lookup.answered = true
        })
        g:WaitFor(() => lookup.answered == true, 20000)
        if lookup.found->has_key('demo.Greeter')
            break
        endif
        sleep 1
    endfor
    g:Check('jdtls answers the class lookup', lookup.answered == true)
    g:Equal('a class of the project', getcwd() .. '/src/main/java/demo/Greeter.java', get(lookup.found, 'demo.Greeter', ''))
    g:Check('a class of the JDK', get(lookup.found, 'java.util.ArrayList', '') =~# '^jdt://contents/java.base/java.util/ArrayList')
    g:Check('an unknown class is left out', !lookup.found->has_key('no.such.Clazz'))

    # --- a stack trace: frames in the JDK and in the project
    trace.ToQuickfix([
        'java.lang.IllegalStateException: boom',
        "\tat java.base/java.util.ArrayList.add(ArrayList.java:455)",
        "\tat demo.Greeter.greet(Greeter.java:6)",
        "\tat no.such.Clazz.call(Clazz.java:1)",
    ])
    g:Check('the trace becomes a quickfix list', g:WaitFor(() => getqflist({title: 0}).title ==# 'Java trace', 20000))
    const frames = getqflist()
    g:Equal('frames with a known class', 2, len(frames))
    g:Check('frame in the JDK', bufname(frames[0].bufnr) =~# '^jdt://contents/java.base/java.util/ArrayList' && frames[0].lnum == 455)
    g:Equal('frame in the project', ['Greeter.java', 6], [fnamemodify(bufname(frames[1].bufnr), ':t'), frames[1].lnum])
    g:Equal('the quickfix window shows the file of a library class, not its address',
        'ArrayList.java|455| ★ ( 1 ) java.util.ArrayList.add', getbufline(getqflist({qfbufnr: 0}).qfbufnr, 1)[0])
    cfirst
    g:Check('the JDK frame opens the source of the class', line('$') > 400 && line('.') == 455 && search('class ArrayList', 'nw') > 0)
    cclose

    # --- inside a class file: hover and references (the LSP plugin does not attach to these buffers)
    g:Check('keys of a class file', maparg('K', 'n', false, true)->get('buffer', 0) == 1 && maparg('gr', 'n', false, true)->get('buffer', 0) == 1)
    search('private Object\[\] \zsgrow(int minCapacity)', 'w')
    jdtls.ClassFileHover()
    const hover_text = popup_list()->mapnew((_, id) => getbufline(winbufnr(id), 1, '$')->join("\n"))->join("\n")
    g:Check('hover in a class file', hover_text =~# 'grow')
    popup_clear()
    jdtls.ClassFileReferences()
    const references = getqflist({title: 0, items: 0})
    g:Equal('references in a class file: title', 'references: grow', references.title)
    g:Check('the declaration and its callers', len(references.items) >= 2)
    g:Check('they are in the class file', bufname(references.items[0].bufnr) =~# '^jdt://contents/java.base/java.util/ArrayList')
    g:Check('shown by file name', getbufline(getqflist({qfbufnr: 0}).qfbufnr, 1)[0] =~# '^ArrayList.java|\d\+| ')
    cclose
    buffer App.java

    # --- refactorings of the exact selection (the LSP plugin itself sends whole lines)
    edit!
    sleep 500m
    g:Check('the extract keys exist', !empty(maparg('<Space>cxv', 'x')) && !empty(maparg('<Space>cxm', 'x')))
    g:Equal('code actions of a selection: the key of the Java buffer', 1, maparg('<Space>ca', 'x', false, true)->get('buffer', 0))
    cursor(10, stridx(getline(10), 'names.get(0)') + 1)
    feedkeys("v11l\<Space>cxv", 'xt')
    g:Check('extract variable: a declaration for the selected expression',
        g:WaitFor(() => getline(10) =~# '^\s*String \w\+ = names\.get(0);$', 10000))
    g:Check('what jdtls writes is indented with spaces, as the buffer is', getline(10) =~# '^ \{8}\S' && getline(11) =~# '^ \{8}\S')
    g:Check('extract variable: the expression is replaced', getline(11) =~# 'greeter\.greet(\w\+)' && getline(11) !~# 'names\.get')
    cursor(11, 1)
    feedkeys("V\<Space>cxm", 'xt')
    g:Check('extract method: the selected line becomes a method', g:WaitFor(() => search('\<extracted(', 'nw') > 0, 10000))
    # nothing to extract at a place without an expression
    cursor(1, 1)
    feedkeys("\<Space>cxc", 'xt')
    g:Check('no action: it says so', g:utils#notify#History()->join("\n") =~# 'jdtls does not offer this here\|jdtls has no code action here')
    edit!

    # --- an action of the line by its title (<leader>ce, <leader>cc): the titles are patterns with alternatives
    sleep 500m
    setline(9, '        java.util.function.Function<String, String> upper = text -> { return text.trim(); };')
    cursor(9, stridx(getline(9), '->') + 1)
    jdtls.LineAction('body')
    g:Check('the body of a lambda: from a block to an expression', g:WaitFor(() => getline(9) =~# 'text -> text\.trim();', 15000))
    jdtls.LineAction('body')
    g:Check('and back to a block', g:WaitFor(() => getline(9) =~# 'text -> {$', 15000))
    edit!
    sleep 500m
    setline(9, '        ArrayList<String> unknown = null;')
    listener_flush()
    g:Check('jdtls reports the type it does not know', g:WaitFor(() => !empty(lsp#diag#GetDiagsByLine(bufnr(), 9)), 30000))
    cursor(9, 12)
    jdtls.LineAction('context')
    g:Check('the first fitting action of the line: the missing import', g:WaitFor(() => search('^import java\.util\.ArrayList;', 'nw') > 0, 15000))
    cursor(1, 1)
    jdtls.LineAction('body')
    g:Check('no such action at the cursor: it says so', g:utils#notify#History()->join("\n") =~# 'jdtls does not offer this at the cursor\|jdtls has no code action here')
    edit!

    # --- a run right after a save: jdtls compiles the saved file a moment later, the JVM waits for that
    writefile(['package demo;', '', 'public class Hello {', '', '    public static void main(String[] args) {',
        '        System.out.println("version-one");', '    }', '}'], 'src/main/java/demo/Hello.java')
    edit src/main/java/demo/Hello.java
    g:Check('jdtls takes the new class', g:WaitFor(() => langserver.Names() =~# 'jdtls', 20000))
    g:Check('and compiles it', g:WaitFor(() => filereadable(root .. '/target/classes/demo/Hello.class'), 60000))
    # What the run that starts now prints: a new output buffer, the command ended, its text arrived (the
    # process can end before the window has all of its output).
    var last_run = -1
    const Printed = (): string => {
        g:WaitFor(() => bufnr('^run: ') > 0 && bufnr('^run: ') != last_run, 60000)
        g:WaitFor(() => !runner.IsRunning(), 30000)
        const Output = (): string => getbufline(bufnr('^run: '), 1, '$')->join("\n")
        g:WaitFor(() => Output() =~# 'version-', 5000)
        last_run = bufnr('^run: ')
        return matchstr(Output(), 'version-[a-z-]\+')
    }
    for version in ['version-two', 'version-three', 'version-four']
        setline(6, $'        System.out.println("{version}");')
        runner.RunCurrent()
        g:Equal('a run right after a save has the class of the saved text', version, Printed())
    endfor
    # the same after an auto-save (the buffer is left): jdtls hears of that save too and compiles
    setline(6, '        System.out.println("version-auto-saved");')
    doautocmd <nomodeline> BufLeave
    g:Check('leaving the buffer saved it', !&modified)
    runner.RunCurrent()
    g:Equal('a run after an auto-save has the class of the saved text', 'version-auto-saved', Printed())
    only!
    buffer App.java
    delete('src/main/java/demo/Hello.java')

    # --- MapStruct: gd on a part of a path goes to the member, through the helper server and jdtls
    if filereadable(expand('~/tools/java-extensions/mapstruct/mapstruct-path-explorer-repo/target/mapstruct-path-explorer.jar'))
        writefile([
            'package demo;',
            '',
            'import java.awt.Point;',
            'import java.util.Locale;',
            '',
            'public interface PointMapper {',
            '',
            '    @Mapping(target = "location", source = "locale.country")',
            '    Point toPoint(Locale locale);',
            '}',
        ], 'src/main/java/demo/PointMapper.java')
        edit src/main/java/demo/PointMapper.java
        g:Check('jdtls takes the mapper', g:WaitFor(() => langserver.Names() =~# 'jdtls', 20000))
        cursor(8, stridx(getline(8), 'country') + 3)
        jdtls.Goto('definition')
        g:Check('gd on a source path: the getter in the class of the JDK',
            g:WaitFor(() => bufname() =~# '^jdt://contents/java.base/java.util/Locale' && getline('.') =~# '\<getCountry\s*(', 30000))
        buffer PointMapper.java
        cursor(8, stridx(getline(8), 'location') + 3)
        jdtls.Goto('definition')
        g:Check('gd on a target path: the setter of the returned type',
            g:WaitFor(() => bufname() =~# '^jdt://contents/java.desktop/java.awt/Point' && getline('.') =~# '\<setLocation\s*(', 30000))
        mapstruct.Stop()
        buffer App.java
        delete('src/main/java/demo/PointMapper.java')
    endif

    # --- rename and move: the type, the package line, imports and references follow; so do the tests
    g:java_move_tests = 'always'
    const sources = getcwd() .. '/src/main/java/demo'
    const tests = getcwd() .. '/src/test/java/demo'
    edit src/main/java/demo/Greeter.java
    const greeter_window = win_getid()
    cursor(5, 5)
    g:Check('rename a class with its file', move.Move(sources .. '/Greeter.java', sources .. '/Welcomer.java'))
    g:Equal('the file has its new name', [1, 0], [filereadable(sources .. '/Welcomer.java'), filereadable(sources .. '/Greeter.java')])
    g:Equal('the type is renamed', 'public class Welcomer {', readfile(sources .. '/Welcomer.java')[2])
    g:Equal('the window shows the new file, the cursor where it was', [sources .. '/Welcomer.java', 5], [expand('%:p'), line('.')])
    g:Equal('no buffer of the old name is left', -1, bufnr(sources .. '/Greeter.java'))
    g:Check('a reference in another file is updated on disk', readfile(sources .. '/App.java')->index('        Welcomer greeter = new Welcomer();') >= 0)
    g:Equal('the test class follows, renamed', ['class WelcomerTest {', '', '    private final Welcomer greeter = new Welcomer();'],
        filereadable(tests .. '/WelcomerTest.java') ? readfile(tests .. '/WelcomerTest.java')[2 : 4] : [])

    g:Check('move a class to a new package', move.Move(sources .. '/Welcomer.java', sources .. '/util/Welcomer.java'))
    g:Equal('its package line follows', 'package demo.util;', get(readfile(sources .. '/util/Welcomer.java'), 0, ''))
    g:Check('the file that uses it imports it', readfile(sources .. '/App.java')->index('import demo.util.Welcomer;') >= 0)
    g:Equal('the test class follows into the package', 'package demo.util;',
        filereadable(tests .. '/util/WelcomerTest.java') ? readfile(tests .. '/util/WelcomerTest.java')[0] : '')

    g:Check('rename a package', move.Move(sources .. '/util', sources .. '/tools'))
    g:Equal('the package line of its class', 'package demo.tools;', get(readfile(sources .. '/tools/Welcomer.java'), 0, ''))
    g:Check('the import of the class', readfile(sources .. '/App.java')->index('import demo.tools.Welcomer;') >= 0)
    g:Equal('the old directory is gone', 0, isdirectory(sources .. '/util'))
    g:Equal('the test package follows', 'package demo.tools;',
        filereadable(tests .. '/tools/WelcomerTest.java') ? readfile(tests .. '/tools/WelcomerTest.java')[0] : '')
    g:Equal('the window followed every move', sources .. '/tools/Welcomer.java', fnamemodify(bufname(winbufnr(greeter_window)), ':p'))

    g:Check('not onto a file that exists', !move.Move(sources .. '/tools/Welcomer.java', sources .. '/App.java'))
    g:Check('it says why', g:utils#notify#History()->join("\n") =~# 'exists already')
    buffer App.java
    # The refactoring wrote this file from its buffer, not through a :write. Vim must not ask now whether to
    # overwrite a file that changed since it was read (here nobody could answer: the test would end).
    append(line('$'), '// written after the refactoring')
    noautocmd write
    g:Equal('a buffer the refactoring changed is written without a question', '// written after the refactoring', readfile(sources .. '/App.java')[-1])

    # --- the workspace is wiped and jdtls starts again: the new server is told of the open buffers
    const first_job = string(jdtls.Running().job)
    jdtls.WipeDataAndRestart(true)
    g:Check('jdtls runs again, as another process',
        g:WaitFor(() => !empty(jdtls.Running()) && string(jdtls.Running().job) !=# first_job && g:LspServerReady(), 120000))
    g:Equal('the buffer has its server again', 'jdtls', langserver.Names())
    # what is typed and not saved: only a server that was told of the buffer knows it
    const errors_before = get(langserver.DiagnosticCounts(), 'Error', 0)
    append(line('$') - 1, ['    int broken = notDeclaredAnywhere;', '    int alsoBroken = norThisOne;'])
    listener_flush()
    g:Check('the new server follows the text of the buffer', g:WaitFor(() => get(langserver.DiagnosticCounts(), 'Error', 0) >= errors_before + 2, 120000))
    edit!

    # --- a Java file of another project is kept away from this server
    execute 'edit' fnameescape($TEST_TMP .. '/Other.java')
    g:Equal('outside file type', 'java.outside', &filetype)
    g:Equal('no server for the outside file', '', langserver.Names())
    g:Equal('java syntax is kept', 'java', &syntax)
enddef

g:RunTest(Test)