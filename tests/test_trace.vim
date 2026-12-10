vim9script
# autoload/modules/java/trace.vim without a language server: reading the frames of a stack trace (plain, folded
# into one line, broken by a terminal) and finding the classes of the project. The classes of libraries need
# jdtls: tests/test_java.vim.

import autoload 'modules/java/trace.vim'

const trace_lines = [
    'org.opentest4j.AssertionFailedError: expected: <4> but was: <3>',
    "\tat app//org.junit.jupiter.api.Assertions.assertEquals(Assertions.java:1199)",
    "\tat demo.TrickyTest.helper(TrickyTest.java:21)",
    "\tat demo.TrickyTest$Inner.nestedFails(TrickyTest.java:49)",
    "\tat demo.TrickyTest.lambda$everyName$0(TrickyTest.java:38)",
    "\tat demo.service.Greeter.<init>(Greeter.java:7) ~[classes/:na]",
    "\tat java.base/java.lang.reflect.Method.invoke(Method.java:580)",
    "\tat java.base/jdk.internal.reflect.DirectMethodHandleAccessor.invoke(Native Method)",
    "\tat demo.GeneratedThing$$SpringCGLIB$$0.call(<generated>)",
    "\tat demo.HelpersKt.main(Helpers.kt:3)",
    'Caused by: java.lang.IllegalStateException: boom',
    "\t... 12 more",
]

def TestFrames()
    const frames = trace.Frames(trace_lines)
    g:Equal('frames', 9, len(frames))
    g:Equal('class loader and module are not part of the class', 'org.junit.jupiter.api.Assertions', frames[0].class)
    g:Equal('method', 'assertEquals', frames[0].method)
    g:Equal('file', 'Assertions.java', frames[0].file)
    g:Equal('line', 1199, frames[0].lnum)
    g:Equal('nested class', 'demo.TrickyTest$Inner', frames[2].class)
    g:Equal('lambda', 'lambda$everyName$0', frames[3].method)
    g:Equal('constructor, text after the frame', ['demo.service.Greeter', '<init>', 7], [frames[4].class, frames[4].method, frames[4].lnum])
    g:Equal('module prefix', 'java.lang.reflect.Method', frames[5].class)
    g:Equal('native method: no file, no line', ['', 0], [frames[6].file, frames[6].lnum])
    g:Equal('generated class', ['demo.GeneratedThing$$SpringCGLIB$$0', 'call', ''], [frames[7].class, frames[7].method, frames[7].file])
    g:Equal('kotlin file', 'Helpers.kt', frames[8].file)
    g:Equal('text without frames', [], trace.Frames(['look at this', 'at home (again)', '']))

    # a trace inside one line of a JSON log, escaped once and twice
    const folded = '{"message":"boom","stack_trace":"java.lang.IllegalStateException: boom\n\tat demo.TrickyTest.helper(TrickyTest.java:21)\r\n\tat demo.service.Greeter.greet(Greeter.java:9)\n"}'
    g:Equal('a trace folded into one line', [21, 9], trace.Frames([folded])->mapnew((_, frame) => frame.lnum))
    g:Equal('escaped twice', [21, 9], trace.Frames([folded->substitute('\\', '\\\\', 'g')])->mapnew((_, frame) => frame.lnum))
    g:Equal('backslashes of other lines are left alone', [], trace.Frames(['C:\new\table at C:\temp']))

    # a terminal window breaks long frames at its width
    const broken = [
        '    at demo.service.Greeter.greet(Gree',
        'ter.java:9)',
        '    at demo.service.Gree',
        'ter.greet(Greeter.java:10)',
        '    at demo.TrickyTest.helper(TrickyTest.java:21)',
        '    at demo.Unfinished.call(Unf',
        '    at demo.TrickyTest.helper(TrickyTest.java:22)',
    ]
    const rejoined = trace.Frames(broken)
    g:Equal('broken frames are put together', [9, 10, 21, 22], rejoined->mapnew((_, frame) => frame.lnum))
    g:Equal('broken inside the class name', 'demo.service.Greeter', rejoined[1].class)
enddef

def TestQuickfix()
    for dir in ['module-a/src/main/java/demo/service', 'module-b/src/test/java/demo', 'module-b/src/main/kotlin/demo']
        mkdir(dir, 'p')
    endfor
    writefile(range(1, 20)->mapnew((_, n) => $'// line {n}'), 'module-a/src/main/java/demo/service/Greeter.java')
    writefile(range(1, 60)->mapnew((_, n) => $'// line {n}'), 'module-b/src/test/java/demo/TrickyTest.java')
    writefile(['fun main() {}', '', '// line 3'], 'module-b/src/main/kotlin/demo/Helpers.kt')
    const root = getcwd()

    trace.ToQuickfix(trace_lines)
    const quickfix = getqflist({title: 0, items: 0})
    g:Equal('title', 'Java trace', quickfix.title)
    g:Equal('the frames of project classes, in the order of the trace', [
        ['module-b/src/test/java/demo/TrickyTest.java', 21],
        ['module-b/src/test/java/demo/TrickyTest.java', 49],
        ['module-b/src/test/java/demo/TrickyTest.java', 38],
        ['module-a/src/main/java/demo/service/Greeter.java', 7],
        ['module-b/src/main/kotlin/demo/Helpers.kt', 3],
    ], quickfix.items->mapnew((_, item) => [fnamemodify(bufname(item.bufnr), ':p')->substitute('^' .. escape(root, '.') .. '/', '', ''), item.lnum]))
    g:Equal('the first frame is marked', '★ ( 1 ) demo.TrickyTest.helper', quickfix.items[0].text)
    g:Equal('the others are numbered', '( 2 ) demo.TrickyTest$Inner.nestedFails', quickfix.items[1].text)
    g:Equal('the quickfix window is open and current', 'quickfix', &buftype)
    g:Equal('a line of the quickfix window', 'module-b/src/test/java/demo/TrickyTest.java|21| ★ ( 1 ) demo.TrickyTest.helper', getline(1))
    g:Check('the frames that were left out are counted', g:utils#notify#History()->join("\n") =~# '5 frames; 4 more')
    cclose

    # nothing to list
    const lists = getqflist({nr: '$'}).nr
    trace.ToQuickfix(['no trace here'])
    trace.ToQuickfix(["\tat org.other.Library.call(Library.java:5)"])
    g:Equal('no list without frames, none without known classes', lists, getqflist({nr: '$'}).nr)

    # the selected lines only
    enew!
    setline(1, trace_lines)
    execute "normal! 3GVj\<Esc>"
    trace.Selection()
    g:Equal('selection: two frames', [21, 49], getqflist()->mapnew((_, item) => item.lnum))
    cclose
    cursor(6, 1)
    trace.Line()
    g:Equal('current line: one frame', [7], getqflist()->mapnew((_, item) => item.lnum))
    cclose

    # open the frame under the cursor: from a scratch window into the window it was opened from
    enew!
    const editor = win_getid()
    trace.Scratch()
    g:Equal('the scratch window is a second window', 2, winnr('$'))
    setline(1, trace_lines)
    cursor(5, 1)
    trace.OpenFrame()
    g:Equal('the frame opens in the editor window', editor, win_getid())
    g:Equal('its file', root .. '/module-b/src/test/java/demo/TrickyTest.java', expand('%:p'))
    g:Equal('its line', 38, line('.'))
    only!
    enew!
enddef

def Test()
    TestFrames()
    TestQuickfix()
enddef

g:RunTest(Test)