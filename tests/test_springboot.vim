vim9script
# autoload/modules/java/springboot.vim without the two servers: which project is a Spring Boot project, which
# files are its configuration, and the bridge between the Spring server and jdtls, with stand-ins for both.

import autoload 'modules/java/springboot.vim'

var sent: list<any> = []

# A server that notes what it is sent and answers every request at once with {answer}.
def FakeServer(name: string, answer: string): dict<any>
    return {
        sendResponse: (request, result, error) => sent->add([name, 'response', request.id, result, error]),
        sendNotification: (method, params) => sent->add([name, 'notification', method]),
        rpc_a: (method, params, Callback) => FakeRequest(name, answer, method, params, Callback),
    }
enddef

def FakeRequest(name: string, answer: string, method: string, params: dict<any>, Callback: func): number
    sent->add([name, 'request', method, params])
    # as the LSP plugin calls back: the server, the result, the error
    Callback({}, answer, {})
    return 1
enddef

# A request function that answers with two completion items, as the Spring server does in YAML; like the real
# one it returns the number of the request.
def AnswerWithItems(Callback: func): number
    Callback({}, {items: [{label: 'address', filterText: 'server.address'}, {label: 'port'}]}, {})
    return 1
enddef

def TestProject()
    mkdir('boot/service', 'p')
    mkdir('plain/lib', 'p')
    mkdir('nested/a/b', 'p')
    mkdir('built/target', 'p')
    writefile(['<project>', '<parent><artifactId>spring-boot-starter-parent</artifactId></parent>', '</project>'], 'boot/pom.xml')
    writefile(['<project><artifactId>lib</artifactId></project>'], 'plain/pom.xml')
    writefile(['plugins {', "    id 'org.springframework.boot' version '4.0.0'", '}'], 'nested/a/b/build.gradle')
    writefile(['<project>spring-boot</project>'], 'built/target/pom.xml')
    const root = getcwd()
    g:Check('a pom with a Spring Boot parent', springboot.HasSpringBoot(root .. '/boot'))
    g:Check('a pom without', !springboot.HasSpringBoot(root .. '/plain'))
    g:Check('a gradle build of a module two levels down', springboot.HasSpringBoot(root .. '/nested'))
    g:Check('build output is not looked into', !springboot.HasSpringBoot(root .. '/built'))
    g:Check('no such directory', !springboot.HasSpringBoot(root .. '/nothing'))

    g:Equal('application.yml', 'spring-boot-properties-yaml', springboot.ConfigFileType('/p/src/main/resources/application.yml'))
    g:Equal('a profile, .yaml', 'spring-boot-properties-yaml', springboot.ConfigFileType('/p/application-dev.yaml'))
    g:Equal('bootstrap.properties', 'spring-boot-properties', springboot.ConfigFileType('/p/bootstrap.properties'))
    g:Equal('any other yaml', '', springboot.ConfigFileType('/p/docker-compose.yml'))
    g:Equal('a directory named like it does not count', '', springboot.ConfigFileType('/p/application-x/values.yml'))
    g:Check('the jars for jdtls exist, when the package is installed', springboot.Bundles()->indexof((_, jar) => !filereadable(jar)) < 0)

    # the file types of the configuration files behave as YAML / properties
    new
    setlocal filetype=spring-boot-properties-yaml
    g:Equal('yaml highlighting and comments', ['yaml', '# %s'], [get(b:, 'current_syntax', ''), &commentstring])
    setlocal filetype=spring-boot-properties
    g:Equal('properties highlighting', 'jproperties', get(b:, 'current_syntax', ''))
    bwipeout!
enddef

