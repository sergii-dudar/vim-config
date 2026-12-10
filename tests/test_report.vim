vim9script
# autoload/modules/java/report.vim: the XML report of the JUnit console launcher becomes signs, a quickfix list
# and a report window. The fixture has what the launcher really writes: entities in attributes, CDATA with a
# split "]]>", several <system-out> per test, a nested class, a skipped test, an error without a message.

import autoload 'modules/java/report.vim'

const report_xml = [
    '<?xml version="1.0" encoding="UTF-8"?>',
    '<testsuite name="JUnit Jupiter" tests="7" skipped="1" failures="3" errors="1" time="0.05">',
    '<properties>',
    '<property name="line.separator" value="&#10;"/>',
    '</properties>',
    '<testcase name="greetsByName()" classname="demo.TrickyTest" time="0.021">',
    '<system-out><![CDATA[',
    'unique-id: [engine:junit-jupiter]/[class:demo.TrickyTest]/[method:greetsByName()]',
    'display-name: JUnit Jupiter > TrickyTest > greetsByName()',
    ']]></system-out>',
    '</testcase>',
    '<testcase name="failsInHelper()" classname="demo.TrickyTest" time="0.023">',
    '<failure message="expected: &lt;4&gt; but was: &lt;3&gt;" type="org.opentest4j.AssertionFailedError"><![CDATA[org.opentest4j.AssertionFailedError: expected: <4> but was: <3>',
    "\tat org.junit.jupiter.api.Assertions.assertEquals(Assertions.java:1199)",
    "\tat demo.TrickyTest.helper(TrickyTest.java:21)",
    "\tat demo.TrickyTest.failsInHelper(TrickyTest.java:16)",
    ']]></failure>',
    '<system-out><![CDATA[',
    'unique-id: [engine:junit-jupiter]/[class:demo.TrickyTest]/[method:failsInHelper()]',
    ']]></system-out>',
    '<system-out><![CDATA[',
    'printed by the test',
    '',
    ']]></system-out>',
    '<system-err><![CDATA[',
    'to stderr ]]]]><![CDATA[> with a CDATA end',
    ']]></system-err>',
    '</testcase>',
    '<testcase name="multiLineMessage()" classname="demo.TrickyTest" time="0.001">',
    '<failure message="first line&#10;second &quot;quoted&quot; &lt;line&gt; &amp; more&#10;&#9;third" type="org.opentest4j.AssertionFailedError"><![CDATA[org.opentest4j.AssertionFailedError: first line',
    'second "quoted" <line> & more',
    "\tthird",
    "\tat demo.TrickyTest.multiLineMessage(TrickyTest.java:11)",
    ']]></failure>',
    '</testcase>',
    '<testcase name="exceptionWithoutMessage()" classname="demo.TrickyTest" time="0.004">',
    '<error type="java.lang.IllegalStateException"><![CDATA[java.lang.IllegalStateException',
    "\tat demo.Other.somewhere(Other.java:5)",
    ']]></error>',
    '</testcase>',
    '<testcase name="disabledTest()" classname="demo.TrickyTest" time="0">',
    '<skipped><![CDATA[not ready: see "ticket"]]></skipped>',
    '</testcase>',
    '<testcase name="everyName(String)[1]" classname="demo.TrickyTest" time="0.002">',
    '</testcase>',
    '<testcase name="everyName(String)[2]" classname="demo.TrickyTest" time="0.002">',
    '<failure message="expected: &lt;a&gt; but was: &lt;b&gt;" type="org.opentest4j.AssertionFailedError"><![CDATA[org.opentest4j.AssertionFailedError: expected: <a> but was: <b>',
    "\tat demo.TrickyTest.lambda$everyName$0(TrickyTest.java:38)",
    ']]></failure>',
    '</testcase>',
    '<testcase name="nestedPasses()" classname="demo.TrickyTest$Inner" time="0"/>',
    '<system-out><![CDATA[',
    'output of the whole suite',
    ']]></system-out>',
    '</testsuite>',
]

const source = [
    'package demo;',                                         # 1
    '',
    'class TrickyTest {',
    '',
    '    @Test',                                             # 5
    '    void greetsByName() {',
    '    }',
    '',
    '    @Test',
    '    void multiLineMessage() {',                         # 10
    '        fail("first line\nsecond");',
    '    }',
    '',
    '    @Test',
    '    void failsInHelper() {',                            # 15
    '        helper(3);',
    '    }',
    '',
    '    private void helper(int value) {',
    '        System.out.println("printed by the test");',    # 20
    '        assertEquals(4, value);',
    '    }',
    '',
    '    @Test',
    '    void exceptionWithoutMessage() {',                  # 25
    '        Other.somewhere();',
    '    }',
    '',
    '    @Test',
    '    @Disabled("not ready")',                            # 30
    '    void disabledTest() {',
    '    }',
    '',
    '    @ParameterizedTest',
    '    @ValueSource(strings = {"a", "b"})',                # 35
    '    public void everyName(String name) throws Exception {',
    '        assertAll(() -> {',
    '            assertEquals("a", name);',
    '        });',
    '    }',                                                 # 40
    '',
    '    @Nested',
    '    class Inner {',
    '',
    '        @Test',                                         # 45
    '        void nestedPasses() {',
    '        }',
    '    }',
    '}',
]

