vim9script
# Run and test Java without Maven or Gradle in the loop: the classes jdtls compiled, with the class path jdtls
# knows (lua/plugins/overseer/tasks/lang/java-runner.lua and lua/modules/java/junit/ in the Neovim config).
#
# • RunCommand — the command that runs the main class of the current buffer
# • Test — run tests with the JUnit console launcher: 'method' (under the cursor), 'file', 'all' (the module)
# • TestCommand — the command of such a test run
# • WithDebugAgent — the same command with a JVM that waits for the debugger (jdwp_port)
# • WhenBuilt — call a function once jdtls has compiled what was saved
# • ClassName — fully qualified name of the class of the current buffer
# • TestMethod — name of the test method the cursor is in ('' when it is in none)
# • MethodPattern — what the launcher selects that method by
# • ModulePath — directory of the Maven / Gradle module of the current buffer
# • ClassPath — class path of the current buffer from jdtls: scope 'runtime' or 'test'
# • Newest — of jars in directories named by their version, the one of the highest version
#
# A command of this module carries `after_build`: the runner (autoload/modules/runner.vim) starts it once jdtls
# has compiled what was saved. jdtls does that a moment after the save, and a JVM that starts before it runs
# the classes of before.
#
# After a test run the report of the launcher is read by autoload/modules/java/report.vim.
#
# The JUnit launcher is ~/tools/java-extensions/junit/junit-platform-console-standalone.jar
# (scripts/java/install_junit_console_launcher.sh installs it).

import autoload 'utils/notify.vim'
import autoload 'modules/java/report.vim'
import autoload 'modules/java/jdtls.vim'

const java_bin = expand('~/.sdkman/candidates/java/current/bin/java')
const junit_jar = expand('~/tools/java-extensions/junit/junit-platform-console-standalone.jar')
const jmockit_jar = expand('~/tools/java-extensions/jmockit/jmockit.jar')
const byte_buddy_dir = expand('~/.m2/repository/net/bytebuddy/byte-buddy-agent')
const build_files = ['pom.xml', 'build.gradle', 'build.gradle.kts']

# The JVM waits on this port until the debugger attaches, and says so with `jdwp_ready` in its output.
export const jdwp_port = 5005
export const jdwp_ready = 'Listening for transport dt_socket at address: \d\+'
const test_annotation = '@\%(Test\|ParameterizedTest\|RepeatedTest\|TestFactory\|TestTemplate\)\>'
const method_declaration = '^\s*\%(\%(public\|protected\|private\|static\|final\|synchronized\|abstract\)\s\+\)*[A-Za-z_][A-Za-z0-9_<>\[\],.? ]*\s\+\([A-Za-z_][A-Za-z0-9_]*\)\s*('

def Java(): string
    return executable(java_bin) ? java_bin : 'java'
enddef

export def ModulePath(): string
    var dir = expand('%:p:h')
    while true
        if build_files->indexof((_, name) => filereadable($'{dir}/{name}')) >= 0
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

# `package a.b;` of the buffer + the file name: the top-level class of a Java file is named after the file.
export def ClassName(): string
    const package_line = getline(1, min([line('$'), 60]))->matchstr('^\s*package\s\+[A-Za-z0-9_.]\+\s*;')
    const package_name = matchstr(package_line, 'package\s\+\zs[A-Za-z0-9_.]\+')
    const class_name = expand('%:t:r')
    return empty(package_name) ? class_name : $'{package_name}.{class_name}'
enddef

# The test method around the cursor: the nearest test annotation above it and the method declared after that
# annotation. '' when the cursor is before the first test of the file.
export def TestMethod(): string
    const annotation_line = search(test_annotation, 'bcnW')
    if annotation_line == 0
        return ''
    endif
    for lnum in range(annotation_line, min([annotation_line + 15, line('$')]))
        const text = getline(lnum)
        if text =~# '^\s*@' || text =~# '^\s*$'
            continue
        endif
        const name = matchlist(text, method_declaration)
        if !empty(name)
            return name[1]
        endif
    endfor
    return ''
