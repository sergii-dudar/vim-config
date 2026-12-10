vim9script
# autoload/modules/runner.vim (output window, run / rerun / stop) and the parts of autoload/modules/java/run.vim
# that need no language server (class name, test method under the cursor, module directory).

import autoload 'modules/runner.vim'
import autoload 'modules/java/run.vim' as java

def OutputText(): string
    const buf = bufnr('^run: ')
    return buf > 0 ? getbufline(buf, 1, '$')->join("\n") : ''
enddef

def TestRunner()
    const editor = win_getid()
    runner.Run({cmd: ['/bin/sh', '-c', 'echo first-output; exit 2'], title: 'first'})
    g:Equal('the output window opens below', 2, winnr('$'))
    g:Equal('the focus stays in the editor', editor, win_getid())
    g:Check('the command finishes', g:WaitFor(() => !runner.IsRunning()))
    g:Check('the output is in the window', g:WaitFor(() => OutputText() =~# 'first-output'))

    runner.ToggleOutput()
    g:Equal('toggle hides the output', 1, winnr('$'))
    runner.ToggleOutput()
    g:Equal('toggle shows it again', 2, winnr('$'))
    g:Check('with its text', OutputText() =~# 'first-output')

    runner.RunShell('echo second-output')
    g:Check('a second run finishes', g:WaitFor(() => !runner.IsRunning()))
    g:Check('the window is reused', winnr('$') == 2 && g:WaitFor(() => OutputText() =~# 'second-output'))
    g:Check('the old output is gone', OutputText() !~# 'first-output')

    runner.RunLast()
    g:Check('run last', g:WaitFor(() => !runner.IsRunning()) && g:WaitFor(() => OutputText() =~# 'second-output'))

    runner.Run({cmd: ['/bin/sh', '-c', 'echo started; sleep 30'], title: 'long'})
    g:Check('a long command is running', g:WaitFor(() => runner.IsRunning() && OutputText() =~# 'started'))
    runner.Run({cmd: ['/bin/sh', '-c', 'echo must-not-run']})
    g:Check('no second command while one runs', OutputText() !~# 'must-not-run')
    runner.Stop()
    g:Check('stop ends it', g:WaitFor(() => !runner.IsRunning()))

    # the current file by its file type
    writefile(['echo from-script'], 'script.sh')
    edit script.sh
    runner.RunCurrent()
    g:Check('run current: shell script', g:WaitFor(() => !runner.IsRunning()) && g:WaitFor(() => OutputText() =~# 'from-script'))

    # what vim-test hands over
    g:test#custom_strategies.runner('echo from-vim-test')
    g:Check('vim-test strategy', g:WaitFor(() => !runner.IsRunning()) && g:WaitFor(() => OutputText() =~# 'from-vim-test'))

    # a command of Java starts when jdtls has compiled (none runs here: at once), and says whether it started
    var told: list<bool> = []
    const Told = (started: bool) => {
        told->add(started)
    }
    runner.Run({cmd: ['/bin/sh', '-c', 'echo after-the-build; sleep 30'], title: 'java', after_build: true}, Told)
    g:Check('a command that waits for the build runs', g:WaitFor(() => runner.IsRunning() && OutputText() =~# 'after-the-build'))
    g:Equal('and it is told that it started', [true], told)
    runner.Run({cmd: ['/bin/sh', '-c', 'echo must-not-run']}, Told)
    g:Equal('a command that is refused is told so', [true, false], told)
    runner.Stop()
    g:Check('stop ends it', g:WaitFor(() => !runner.IsRunning()))
    runner.Run({cmd: []}, Told)
    g:Equal('nothing to run: told so', [true, false, false], told)
    only!
enddef

def TestJava()
    mkdir('module/src/test/java/demo/sub', 'p')
    writefile(['<project/>'], 'module/pom.xml')
    writefile([
        'package demo.sub;',
        '',
        'import org.junit.jupiter.api.Test;',
        '',
        'class GreeterTest {',
        '',
        '    private final Greeter greeter = new Greeter();',
        '',
        '    @Test',
        '    void greetsByName() {',
        '        assertEquals("hello bob", greeter.greet("bob"));',
        '    }',
        '',
        '    @ParameterizedTest',
        '    @ValueSource(strings = {"a", "b"})',
        '    public void greetsEveryName(String name) throws Exception {',
        '        assertEquals("hello " + name, greeter.greet(name));',
        '    }',
        '',
        '    @Test',
        '    @DisplayName("generic return type")',
        '    Map<String, List<Integer>> returnsSomething() {',
        '        return Map.of();',
        '    }',
        '}',
    ], 'module/src/test/java/demo/sub/GreeterTest.java')
    edit module/src/test/java/demo/sub/GreeterTest.java
    g:Equal('class name', 'demo.sub.GreeterTest', java.ClassName())
    g:Equal('module directory', getcwd() .. '/module', java.ModulePath())

    cursor(7, 1)
    g:Equal('before the first test', '', java.TestMethod())
    cursor(9, 5)
    g:Equal('on the annotation', 'greetsByName', java.TestMethod())
    cursor(11, 10)
    g:Equal('inside the body', 'greetsByName', java.TestMethod())
    cursor(17, 10)
    g:Equal('parameterized, with modifiers and throws', 'greetsEveryName', java.TestMethod())
    cursor(23, 10)
    g:Equal('a second annotation and a generic return type', 'returnsSomething', java.TestMethod())
    enew!

    # What the launcher selects a method by: a pattern of Java, which reads the same as a "very magic" one of
    # Vim here. The launcher names the method of a @Nested class "<class>$<nested class>#<method>".
    const selects = '\v' .. java.MethodPattern('demo.sub.GreeterTest', 'greets')
    g:Equal('a method of the class, of a nested class, of a class nested in that; no other class, no longer name',
        [true, true, true, false, false, false],
        ['demo.sub.GreeterTest#greets', 'demo.sub.GreeterTest$Inner#greets', 'demo.sub.GreeterTest$Inner$Deeper#greets',
            'demo.sub.GreeterTestX#greets', 'demoXsub.GreeterTest#greets', 'demo.sub.GreeterTest#greetsAll']
            ->mapnew((_, name) => name =~# selects))

    const repository = '/m2/net/bytebuddy/byte-buddy-agent'
    const Jar = (version: string): string => $'{repository}/{version}/byte-buddy-agent-{version}.jar'
    g:Equal('the newest jar goes by the numbers of the versions, not by their text', Jar('1.17.5'),
        java.Newest(['1.14.19', '1.14.9', '1.17.5', '1.9.16']->mapnew((_, version) => Jar(version))))
    g:Equal('1.14.19 is newer than 1.14.9', Jar('1.14.19'), java.Newest([Jar('1.14.19'), Jar('1.14.9')]))
    g:Equal('no jar at all', '', java.Newest([]))
enddef

def Test()
    TestRunner()
    TestJava()
enddef

g:RunTest(Test)