def Find(cases: list<dict<any>>, name: string): dict<any>
    const index = cases->indexof((_, test) => test.name ==# name)
    return index < 0 ? {} : cases[index]
enddef

def SignsOf(buf: number): dict<string>
    var signs: dict<string> = {}
    for sign in sign_getplaced(buf, {group: 'JavaTests'})[0].signs
        signs[string(sign.lnum)] = sign.name
    endfor
    return signs
enddef

def Test()
    const module = getcwd() .. '/module'
    const test_file = module .. '/src/test/java/demo/TrickyTest.java'
    mkdir(module .. '/src/test/java/demo', 'p')
    mkdir(module .. '/target/junit-report', 'p')
    writefile(['<project/>'], module .. '/pom.xml')
    writefile(source, test_file)
    writefile(report_xml, module .. '/target/junit-report/TEST-junit-jupiter.xml')

    # --- the XML
    const cases = report.Parse(module .. '/target/junit-report/TEST-junit-jupiter.xml')
    g:Equal('test cases', 8, len(cases))
    g:Equal('no report file', [], report.Parse(module .. '/nothing.xml'))

    const passed = Find(cases, 'greetsByName()')
    g:Equal('passed: status', 'passed', passed.status)
    g:Equal('passed: method', 'greetsByName', passed.method)
    g:Equal('passed: class', 'demo.TrickyTest', passed.class)
    g:Check('passed: time', abs(passed.time - 0.021) < 0.0001)

    const helper = Find(cases, 'failsInHelper()')
    g:Equal('failed: status', 'failed', helper.status)
    g:Equal('failed: the entities of the message are resolved', 'expected: <4> but was: <3>', helper.message)
    g:Equal('failed: type', 'org.opentest4j.AssertionFailedError', helper.kind)
    g:Check('failed: the stack trace is kept', helper.trace =~# "^org.opentest4j.AssertionFailedError: expected: <4> but was: <3>\n\tat org.junit")
    g:Check('failed: no CDATA marks left', helper.trace !~# 'CDATA\|\]\]>')
    g:Check('the output chunks of one test are joined', helper.stdout =~# 'unique-id' && helper.stdout =~# 'printed by the test')
    g:Equal('a split "]]>" is put together again', 'to stderr ]]> with a CDATA end', helper.stderr)

    const multi = Find(cases, 'multiLineMessage()')
    g:Equal('a message of several lines becomes one line', 'first line second "quoted" <line> & more third', multi.message)

    const no_message = Find(cases, 'exceptionWithoutMessage()')
    g:Equal('an error is a failed test', 'failed', no_message.status)
    g:Equal('without a message the exception is the message', 'java.lang.IllegalStateException', no_message.message)

    const skipped = Find(cases, 'disabledTest()')
    g:Equal('skipped: status', 'skipped', skipped.status)
    g:Equal('skipped: the reason is the message', 'not ready: see "ticket"', skipped.message)

    const second_run = Find(cases, 'everyName(String)[2]')
    g:Equal('parameterized: method', 'everyName', second_run.method)
    g:Equal('parameterized: number of the run', '2', second_run.invocation)
    g:Equal('parameterized: status', 'failed', second_run.status)

    const nested = Find(cases, 'nestedPasses()')
    g:Equal('a test case without content', 'passed', nested.status)
    g:Equal('nested class', 'demo.TrickyTest$Inner', nested.class)
    g:Equal('the output of the suite does not land in a test', '', nested.stdout)

    # --- loading it: signs, quickfix
    execute 'edit' fnameescape(test_file)
    const buf = bufnr()
    setqflist([], ' ', {title: 'something else', items: [{text: 'kept'}]})
    report.Load(module)
    g:Equal('signs on the test methods', {
        '6': 'JavaTestPassed',
        '10': 'JavaTestFailed',
        '15': 'JavaTestFailed',
        '25': 'JavaTestFailed',
        '31': 'JavaTestSkipped',
        '36': 'JavaTestFailed',
        '46': 'JavaTestPassed',
    }, SignsOf(buf))

    const quickfix = getqflist({title: 0, items: 0})
    g:Equal('quickfix title', 'JUnit: 4 failed of 8', quickfix.title)
    const lines = quickfix.items->mapnew((_, item) => item.lnum)
    # the first frame of the stack trace that is in the file of the test class, as in the Neovim config
    g:Equal('quickfix: the line inside the test class', [21, 11, 25, 38], lines)
    g:Equal('quickfix: file', test_file, fnamemodify(bufname(quickfix.items[0].bufnr), ':p'))
    g:Equal('quickfix: text', 'failsInHelper: expected: <4> but was: <3>', quickfix.items[0].text)
    g:Equal('quickfix: text of a parameterized run', 'everyName [2]: expected: <a> but was: <b>', quickfix.items[3].text)
    g:Equal('the list of something else is still there', 'something else', getqflist({nr: 1, title: 0}).title)
    g:Check('a warning names the failures', g:utils#notify#History()->join("\n") =~# '4 of 8 tests failed')

    # a second run replaces the list of the first one
    report.Load(module)
    g:Equal('no second test list', 2, getqflist({nr: '$'}).nr)

    # a buffer that is opened later gets its signs
    execute 'bwipeout!' buf
    execute 'edit' fnameescape(test_file)
    doautocmd <nomodeline> BufWinEnter
    g:Equal('signs in a buffer opened after the run', 7, len(SignsOf(bufnr())))

    # --- the report window
    report.ShowTree()
    const tree = getline(1, '$')
    g:Check('tree: summary', tree[0] =~# '^JUnit: 8 tests, 4 failed, 1 skipped')
    g:Equal('tree: class line', '✗ demo.TrickyTest', tree[1])
    g:Check('tree: passed test', tree[2] =~# '^    ✓ greetsByName  0\.021 s$')
    g:Check('tree: failed test with its message', tree[3] =~# '^    ✗ failsInHelper  0\.023 s  expected: <4> but was: <3>$')
    g:Check('tree: skipped test', tree->indexof((_, line) => line =~# '^    ○ disabledTest') > 0)
    g:Check('tree: run of a parameterized test', tree->indexof((_, line) => line =~# '^    ✗ everyName \[2\]') > 0)
    g:Check('tree: the nested class has its own line', tree->index('✓ demo.TrickyTest$Inner') > 0)
    g:Equal('tree: one line per class', 2, len(tree->copy()->filter((_, line) => line =~# '^\S demo\.')))
    g:Equal('tree: the cursor is on the first failed test', 4, line('.'))

    # o: the output of the test, in the same window
    const windows = winnr('$')
    feedkeys('o', 'xt')
    const output = getline(1, '$')
    g:Equal('output: no new window', windows, winnr('$'))
    g:Check('output: head line', output[0] =~# '^✗ demo\.TrickyTest\.failsInHelper  0\.023 s    q back$')
    g:Check('output: stack trace', output->index("\tat demo.TrickyTest.helper(TrickyTest.java:21)") > 0)
    g:Check('output: stdout without the lines of the launcher', output->index('printed by the test') > 0 && output->join("\n") !~# 'unique-id')
    g:Check('output: stderr', output->index('to stderr ]]> with a CDATA end') > 0)
    feedkeys('q', 'xt')

    # <CR>: to the line of the failure, in the window the report was opened from
    g:Check('q: back in the list of tests', getline(1) =~# '^JUnit: ')
    g:Equal('on the test whose output was shown', 4, line('.'))
    feedkeys("\<CR>", 'xt')
    g:Equal('<CR> opens the test class', test_file, expand('%:p'))
    g:Equal('<CR> goes to the line of the failure', 21, line('.'))
    # q in the list closes the report window
    wincmd p
    feedkeys('q', 'xt')
    g:Equal('q closes the report', 1, winnr('$'))

    # the output of the test under the cursor, all runs of a parameterized test
    report.ShowOutput('demo.TrickyTest', 'everyName')
    g:Equal('output of every run of the method', 2, len(getline(1, '$')->filter((_, line) => line =~# 'demo\.TrickyTest\.everyName \[\d\]')))
    feedkeys('q', 'xt')

    # --- a report window that is still open when the next run is loaded keeps the tests it shows
    report.ShowTree()
    writefile(report_xml[0 : 10] + ['</testsuite>'], module .. '/target/junit-report/TEST-junit-jupiter.xml')
    report.Load(module)
    g:Check('the window still lists the earlier run', getline(1) =~# '^JUnit: 8 tests')
    cursor(4, 1)
    feedkeys('o', 'xt')
    g:Check('o: the output of the test of that line, not of another one', getline(1) =~# '^✗ demo\.TrickyTest\.failsInHelper')
    feedkeys('q', 'xt')
    g:Check('q: back in the list, of the run that is loaded now', getline(1) =~# '^JUnit: 1 tests, 0 failed')
    feedkeys('q', 'xt')
    g:Equal('q closes the report', 1, winnr('$'))

    # --- all green: the test list is emptied, the signs follow
    writefile(report_xml[0 : 10] + ['</testsuite>'], module .. '/target/junit-report/TEST-junit-jupiter.xml')
    report.Load(module, true)
    g:Equal('nothing failed: the test list is empty', 0, len(getqflist()))
    g:Equal('nothing failed: title', 'JUnit: 0 failed of 1', getqflist({title: 0}).title)
    g:Equal('signs of the new run only', {'6': 'JavaTestPassed'}, SignsOf(bufnr()))
    g:Check('asked for: it says so', g:utils#notify#History()->join("\n") =~# '1 tests, none failed')

    report.Clear()
    g:Equal('clear removes the signs', {}, SignsOf(bufnr()))
    g:Equal('and the report', [], report.Cases())
    enew!
enddef

g:RunTest(Test)