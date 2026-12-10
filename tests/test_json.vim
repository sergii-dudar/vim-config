vim9script
# autoload/utils/json.vim: the cases of lua/tests/utils/json/normalize_spec.lua in the Neovim config (jq is real
# here, so the formatted cases need it).

import autoload 'utils/json.vim'

def Buffer(lines: list<string>)
    enew!
    setline(1, lines)
enddef

def Test()
    if !executable('jq')
        g:Check('jq is needed by this test', false)
        return
    endif

    Buffer(['"{\"name\":\"Ada\",\"age\":42}"'])
    json.NormalizeBuffer()
    g:Equal('stringified object: unwrapped and formatted', ['{', '  "name": "Ada",', '  "age": 42', '}'], getline(1, '$'))

    Buffer(['  {"ready":true}  '])
    json.NormalizeBuffer()
    g:Equal('plain JSON: formatted', ['{', '  "ready": true', '}'], getline(1, '$'))

    Buffer(['"plain text"'])
    json.NormalizeBuffer()
    g:Equal('a JSON string without JSON inside stays', ['"plain text"'], getline(1, '$'))

    Buffer(['{\"name\":\"Ada\",\"age\":42}'])
    json.NormalizeBuffer()
    g:Equal('escaped body without quotes', ['{', '  "name": "Ada",', '  "age": 42', '}'], getline(1, '$'))

    Buffer(['{\"msg\":\"l1\\nl2\"}'])
    json.NormalizeBuffer()
    g:Equal('backslash escapes of the body are resolved', ['{', '  "msg": "l1\nl2"', '}'], getline(1, '$'))

    Buffer(['{\"oops}'])
    json.NormalizeBuffer()
    g:Equal('no JSON after unescaping: unchanged', ['{\"oops}'], getline(1, '$'))

    # a text that is no JSON is not touched: not its empty lines, not its spaces, not its "modified" state
    const prose = ['# Title', '', '  first paragraph  ', '', 'second paragraph', '']
    Buffer(prose)
    setlocal nomodified
    json.NormalizeBuffer()
    g:Equal('no JSON: the text stays as it is, empty lines too', [prose, false], [getline(1, '$'), &modified])
    g:Check('and it is said why nothing happened', g:utils#notify#History()->join("\n") =~# 'Nothing to normalize')
    Buffer(['{', '  "ready": true', '}'])
    setlocal nomodified
    json.NormalizeBuffer()
    g:Check('JSON that is formatted already: the buffer is not touched', !&modified)
    Buffer(['', '{"a":[1,', '', '2]}', ''])
    json.NormalizeBuffer()
    g:Equal('empty lines around and inside JSON', ['{', '  "a": [', '    1,', '    2', '  ]', '}'], getline(1, '$'))
    Buffer(['first', '', 'second'])
    execute "normal! ggVG\<Esc>"
    json.NormalizeSelection()
    g:Equal('a selection that is no JSON stays as it is', ['first', '', 'second'], getline(1, '$'))

    # a charwise selection inside a line: only the selection is replaced
    Buffer(['before "[1,2]" after'])
    execute "normal! 0f\"vf\"\<Esc>"
    json.NormalizeSelection()
    g:Equal('selection inside a line', ['before [', '  1,', '  2', '] after'], getline(1, '$'))

    # a linewise selection between other lines
    Buffer(['first', '{"a":"x"}', 'last'])
    execute "normal! 2GV\<Esc>"
    json.NormalizeSelection()
    g:Equal('linewise selection', ['first', '{', '  "a": "x"', '}', 'last'], getline(1, '$'))

    # mixed escaped and plain quotes
    Buffer(['{\"a\":"x"}'])
    execute "normal! 0v$\<Esc>"
    json.NormalizeSelection()
    g:Equal('mixed quotes', ['{', '  "a": "x"', '}'], getline(1, '$'))
enddef

g:RunTest(Test)