vim9script
# autoload/modules/java/format.vim, and the Apply of autoload/utils/format.vim.
#
# A Java file is formatted the way the Neovim config formats it: the text expected here is what Neovim made of
# the same file (its formatter module with a jdtls of its own). Then a selection, a formatter of Neovim that
# fails, and jdtls alone. The part with a server is skipped without jdtls or java, the comparison with Neovim
# also without nvim.

import autoload 'utils/format.vim'
import autoload 'utils/langserver.vim'
import autoload 'modules/java/format.vim' as java_format
# The LSP plugin comes with the first file of a language (plugins/lsp.vim): here it is imported before that.
plug#load('lsp')

# one case for every rule of the formatter: a wrapped expression, parameters below their bracket, a lambda body
# and an annotation on lines of their own, breaks behind `?` `:` and a switch arrow, a chain of calls, spacing
const source = [
    'package demo.format;',
    '',
    'import java.util.List;',
    'import java.util.function.Function;',
    '',
    'public class Small {',
    '',
    '    public boolean binary(int a, int b) {',
    '        boolean result = a > 0',
    '            && b > 0;',
    '        return result;',
    '    }',
    '',
    '    public String parameters(',
    '        String first,',
    '            int second',
    '    ) {',
    '        return first + second;',
    '    }',
    '',
    '    public String lambda(String value) {',
    '        Function<String, String> upper = text ->',
    '            text.toUpperCase();',
    '        return upper.apply(value);',
    '    }',
    '',
    '    public String annotated(',
    '            @Deprecated',
    '                String first) {',
    '        return first;',
    '    }',
    '',
    '    public String breaks(boolean flag, int code) {',
    '        String chosen = flag ?',
    '            "yes" :',
    '                "no";',
    '        return switch (code) {',
    '            case 1 ->',
    '                chosen;',
    '            default -> "many";',
    '        };',
    '    }',
    '',
    '    public List<String> calls(List<String> names) {',
    '        return names.stream()',
    '            .filter(name -> !name.isEmpty())',
    '                .map(name -> String.join(",", name,',
    '                    name))',
    '            .toList();',
    '    }',
    '',
    '    public String spacing(String a,String b){return a+b;}',
    '}',
]

# what Neovim makes of it
const formatted = [
    'package demo.format;',
    '',
    'import java.util.List;',
    'import java.util.function.Function;',
    '',
    'public class Small {',
    '',
    '    public boolean binary(int a, int b) {',
    '        boolean result = a > 0',
    '                && b > 0;',
    '        return result;',
    '    }',
    '',
    '    public String parameters(',
    '            String first,',
    '            int second',
    '    ) {',
    '        return first + second;',
    '    }',
    '',
    '    public String lambda(String value) {',
    '        Function<String, String> upper = text ->',
    '                text.toUpperCase();',
    '        return upper.apply(value);',
    '    }',
    '',
    '    public String annotated(',
    '            @Deprecated',
    '            String first) {',
    '        return first;',
    '    }',
    '',
    '    public String breaks(boolean flag, int code) {',
    '        String chosen = flag ?',
    '                "yes" :',
    '                "no";',
    '        return switch (code) {',
    '            case 1 ->',
    '                    chosen;',
    '            default -> "many";',
    '        };',
    '    }',
    '',
    '    public List<String> calls(List<String> names) {',
    '        return names.stream()',
    '                .filter(name -> !name.isEmpty())',
    '                .map(name -> String.join(",", name,',
    '                        name))',
    '                .toList();',
    '    }',
    '',
    '    public String spacing(String a, String b) {',
    '        return a + b;',
    '    }',
    '}',
]

# the lines of the method `lambda` in both texts
const lambda_first = 21
const lambda_last = 25

def SetText(text: list<string>)
    setline(1, text)
    if line('$') > len(text)
        deletebufline('', len(text) + 1, '$')
    endif
enddef

def TestApply()
    enew!
    setline(1, range(1, 30)->mapnew((_, n) => $'line {n}'))
    cursor(20, 3)
    setpos("'a", [0, 25, 1, 0])
    var text = getline(1, '$')
    text->insert('new A', 2)
    text->insert('new B', 3)
    g:Check('the text is replaced', format.Apply(text) && getline(1, '$') == text)
    g:Equal('lines came above the cursor: it stays on its text', ['line 20', 3], [getline('.'), col('.')])
    g:Equal('and so does a mark', 'line 25', getline(line("'a")))
    g:Check('the same text again: nothing is touched', !format.Apply(text))

    # a line that is only rewritten (a formatter indents it) keeps its mark
    setpos("'b", [0, 10, 1, 0])
    text = getline(1, '$')
    text[9] = '    ' .. text[9]
    format.Apply(text)
    g:Equal('a rewritten line keeps its mark', [10, text[9]], [line("'b"), getline(10)])

    text = getline(1, '$')
    text->remove(4, 6)
    format.Apply(text)
    g:Equal('lines above the cursor are gone: it follows its text', 'line 20', getline('.'))
    set nomodified
enddef