def TestBridge()
    springboot.ResetForTest()
    # not constants: the module puts a function of its own into the Spring server object, as into the real one
    var boot = FakeServer('spring', 'spring-answer')
    var jdt = FakeServer('jdtls', 'jdtls-answer')
    const from_spring = springboot.Server().customRequestHandlers
    const from_jdtls = springboot.JdtlsHandlers()
    g:java_spring_boot_test_jdtls = jdt

    # jdtls announces a Spring Boot project before the Spring server is up: remembered, and jdtls is answered
    sent = []
    from_jdtls['workspace/executeClientCommand'](jdt, {id: 5, params: {command: 'vscode-spring-boot.ls.start', arguments: []}})
    g:Equal('the start command is answered', [['jdtls', 'response', 5, v:null, {}]], sent)
    g:Check('the Spring server is not there yet: remembered', springboot.State().listening_wanted)

    # the Spring server asks for the class paths: jdtls is told the id, the Spring server gets its answer
    sent = []
    from_spring['sts/addClasspathListener'](boot, {id: 1, params: {callbackCommandId: 'sts.callback.1'}})
    g:Equal('listener: jdtls registers it, the Spring server is answered', [
        ['jdtls', 'request', 'workspace/executeCommand', {command: 'sts.java.addClasspathListener', arguments: ['sts.callback.1']}],
        ['spring', 'response', 1, 'jdtls-answer', {}],
    ], sent)
    g:Equal('the id is known', ['sts.callback.1'], springboot.State().callbacks)

    # now that the Spring server is known, the announcement of jdtls goes on to it
    sent = []
    springboot.OnServerAttached()
    g:Equal('the Spring server is told to listen for class paths',
        [['spring', 'request', 'workspace/executeCommand', {command: 'sts.vscode-spring-boot.enableClasspathListening', arguments: [true]}]], sent)
    g:Check('once', !springboot.State().listening_wanted)

    # jdtls reports a class path under that id: on to the Spring server, the answer back to jdtls
    sent = []
    from_jdtls['workspace/executeClientCommand'](jdt, {id: 7, params: {command: 'sts.callback.1', arguments: ['project', false]}})
    g:Equal('class path event: forwarded, answered', [
        ['spring', 'request', 'workspace/executeCommand', {command: 'sts.callback.1', arguments: ['project', false]}],
        ['jdtls', 'response', 7, 'spring-answer', {}],
    ], sent)
    sent = []
    sleep 1700m
    g:Equal('once the events are quiet the settings are sent', [['spring', 'notification', 'workspace/didChangeConfiguration']], sent)
    g:Equal('counted', 1, springboot.State().pushes)

    # a command of jdtls that is not such a callback is not for this client
    sent = []
    from_jdtls['workspace/executeClientCommand'](jdt, {id: 8, params: {command: 'java.other', arguments: []}})
    g:Equal('another client command: an error', [['jdtls', 'response', 8, v:null, {code: -32601, message: 'Command java.other not supported on client'}]], sent)

    # what the Spring server wants to know about Java is a command of jdtls
    sent = []
    from_spring['sts/javaType'](boot, {id: 2, params: {projectUri: 'file:///p', bindingKey: 'Ldemo/App;'}})
    g:Equal('a question about a type', [
        ['jdtls', 'request', 'workspace/executeCommand', {command: 'sts.java.type', arguments: {projectUri: 'file:///p', bindingKey: 'Ldemo/App;'}}],
        ['spring', 'response', 2, 'jdtls-answer', {}],
    ], sent)
    g:Check('every forwarded request has its handler', from_spring->has_key('sts/javadoc') && from_spring->has_key('sts/project/gav') && len(from_spring) == 12)

    sent = []
    from_spring['sts/removeClasspathListener'](boot, {id: 3, params: {callbackCommandId: 'sts.callback.1'}})
    g:Equal('listener removed', ['sts.java.removeClasspathListener', []], [sent[0][3].command, springboot.State().callbacks])

    # jdtls is not up yet: the listener waits for it
    unlet g:java_spring_boot_test_jdtls
    springboot.ResetForTest()
    sent = []
    from_spring['sts/addClasspathListener'](boot, {id: 4, params: {callbackCommandId: 'sts.callback.2'}})
    g:Equal('no jdtls: nothing is sent yet, the listener waits', [[], ['sts.callback.2']], [sent, springboot.State().waiting])
    g:java_spring_boot_test_jdtls = jdt
    springboot.OnJdtlsReady()
    g:Equal('jdtls is up: it is registered', [['jdtls', 'request', 'workspace/executeCommand', {command: 'sts.java.addClasspathListener', arguments: ['sts.callback.2']}]], sent)
    g:Equal('nothing waits any more', [], springboot.State().waiting)
    unlet g:java_spring_boot_test_jdtls
    springboot.ResetForTest()

    # a completion answer of the Spring server: the label is what the popup narrows by
    var answered: list<any> = []
    var yaml_server = FakeServer('spring', '')
    yaml_server.rpc_a = (method, params, Callback) => AnswerWithItems(Callback)
    # its first request makes it known
    from_spring['sts/javaType'](yaml_server, {id: 9, params: {}})
    springboot.OnServerAttached()
    yaml_server.rpc_a('textDocument/completion', {}, (_, result, _) => answered->extend(result.items))
    g:Equal('the whole key in filterText gives way to the label', [{label: 'address', filterText: 'address'}, {label: 'port'}], answered)
    answered = []
    yaml_server.rpc_a('textDocument/hover', {}, (_, result, _) => answered->extend(result.items))
    g:Equal('other answers are left alone', 'server.address', answered[0].filterText)
    springboot.ResetForTest()
enddef

def Test()
    TestProject()
    TestBridge()
enddef

g:RunTest(Test)