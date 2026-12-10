vim9script
# autoload/modules/java/startup.vim: the look at the build output after jdtls has started. What counts as
# missing is tried on trees of files; that jdtls brings missing classes back by itself is tried with a real
# server (skipped without jdtls or java).

import autoload 'modules/java/startup.vim'
import autoload 'utils/langserver.vim'
# The LSP plugin comes with the first file of a language (plugins/lsp.vim): here it is imported before that.
plug#load('lsp')

def MakeFile(path: string, lines: list<string> = [''])
    mkdir(fnamemodify(path, ':h'), 'p')
    writefile(lines, path)
enddef

def WaitFor(Condition: func(): bool, limit_ms: number): bool
    var waited = 0
    while waited < limit_ms
        if Condition()
            return true
        endif
        try
            sleep 200m
        catch /E630/
            # see Restart
        endtry
        waited += 200
    endwhile
    return false
enddef

# What startup.Missing hands over, waited for: it searches the sources in the background.
def Missing(root: string, projects: list<string>): dict<list<string>>
    var answers: list<dict<list<string>>> = []
    startup.Missing(root, projects, (missing) => {
        answers->add(missing)
    })
    var waited = 0
    while empty(answers) && waited < 10000
        sleep 10m
        waited += 10
    endwhile
    return get(answers, 0, {})
enddef

def TestMissing()
    const root = getcwd() .. '/tree'
    # the root module: built, its mapper has an implementation
    MakeFile(root .. '/pom.xml')
    MakeFile(root .. '/src/main/java/a/Foo.java', ['package a;', 'public class Foo {}'])
    MakeFile(root .. '/src/main/java/a/FooMapper.java', ['package a;', '@Mapper', 'public interface FooMapper {}'])
    MakeFile(root .. '/target/classes/a/Foo.class')
    MakeFile(root .. '/target/generated-sources/annotations/a/FooMapperImpl.java')
    var projects = [root]
    g:Equal('everything is there', {modules: [], mappers: []}, Missing(root, projects))

    # a second module that was never built; its mapper of the test sources has its implementation
    MakeFile(root .. '/module-b/pom.xml')
    MakeFile(root .. '/module-b/src/main/java/b/Bar.java', ['package b;', 'public class Bar {}'])
    MakeFile(root .. '/module-b/src/main/java/b/BarMapper.java', ['package b;', '@Mapper(componentModel = "spring")', 'public abstract class BarMapper {}'])
    MakeFile(root .. '/module-b/src/test/java/b/TestMapper.java', ['package b;', '@Mapper', 'interface TestMapper {}'])
    MakeFile(root .. '/module-b/target/generated-test-sources/test-annotations/b/TestMapperImpl.java')
    g:Equal('a directory with a build file that is no project of jdtls is not judged', {modules: [], mappers: []}, Missing(root, projects))
    projects->add(root .. '/module-b')
    g:Equal('a module without class files, a mapper without implementation',
        {modules: ['module-b'], mappers: ['module-b/src/main/java/b/BarMapper.java']}, Missing(root, projects))

    # what is no mapper with an implementation of that name
    MakeFile(root .. '/src/main/java/a/Outer.java', ['package a;', 'public class Outer {', '    @Mapper', '    interface Inner {}', '}'])
    MakeFile(root .. '/src/main/java/a/Shared.java', ['package a;', '@MapperConfig', 'public interface Shared {}'])
    MakeFile(root .. '/src/main/java/a/Notes.java', ['package a;', '// @Mapper is described here', 'public class Notes {}'])
    g:Equal('a nested mapper, a shared configuration, a comment: not looked for',
        ['module-b/src/main/java/b/BarMapper.java'], Missing(root, projects).mappers)

    # the root module loses its output
    delete(root .. '/target', 'rf')
    g:Equal('the root module goes by its name; its mapper is missing now too, in the order of the names',
        {modules: ['tree', 'module-b'], mappers: ['module-b/src/main/java/b/BarMapper.java', 'src/main/java/a/FooMapper.java']},
        Missing(root, projects))

    # a module of another build tool is not judged
    MakeFile(root .. '/gradle-mod/build.gradle')
    MakeFile(root .. '/gradle-mod/src/main/java/g/GMapper.java', ['package g;', '@Mapper', 'public interface GMapper {}'])
    projects->add(root .. '/gradle-mod')
    g:Check('a Gradle module is left out', Missing(root, projects).mappers->index('gradle-mod/src/main/java/g/GMapper.java') < 0
        && Missing(root, projects).modules->index('gradle-mod') < 0)
    # the project jdtls keeps for files without one lies outside the root
    g:Equal('a project outside the root is left out', Missing(root, projects), Missing(root, projects + ['/somewhere/jdt.ls-java-project']))

    # a project that names its implementations itself
    MakeFile(root .. '/src/main/java/a/Named.java', ['package a;', '@MapperConfig(implementationName = "<CLASS_NAME>Generated")', 'public interface Named {}'])
    g:Equal('implementations with names of their own: the mappers are not judged', [], Missing(root, projects).mappers)
    g:Equal('the class files still are', ['tree', 'module-b'], Missing(root, projects).modules)
    g:Equal('no projects: nothing is missing', {modules: [], mappers: []}, Missing(root, []))
    g:Equal('the address of a project as jdtls writes it, and as others do', ['/a/my project', '/a/b'],
        [startup.ProjectDir('file:/a/my%20project/'), startup.ProjectDir('file:///a/b')])
    # jdtls names its projects by their real paths
    system($'ln -s {shellescape(root)} {shellescape(getcwd() .. "/link")}')
    g:Equal('a root behind a symbolic link', ['tree', 'module-b'], Missing(getcwd() .. '/link', projects).modules)
    # the tree must not be taken for modules of the project of the next test
    delete(getcwd() .. '/link')
    delete(root, 'rf')
