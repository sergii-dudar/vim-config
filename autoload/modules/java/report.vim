vim9script
# JUnit results inside Vim (lua/modules/common/test-report and lua/modules/java/test-report in the Neovim
# config): the XML reports the console launcher writes into <module>/target/junit-report after every run.
#
# • Parse — the test cases of one report file
# • Load — read the reports of a module: signs on the test methods, failed tests in the quickfix list
# • ShowTree — every test of the loaded report in a window: <CR> opens the test, o shows its output
# • ShowOutput — message, stack trace and captured output of one test method
# • Clear — remove the signs and forget the report
#
# A test case: {class, name, method, invocation, time, status ('passed' / 'failed' / 'skipped'), message, kind,
# trace, reason, stdout, stderr, file, lnum}. `invocation` is the number of a parameterized run, `lnum` the
# line of the failure inside the test class (the line of the method when the stack trace does not name one).

import autoload 'utils/notify.vim'
import autoload 'utils/buffer.vim'

const sign_group = 'JavaTests'
const sign_priority = 20
const sign_names = {passed: 'JavaTestPassed', failed: 'JavaTestFailed', skipped: 'JavaTestSkipped'}
const marks = {passed: '✓', failed: '✗', skipped: '○'}
const source_roots = ['src/test/java', 'src/integration-test/java', 'src/it/java', 'src/main/java']
const modifiers = '\%(\%(public\|protected\|private\|static\|final\|synchronized\|abstract\)\s\+\)*'
# element with text -> the field of the test case that gets the text
const text_fields = {failure: 'trace', error: 'trace', skipped: 'reason', 'system-out': 'stdout', 'system-err': 'stderr'}

# The loaded report: {module, cases: [...], files: {file: {method: status}}}; {} when none is loaded.
var report: dict<any> = {}
var signs_defined = false

# --- reading the XML ----------------------------------------------------------------------------------------
# The launcher writes one element per line, so the file is read line by line: a report with the captured
# output of Spring tests has megabytes of text.

def Unescape(text: string): string
    if stridx(text, '&') < 0
        return text
    endif
    return text
        ->substitute('&lt;', '<', 'g')
        ->substitute('&gt;', '>', 'g')
        ->substitute('&quot;', '"', 'g')
        ->substitute('&apos;', "'", 'g')
        ->substitute('&#x\(\x\+\);', '\=nr2char(str2nr(submatch(1), 16))', 'g')
        ->substitute('&#\(\d\+\);', '\=nr2char(str2nr(submatch(1)))', 'g')
        ->substitute('&amp;', '\&', 'g')
enddef

def OneLine(text: string): string
    return text->substitute('\_s\+', ' ', 'g')->trim()
enddef

# {text}: an opening tag, or only its attributes.
def Attribute(text: string, name: string): string
    return Unescape(matchstr(text, '\s' .. name .. '="\zs[^"]*\ze"'))
enddef

# The text of an element: CDATA as it is, anything else with its entities resolved.
def Text(lines: list<string>): string
    const text = lines->join("\n")
    if text !~# '^\_s*<!\[CDATA\['
        return Unescape(text)->trim()
    endif
    return text
        ->substitute('^\_s*<!\[CDATA\[', '', '')
        ->substitute('\]\]>\_s*$', '', '')
        ->substitute('\]\]\]\]><!\[CDATA\[>', ']]>', 'g')
        ->trim()
enddef

# A test case has several <system-out> elements (one per captured chunk): their texts are joined.
def AddText(test: dict<any>, element: string, lines: list<string>)
    const text = Text(lines)
    if empty(text)
        return
    endif
    const field = text_fields[element]
    test[field] = empty(get(test, field, '')) ? text : test[field] .. "\n" .. text
enddef

# "greetsEveryName(String)[2]" is run 2 of the method greetsEveryName.
def NewCase(tag: string): dict<any>
    const name = Attribute(tag, 'name')
    const parts = matchlist(name, '^\([^(\[]*\)\%((.*)\)\=\%(\[\(\d\+\)\]\)\=')
    return {
        class: Attribute(tag, 'classname'),
        name: name,
        method: empty(get(parts, 1, '')) ? name : parts[1],
        invocation: get(parts, 2, ''),
        time: str2float(Attribute(tag, 'time')),
        status: 'passed',
        message: '',
        kind: '',
        trace: '',
        reason: '',
        stdout: '',
        stderr: '',
        file: '',
        lnum: 0,
    }
enddef