enddef

def Client(): dict<any>
    const server = exists('g:loaded_lsp') ? lsp#buffer#CurbufGetServerByName('jdtls') : {}
    if empty(server)
        notify.Warn('jdtls is not attached to this buffer: it provides the class path')
    endif
    return server
enddef

export def ClassPath(scope: string): list<string>
    const server = Client()
    if empty(server)
        return []
    endif
    const reply = server.rpc('workspace/executeCommand', {
        command: 'java.project.getClasspaths',
        arguments: [lsp#util#LspFileToUri(expand('%:p')), json_encode({scope: scope})],
    })
    const result: any = get(reply, 'result', {})
    if type(result) != v:t_dict
        notify.Warn('jdtls did not return a class path (is the project still being imported?)')
        return []
    endif
    return get(result, 'classpaths', [])->mapnew((_, path) => $'{path}')
enddef

# KEY=value lines of src/main/resources/dev.application.properties.env of the module.
def EnvFile(module_path: string): dict<string>
    const file = module_path .. '/src/main/resources/dev.application.properties.env'
    var env: dict<string> = {}
    if !filereadable(file)
        return env
    endif
    for line in readfile(file)
        const pair = matchlist(line, '^\s*\%(export\s\+\)\=\([A-Za-z_][A-Za-z0-9_]*\)=\(.*\)$')
        if !empty(pair)
            env[pair[1]] = pair[2]->substitute('^\(["'']\)\(.*\)\1$', '\2', '')
        endif
    endfor
    return env
enddef

export def RunCommand(): dict<any>
    if search('\<static\s\+void\s\+main\s*(', 'cnw') == 0
        notify.Warn('This class has no main method (tests run with <leader>t…)')
        return {}
    endif
    const classpath = ClassPath('runtime')
    if empty(classpath)
        return {}
    endif
    const module_path = ModulePath()
    return {
        cmd: [Java(), '--enable-native-access=ALL-UNNAMED', '-cp', classpath->join(':'), ClassName()],
        cwd: empty(module_path) ? getcwd() : module_path,
        env: EnvFile(module_path),
        title: expand('%:t:r'),
        after_build: true,
    }
enddef

# {spec}: a command of RunCommand() or TestCommand(). The agent goes right after the java program.
export def WithDebugAgent(spec: dict<any>): dict<any>
    if empty(spec)
        return {}
    endif
    var debug_spec = copy(spec)
    debug_spec.cmd = [spec.cmd[0], $'-agentlib:jdwp=transport=dt_socket,server=y,suspend=y,address={jdwp_port}'] + spec.cmd[1 :]
    debug_spec.title = 'debug ' .. get(spec, 'title', '')
    return debug_spec
enddef

# The numbers of the version a jar lies under in a Maven repository: .../1.17.5/name-1.17.5.jar -> [1, 17, 5].
def VersionOf(jar: string): list<number>
    return fnamemodify(jar, ':h:t')->split('[^0-9]\+')->mapnew((_, part) => str2nr(part))
enddef

def ByVersion(first: string, second: string): number
    const [one, other] = [VersionOf(first), VersionOf(second)]
    for index in range(max([len(one), len(other)]))
        const difference = get(one, index, 0) - get(other, index, 0)
        if difference != 0
            return difference
        endif
    endfor
    return 0
enddef

# Of {jars} that lie in directories named by their version, the one of the highest version ('' of none). The
# numbers count, not the text: 1.17.5 is newer than 1.9.16.
export def Newest(jars: list<string>): string
    return empty(jars) ? '' : jars->copy()->sort(ByVersion)[-1]
enddef

# Java agents of the test JVM: JMockit first, then the newest byte-buddy-agent of the local Maven repository
# (Mockito's inline mock maker). A missing jar is left out: the JVM would refuse to start with it.
def AgentArgs(): list<string>
    var args: list<string> = []
    if filereadable(jmockit_jar)
        args->add('-javaagent:' .. jmockit_jar)
    endif
    const byte_buddy = Newest(glob(byte_buddy_dir .. '/*/byte-buddy-agent-*.jar', false, true)
        ->filter((_, jar) => jar !~# '-\%(sources\|javadoc\)\.jar$'))
    if !empty(byte_buddy)
        args->add('-javaagent:' .. byte_buddy)
    endif
    return args
enddef

# What the launcher selects {method} of the top-level class {class_name} by, whatever its parameters are (no
# parameter types have to be resolved). The launcher matches the pattern against "<class>#<method>", and the
# class of a test in a @Nested class is "<class>$<nested class>": the nested classes of the file are let in.
export def MethodPattern(class_name: string, method: string): string
    return '^' .. escape(class_name, '.$') .. '(\$[^#]+)?#' .. method .. '$'
enddef

# The JUnit selector of {kind}: [arguments, title], [] with a message when there is nothing to select.
def Selector(kind: string, module_path: string): list<any>
    const class_name = ClassName()
    if kind == 'all'
        return [['--scan-class-path=' .. module_path .. '/target/test-classes'], 'all tests']
    elseif kind == 'file'
        return [['--select-class=' .. class_name], expand('%:t:r')]
    endif
    const method = TestMethod()
    if empty(method)
        notify.Warn('The cursor is not in a test method')
        return []
    endif
    return [['--select-class=' .. class_name, '--include-methodname=' .. MethodPattern(class_name, method)], $'{expand("%:t:r")}.{method}']
enddef

# The JUnit console launcher command for {kind}: {cmd, cwd, env, title}, {} when it cannot be built.
export def TestCommand(kind: string): dict<any>
    if !filereadable(junit_jar)
        notify.Error($'JUnit console launcher not found: {junit_jar} (scripts/java/install_junit_console_launcher.sh)')
        return {}
    endif
    const module_path = ModulePath()
    if empty(module_path)
        notify.Warn('No pom.xml / build.gradle above this file')
        return {}
    endif
    const selector = Selector(kind, module_path)
    if empty(selector)
        return {}
    endif
    const classpath = ClassPath('test')
    if empty(classpath)
        return {}
    endif
    return {
        cmd: [Java(), '-Dspring.output.ansi.enabled=NEVER'] + AgentArgs() + [
            '-jar', junit_jar, 'execute',
            '--class-path=' .. classpath->join(':'),
            '--reports-dir=' .. module_path .. '/target/junit-report',
            '--fail-if-no-tests',
            '--disable-banner',
            '--details=testfeed',
            '--config=junit.platform.output.capture.stdout=true',
            '--config=junit.platform.output.capture.stderr=true',
            '--include-engine=junit-jupiter',
        ] + selector[0],
        cwd: module_path,
        env: EnvFile(module_path),
        title: 'test ' .. selector[1],
        after_build: true,
        # signs on the test methods, failed tests in the quickfix list
        on_exit: (_) => report.Load(module_path),
    }
enddef

# Call {Then} once jdtls has built what changed: it answers a request for a build when the build is over.
# Without a running jdtls {Then} is called at once. Its answer only starts {Then}, through a timer: the LSP
# plugin drops an error inside the callback of an answer without a word.
export def WhenBuilt(Then: func)
    const server = jdtls.Running()
    if empty(server)
        Then()
        return
    endif
    server.rpc_a('java/buildWorkspace', false, (_, result, _) => {
        # 1: succeeded; an error of the request has no result at all
        if type(result) != v:t_number || result != 1
            notify.Warn('jdtls: the build did not succeed: what runs is what is compiled')
        endif
        timer_start(0, (_) => Then())
    })
enddef

# Save everything and hand the command of the tests to {Run}: the runner, which lets jdtls compile first.
export def Test(kind: string, Run: func)
    if empty(Client())
        return
    endif
    silent! wall
    const spec = TestCommand(kind)
    if !empty(spec)
        Run(spec)
    endif
enddef