enddef

def TestOddTrees()
    # a directory that cannot be read
    var root = getcwd() .. '/locked'
    MakeFile(root .. '/pom.xml')
    MakeFile(root .. '/src/main/java/a/Foo.java', ['package a;', 'public class Foo {}'])
    mkdir(root .. '/target/classes/a', 'p')
    setfperm(root .. '/target/classes/a', '---------')
    g:Equal('a directory that cannot be read: the module is not judged', {modules: [], mappers: []}, Missing(root, [root]))
    setfperm(root .. '/target/classes/a', 'rwxr-xr-x')
    delete(root, 'rf')

    # many mappers, a colon in a path, more than the annotation on its line
    root = getcwd() .. '/many'
    MakeFile(root .. '/pom.xml')
    MakeFile(root .. '/target/classes/p/X.class')
    var expected: list<string> = []
    for index in range(40)
        const name = printf('M%02dMapper', index)
        MakeFile($'{root}/src/main/java/p/{name}.java', ['package p;', '@Mapper', $'public interface {name} ' .. '{}'])
        expected->add($'src/main/java/p/{name}.java')
    endfor
    g:Equal('the mappers come in the order of their names', expected, Missing(root, [root]).mappers)
    MakeFile(root .. '/src/main/java/p/Odd:Mapper.java', ['package p;', '    @Mapper(uses = {A.class})  // implementationless', 'interface Odd:Mapper {}'])
    g:Check('a colon in a path, a comment behind the annotation', Missing(root, [root]).mappers->index('src/main/java/p/Odd:Mapper.java') >= 0)
    delete(root, 'rf')
enddef

# The server of the buffer is stopped and started again. While it stops, the LSP plugin can still try to answer
# it (E630: write while not connected): that is not what is tried here.
def Wait(ms: number)
    var waited = 0
    while waited < ms
        try
            sleep 200m
        catch /E630/
        endtry
        waited += 200
    endwhile
enddef

def Restart()
    try
        execute 'LspServer restart'
    catch /E630/
    endtry
    Wait(1000)
enddef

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
    writefile(['package demo;', '', 'public class Greeter {', '}'], 'src/main/java/demo/Greeter.java')
enddef

def TestWithServer()
    langserver.EnsureToolPath()
    if !executable('jdtls') || !executable('java')
        return
    endif
    WriteProject()
    const class_file = getcwd() .. '/target/classes/demo/Greeter.class'
    g:LspEnable()
    edit src/main/java/demo/Greeter.java
    g:Check('jdtls gets ready', WaitFor(() => g:LspServerReady(), 120000))
    g:Check('the project is built at its first start', WaitFor(() => filereadable(class_file), 120000))
    g:Equal('nothing is missing then', {modules: [], mappers: []}, Missing(getcwd(), [getcwd()]))

    # the output goes away behind the back of jdtls (mvn clean); the server starts again
    delete(getcwd() .. '/target', 'rf')
    Restart()
    g:Check('after the next start the classes come back without a key', WaitFor(() => filereadable(class_file), 120000))
    g:Check('and it is said why', execute('messages') =~# 'no class files in .*reloading the build configuration')

    # switched off: the look is not taken
    g:java_startup_check = false
    delete(getcwd() .. '/target', 'rf')
    Restart()
    WaitFor(() => g:LspServerReady(), 120000)
    Wait(8000)
    g:Check('switched off: nothing is done', !filereadable(class_file))
    unlet g:java_startup_check
    set nomodified
enddef

def Test()
    TestMissing()
    TestOddTrees()
    TestWithServer()
enddef

g:RunTest(Test)