export def Parse(file: string): list<dict<any>>
    var cases: list<dict<any>> = []
    if !filereadable(file)
        return cases
    endif
    # the test case the current lines belong to; a throwaway one between test cases (output of the suite)
    var current: dict<any> = {}
    var element = ''
    var text: list<string> = []
    for line in readfile(file)
        if !empty(element)
            const end_index = stridx(line, $'</{element}>')
            if end_index < 0
                text->add(line)
            else
                text->add(strpart(line, 0, end_index))
                AddText(current, element, text)
                element = ''
            endif
            continue
        endif
        if line =~# '^\s*<testcase\>'
            current = NewCase(line)
            cases->add(current)
            if line =~# '/>\s*$'
                current = {}
            endif
            continue
        endif
        if line =~# '^\s*</testcase>'
            current = {}
            continue
        endif
        const opened = matchlist(line, '^\s*<\(failure\|error\|skipped\|system-out\|system-err\)\>\([^>]*\)>\(.*\)$')
        if empty(opened)
            continue
        endif
        const [name, attributes, rest] = [opened[1], opened[2], opened[3]]
        if name ==# 'failure' || name ==# 'error'
            current.status = 'failed'
            current.message = OneLine(Attribute(attributes, 'message'))
            current.kind = Attribute(attributes, 'type')
        elseif name ==# 'skipped'
            current.status = 'skipped'
            current.message = OneLine(Attribute(attributes, 'message'))
        endif
        if attributes =~# '/\s*$'
            # <skipped/>
            continue
        endif
        const end_index = stridx(rest, $'</{name}>')
        if end_index >= 0
            AddText(current, name, [strpart(rest, 0, end_index)])
        else
            element = name
            text = [rest]
        endif
    endfor
    for test in cases
        if test.status ==# 'failed' && empty(test.message)
            # an exception without a message: its first line says what it is
            test.message = OneLine(get(split(test.trace, "\n"), 0, test.kind))
        elseif test.status ==# 'skipped' && empty(test.message)
            test.message = OneLine(test.reason)
        endif
    endfor
    return cases
enddef

# --- where a test is in the sources ------------------------------------------------------------------------

def TopLevelClass(class_name: string): string
    return class_name->substitute('\$.*$', '', '')
enddef

def SourceFile(module_path: string, class_name: string): string
    const relative = TopLevelClass(class_name)->tr('.', '/') .. '.java'
    for root in source_roots
        const file = $'{module_path}/{root}/{relative}'
        if filereadable(file)
            return file
        endif
    endfor
    const found = globpath(module_path .. '/src', '**/' .. relative, false, true)
    return empty(found) ? '' : found[0]
enddef

# What is in the buffer when the file is loaded: the lines may have moved since it was written.
def SourceLines(file: string): list<string>
    const buf = bufnr(file)
    if buf > 0 && bufloaded(buf)
        return getbufline(buf, 1, '$')
    endif
    return filereadable(file) ? readfile(file) : []
enddef

# 0 when the method is not declared in {lines}.
def MethodLine(lines: list<string>, method: string): number
    if method !~# '^[A-Za-z_][A-Za-z0-9_]*$'
        return 0
    endif
    # \C: 'ignorecase' is set, and greet() is not Greet()
    return lines->match('\C^\s*' .. modifiers .. '[A-Za-z_][A-Za-z0-9_<>\[\],.? ]*\s\+' .. method .. '\s*(') + 1
enddef

# The first frame of the stack trace that is inside the test class (a nested class and a lambda count too).
def FailureLine(trace: string, class_name: string): number
    const frame = matchlist(trace, '\<at \%([^ /()]*/\)\=' .. escape(TopLevelClass(class_name), '.')
        .. '\%(\$[A-Za-z0-9_$]*\)\=\.[^(]*([^:()]*:\(\d\+\))')
    return empty(frame) ? 0 : str2nr(frame[1])
enddef

# --- signs --------------------------------------------------------------------------------------------------

def DefineSigns()
    if signs_defined
        return
    endif
    for [status, name] in items(sign_names)
        sign_define(name, {text: marks[status], texthl: name .. 'Sign'})
    endfor
    signs_defined = true
enddef

def PlaceSigns(buf: number)
    if empty(report) || !bufloaded(buf)
        return
    endif
    sign_unplace(sign_group, {buffer: buf})
    const methods = get(report.files, fnamemodify(bufname(buf), ':p'), {})
    if empty(methods)
        return
    endif
    const lines = getbufline(buf, 1, '$')
    for [method, status] in items(methods)
        const lnum = MethodLine(lines, method)
        if lnum > 0
            sign_place(0, sign_group, sign_names[status], buf, {lnum: lnum, priority: sign_priority})
        endif
    endfor
enddef

# --- the report ---------------------------------------------------------------------------------------------

def Label(test: dict<any>): string
    return empty(test.invocation) ? test.method : $'{test.method} [{test.invocation}]'
enddef