def TestEngine()
    const neovim_is_there = executable('nvim') && filereadable(expand('~/.config/nvim/lua/utils/java/jdtls-adaptive-formatter.lua'))
        && filereadable(expand('~/.local/share/nvim/site/parser/java.so'))
    if neovim_is_there
        g:Equal('the formatter module of Neovim does the work when it is there', ['neovim', ''], java_format.Engine())
    else
        g:Equal('without Neovim jdtls formats alone, and the reason is known', ['jdtls', true],
            [java_format.Engine()[0], !empty(java_format.Engine()[1])])
    endif
    g:java_format_with_neovim = false
    g:Equal('jdtls alone on request, without a reason to tell', ['jdtls', ''], java_format.Engine())
    unlet g:java_format_with_neovim
    const options: dict<any> = json_decode(readfile(g:vim_config_dir .. '/java/jdtls-format-options.json')->join("\n"))
    g:Equal('the options of the module are there for jdtls alone', ['false', '9999'],
        [get(options, 'org.eclipse.jdt.core.formatter.join_wrapped_lines', ''), get(options, 'org.eclipse.jdt.core.formatter.lineSplit', '')])
    g:Check('the indentation of the buffer is not among them', !options->has_key('tabSize') && !options->has_key('insertSpaces'))
enddef

def WriteProject()
    mkdir('src/main/java/demo/format', 'p')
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
    writefile(source, 'src/main/java/demo/format/Small.java')
enddef

def TestWithServer()
    langserver.EnsureToolPath()
    if !executable('jdtls') || !executable('java')
        return
    endif
    WriteProject()
    g:LspEnable()
    edit src/main/java/demo/format/Small.java
    g:Check('jdtls gets ready', g:WaitFor(() => g:LspServerReady(), 120000))
    const with_neovim = java_format.Engine()[0] ==# 'neovim'

    # Right after its start jdtls has no edits yet: it is asked until the text changes.
    var tries = 0
    while getline(1, '$') == source && tries < 100
        format.Buffer()
        if getline(1, '$') == source
            sleep 500m
        endif
        tries += 1
    endwhile
    g:Check('the buffer is formatted', getline(1, '$') != source)
    if with_neovim
        g:Equal('as Neovim formats the same file', formatted, getline(1, '$'))
        format.Buffer()
        g:Equal('formatting it again changes nothing', formatted, getline(1, '$'))

        # a selection: its lines only
        SetText(source)
        g:Check('a selection is formatted', java_format.Format({mode: 'V', from: [lambda_first, 1], to: [lambda_last, 1], inclusive: true}))
        const changed = range(len(source))->filter((_, index) => getline(index + 1) !=# source[index])
        g:Equal('only lines of the selection change', [lambda_first + 1], changed)
        g:Equal('to what they are in the formatted file', formatted[lambda_first + 1], getline(lambda_first + 2))

        # The formatter of Neovim fails for once: the buffer is left as it is. jdtls alone would give it the
        # other style for this one time.
        const fake_bin = getcwd() .. '/fake-bin'
        const path = $PATH
        mkdir(fake_bin)
        $PATH = fake_bin .. ':' .. path
        for [failure, script, said] in [
                ['it answers with an error', ['read -r task', 'echo "{\"error\":\"simulated\"}"'], 'failed (simulated)'],
                ['it ends without an answer', ['exit 3'], 'failed (it ended without a result)'],
                ['it answers with something else', ['read -r task', 'echo hello'], 'failed (.*E491'],
                ['its lines are no lines', ['read -r task', 'echo "{\"lines\":5}"'], 'failed (.*E1012']]
            writefile(['#!/bin/sh'] + script, fake_bin .. '/nvim')
            setfperm(fake_bin .. '/nvim', 'rwxr-xr-x')
            SetText(source)
            messages clear
            format.Buffer()
            g:Equal($'the formatter of Neovim fails ({failure}): the buffer stays as it is', source, getline(1, '$'))
            g:Check($'and a message says why ({failure})', execute('messages') =~# 'Java was not formatted: the formatter of Neovim ' .. said)
        endfor
        $PATH = path
        delete(fake_bin, 'rf')
    endif

    # jdtls alone: the options of the module go with the request, the rules of the syntax tree are not there
    g:java_format_with_neovim = false
    SetText(source)
    format.Buffer()
    const alone = getline(1, '$')
    g:Check('jdtls alone: a wrapped expression stays wrapped', alone->index('                && b > 0;') >= 0)
    g:Check('jdtls alone: spacing is put right', alone->index('        return a + b;') >= 0)
    g:Check('jdtls alone: the lambda body is joined to its arrow', alone->index('        Function<String, String> upper = text -> text.toUpperCase();') >= 0)
    SetText(source)
    g:Check('jdtls alone: a selection', java_format.Format({mode: 'V', from: [lambda_first, 1], to: [lambda_last, 1], inclusive: true}))
    g:Equal('jdtls alone: the lines above the selection are left alone', source[: lambda_first - 2], getline(1, lambda_first - 1))
    unlet g:java_format_with_neovim
    set nomodified
enddef

def Test()
    TestApply()
    TestEngine()
    TestWithServer()
enddef

g:RunTest(Test)