# The failed tests replace the list of an earlier run; a list of something else is kept in the history.
def SetQuickfix(failed: list<dict<any>>, total: number)
    const replace = getqflist({title: 0}).title =~# '^JUnit'
    if empty(failed) && !replace
        return
    endif
    const items = failed->mapnew((_, test) => empty(test.file)
        ? {text: $'{test.class}.{Label(test)}: {test.message}', type: 'E'}
        : {filename: test.file, lnum: test.lnum, text: $'{Label(test)}: {test.message}', type: 'E'})
    setqflist([], replace ? 'r' : ' ', {title: $'JUnit: {len(failed)} failed of {total}', items: items})
enddef

# {verbose}: say something when nothing failed too (the report was asked for, it does not follow a run).
export def Load(module_path: string, verbose: bool = false)
    if empty(module_path)
        notify.Warn('No pom.xml / build.gradle above this file')
        return
    endif
    var cases: list<dict<any>> = []
    for file in glob(module_path .. '/target/junit-report/TEST-*.xml', false, true)
        cases->extend(Parse(file))
    endfor
    if empty(cases)
        if verbose
            notify.Info($'No test report in {fnamemodify(module_path, ":t")}/target/junit-report')
        endif
        return
    endif

    var sources: dict<string> = {}
    var files: dict<dict<string>> = {}
    for test in cases
        if !sources->has_key(test.class)
            sources[test.class] = SourceFile(module_path, test.class)
        endif
        test.file = sources[test.class]
        if empty(test.file)
            continue
        endif
        # one sign per method: a parameterized test has failed when one of its runs has
        var methods = files->get(test.file, {})
        const known = get(methods, test.method, '')
        if known !=# 'failed' && (test.status !=# 'passed' || empty(known))
            methods[test.method] = test.status
        endif
        files[test.file] = methods
        if test.status ==# 'failed'
            const lines = SourceLines(test.file)
            const failure_line = FailureLine(test.trace, test.class)
            test.lnum = failure_line > 0 && failure_line <= len(lines) ? failure_line : MethodLine(lines, test.method)
        endif
    endfor
    report = {module: module_path, cases: cases, files: files}

    DefineSigns()
    sign_unplace(sign_group)
    for info in getbufinfo({bufloaded: 1})
        PlaceSigns(info.bufnr)
    endfor
    augroup JavaTestReport
        autocmd!
        autocmd BufWinEnter *.java PlaceSigns(str2nr(expand('<abuf>')))
    augroup END

    const failed = cases->copy()->filter((_, test) => test.status ==# 'failed')
    SetQuickfix(failed, len(cases))
    if !empty(failed)
        notify.Warn($'{len(failed)} of {len(cases)} tests failed: <leader>xq lists them, <leader>tv shows all')
    elseif verbose
        notify.Info($'{len(cases)} tests, none failed')
    endif
enddef

export def Clear()
    sign_unplace(sign_group)
    silent! autocmd! JavaTestReport
    report = {}
enddef

# The cases of the loaded report (a copy), for the status line or a test.
export def Cases(): list<dict<any>>
    return get(report, 'cases', [])->copy()
enddef

# --- output of a test ---------------------------------------------------------------------------------------

def OutputLines(test: dict<any>): list<string>
    var lines = [$'{marks[test.status]} {test.class}.{Label(test)}  {printf("%.3f", test.time)} s']
    if !empty(test.message)
        lines->add(test.message)
    endif
    for [title, field] in [['', 'trace'], ['--- skipped', 'reason'], ['--- stdout', 'stdout'], ['--- stderr', 'stderr']]
        # the launcher puts the id and the display name of the test into its output
        const text = test[field]->split("\n")->filter((_, line) => line !~# '^\%(unique-id\|display-name\): ')
        if empty(text) || (field ==# 'reason' && test.reason ==# test.message)
            continue
        endif
        lines->add(title)
        lines->extend(text)
    endfor
    return lines
enddef

def OpenOutput(tests: list<dict<any>>)
    var lines: list<string> = []
    for test in tests
        if !empty(lines)
            lines->add('')
        endif
        lines->extend(OutputLines(test))
    endfor
    buffer.OpenScratchSplit(lines, {name: 'test-output'})
enddef

# All runs of {method} of {class_name} (a parameterized test has several).
export def ShowOutput(class_name: string, method: string)
    if empty(report)
        notify.Info('No test report is loaded: run tests, or <leader>tL for the report of the last run')
        return
    endif
    const tests = report.cases->copy()->filter((_, test) => TopLevelClass(test.class) ==# class_name
        && (empty(method) || test.method ==# method))
    if empty(tests)
        notify.Info(empty(method) ? $'No results for {class_name}' : $'No results for {class_name}.{method}')
        return
    endif
    OpenOutput(tests)
enddef

# --- the report as a window ---------------------------------------------------------------------------------
# One window with two pages: the list of tests, and the output of one of them (o, back with q). The output is
# not a second window: that would shrink this one and, with 'splitkeep', move its cursor to another test.

# The test of the cursor line, {} on another line.
def TreeTest(): dict<any>
    return get(get(b:, 'java_report_tests', []), line('.') - 1, {})
enddef

def TreeOpen()
    const test = TreeTest()
    if empty(test) || empty(test.file)
        return
    endif
    const lnum = test.lnum > 0 ? test.lnum : MethodLine(SourceLines(test.file), test.method)
    if !win_gotoid(get(b:, 'scratch_previous_window', 0))
        wincmd p
    endif
    if fnamemodify(bufname(), ':p') !=# test.file
        execute 'edit' fnameescape(test.file)
    endif
    cursor(max([lnum, 1]), 1)
    normal! zz
enddef

# [lines, tests]: tests[i] is the test on line i + 1, {} for the other lines. The tests themselves, not their
# places in the report: the next run replaces the report while a window of this one can still be open.
def TreeLines(): list<any>
    const cases: list<dict<any>> = get(report, 'cases', [])
    const Count = (status: string) => len(cases->copy()->filter((_, test) => test.status ==# status))
    var seconds = 0.0
    for test in cases
        seconds += test.time
    endfor
    var lines = [$'JUnit: {len(cases)} tests, {Count("failed")} failed, {Count("skipped")} skipped, '
        .. $'{printf("%.2f", seconds)} s    <CR> open   o output   q close']
    var tests: list<dict<any>> = [{}]
    # the tests of a class together, the classes in the order of the report (the launcher puts the tests of a
    # nested class between those of its outer class)
    var classes: list<string> = []
    var by_class: dict<list<number>> = {}
    for index in range(len(cases))
        const class_name = cases[index].class
        if !by_class->has_key(class_name)
            classes->add(class_name)
            by_class[class_name] = []
        endif
        by_class[class_name]->add(index)
    endfor
    for class_name in classes
        const failed = by_class[class_name]->indexof((_, index) => cases[index].status ==# 'failed') >= 0
        lines->add($'{marks[failed ? "failed" : "passed"]} {class_name}')
        tests->add({})
        for index in by_class[class_name]
            const test = cases[index]
            const message = empty(test.message) ? '' : '  ' .. test.message
            lines->add($'    {marks[test.status]} {Label(test)}  {printf("%.3f", test.time)} s{message}')
            tests->add(test)
        endfor
    endfor
    return [lines, tests]
enddef

# Replace the text of the report window.
def ShowPage(lines: list<string>, tests: list<dict<any>>, lnum: number)
    silent :%delete _
    setline(1, lines)
    setlocal nomodified
    b:java_report_tests = tests
    cursor(max([lnum, 1]), 1)
enddef

def TreeOutput()
    const test = TreeTest()
    if empty(test)
        return
    endif
    var lines = OutputLines(test)
    lines[0] ..= '    q back'
    ShowPage(lines, [], 1)
    b:java_report_back = test
    nnoremap <buffer> <nowait> <silent> q <ScriptCmd>TreeBack()<CR>
enddef

# Back to the list: the one of the report that is loaded now, on the test whose output was shown when it is
# still in it.
def TreeBack()
    const [lines, tests] = TreeLines()
    const shown: dict<any> = get(b:, 'java_report_back', {})
    ShowPage(lines, tests, tests->indexof((_, test) => test is shown) + 1)
    nnoremap <buffer> <nowait> <silent> q <ScriptCmd>buffer.CloseScratch()<CR>
enddef

export def ShowTree()
    if empty(report)
        notify.Info('No test report is loaded: run tests, or <leader>tL for the report of the last run')
        return
    endif
    const [lines, tests] = TreeLines()
    buffer.OpenScratchSplit(lines, {name: 'test-report'})
    b:java_report_tests = tests
    setlocal nowrap cursorline nolist nonumber norelativenumber signcolumn=no
    syntax match JavaTestPassedSign /^\s*✓/
    syntax match JavaTestFailedSign /^\s*✗/
    syntax match JavaTestSkippedSign /^\s*○/
    syntax match Comment /\%1l\s\{4}\%(<CR> open\|q back\).*$/
    nnoremap <buffer> <silent> <CR> <ScriptCmd>TreeOpen()<CR>
    nnoremap <buffer> <silent> o <ScriptCmd>TreeOutput()<CR>
    # the first failed test
    const first_failed = tests->indexof((_, test) => get(test, 'status', '') ==# 'failed')
    if first_failed >= 0
        cursor(first_failed + 1, 1)
    endif
enddef