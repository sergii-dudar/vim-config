vim9script
# autoload/utils/toggle.vim, keys.vim, actions.vim, a few mappings and the auto-save run for real.

import autoload 'utils/toggle.vim'
import autoload 'utils/keys.vim'
import autoload 'utils/actions.vim'

# Put {text} in a fresh buffer with the cursor on the first occurrence of {at}, toggle, return the line.
def Toggled(text: string, at: string): string
    enew!
    setline(1, text)
    cursor(1, stridx(text, at) + 1)
    toggle.Word()
    return getline(1)
enddef

var called: list<string> = []

def TestToggle()
    g:Equal('true -> false', 'let x = false', Toggled('let x = true', 'true'))
    g:Equal('cursor inside the word', 'let x = false', Toggled('let x = true', 'ue'))
    g:Equal('Capitalized', 'No, thanks', Toggled('Yes, thanks', 'Yes'))
    g:Equal('UPPER CASE', 'DEBUG = OFF', Toggled('DEBUG = ON', 'ON'))
    g:Equal('a cycle of three', 'protected void run()', Toggled('public void run()', 'public'))
    g:Equal('the cycle wraps', 'public void run()', Toggled('private void run()', 'private'))
    g:Equal('two-character symbol', 'a || b', Toggled('a && b', '&&'))
    g:Equal('second character of a symbol', 'a != b', Toggled('a == b', '= b'))
    g:Equal('single character', 'a - b', Toggled('a + b', '+'))
    g:Equal('nothing to toggle: unchanged', 'plain words', Toggled('plain words', 'plain'))

    enew!
    setline(1, 'first true, second true')
    cursor(1, 20)
    toggle.Word()
    g:Equal('only the occurrence under the cursor', 'first true, second false', getline(1))

    setlocal nowrap
    toggle.Option('wrap')
    g:Check('Option flips a window option', &l:wrap)
    setlocal number relativenumber
    toggle.LineNumbers()
    g:Equal('LineNumbers off', [false, false], [&l:number, &l:relativenumber])
    toggle.LineNumbers()
    g:Equal('LineNumbers back', [true, true], [&l:number, &l:relativenumber])

    only!
    toggle.Zoom()
    g:Equal('Zoom with one window does nothing', 1, tabpagenr('$'))
    vsplit
    toggle.Zoom()
    g:Equal('Zoom opens a tab with the window alone', [2, 1], [tabpagenr('$'), winnr('$')])
    toggle.Zoom()
    g:Equal('Zoom again goes back', [1, 2], [tabpagenr('$'), winnr('$')])
    only!
enddef

def TestKeys()
    keys.Map('n', '<leader>Zta', () => called->add('function'), 'Test function')
    keys.Map('nx', '<leader>Ztb', '<Cmd>g:test_keys_string = 1<CR>', 'Test string')
    keys.Group('<leader>Zt', 'tests')
    g:Equal('description in the tree', 'Test function', g:which_key_map.Z.t.a[1])
    g:Equal('group name', '+tests', g:which_key_map.Z.t.name)
    g:Equal('visual tree', 'Test string', g:which_key_map_visual.Z.t.b[1])
    g:Check('normal-only mapping is not in the visual tree', !g:which_key_map_visual.Z.t->has_key('a'))
    # feedkeys, not :normal: the command line drops a leading space, and <leader> is one
    feedkeys("\<Space>Zta", 'x')
    g:Equal('a function mapping runs', ['function'], called)
    feedkeys("\<Space>Ztb", 'x')
    g:Equal('a string mapping runs', 1, get(g:, 'test_keys_string', 0))

    keys.Map('n', '<leader>Zx<Bar>', '<Nop>', 'Bar key')
    g:Equal('<Bar> is stored as |', 'Bar key', g:which_key_map.Z.x['|'][1])
    keys.Map('n', '<leader>Zx<Tab>', '<Nop>', 'Tab key')
    g:Equal('<Tab> keeps its name', 'Tab key', g:which_key_map.Z.x['<Tab>'][1])
    # a mapping that is also a prefix keeps its description as the group name
    keys.Map('n', '<leader>Zy', '<Nop>', 'Mapping and prefix')
    keys.Map('n', '<leader>Zyz', '<Nop>', 'Longer')
    g:Equal('mapping + prefix', ['Mapping and prefix', 'Longer'], [g:which_key_map.Z.y.name, g:which_key_map.Z.y.z[1]])

    # what vim-which-key runs for a picked entry: the keys of the mapping are typed
    called = []
    g:which_key_map.Z.t.a[0]()
    feedkeys('', 'x')
    g:Equal('the which-key entry runs the mapping', ['function'], called)
enddef

def TestMappings()
    enew!
    setline(1, range(1, 40)->mapnew((_, n) => $'line {n}'))
    execute "normal 1GJ"
    g:Equal('J moves 8 lines down', 9, line('.'))
    execute "normal K"
    g:Equal('K moves 8 lines up', 1, line('.'))
    setline(1, '    indented text')
    execute "normal $H"
    g:Equal('H goes to the first non-blank', 5, col('.'))
    execute "normal L"
    g:Equal('L goes to the end of the line', 17, col('.'))

    # replace the selection with the register, the register stays
    enew!
    setline(1, ['keep', 'old'])
    execute "normal! 1Gyiw2G"
    execute "normal viws"
    g:Equal('visual s replaces with the register', ['keep', 'keep'], getline(1, '$'))
    g:Equal('the register is not overwritten', 'keep', getreg('"'))

    # surround
    enew!
    setline(1, 'word')
    execute "normal gsaiw)"
    g:Equal('gsa adds', '(word)', getline(1))
    execute "normal gsr)]"
    g:Equal('gsr replaces', '[word]', getline(1))
    execute "normal gsd]"
    g:Equal('gsd deletes', 'word', getline(1))

    # move a line with Alt+j / Alt+k
    enew!
    setline(1, ['a', 'b', 'c'])
    execute "normal 1G\<M-j>"
    g:Equal('<M-j> moves the line down', ['b', 'a', 'c'], getline(1, '$'))
    execute "normal \<M-k>"
    g:Equal('<M-k> moves it up', ['a', 'b', 'c'], getline(1, '$'))

    # comment
    # Vim 9.1 fails here with "Unknown function: vim" inside its own comment package when gcc comes from
    # :normal in a script (typed, it works): checked on 9.2 only
    if v:version >= 902
        enew!
        setlocal commentstring=#\ %s
        setline(1, 'x = 1')
        execute "normal gcc"
        g:Equal('gcc comments', '# x = 1', getline(1))
        execute "normal gcc"
        g:Equal('gcc uncomments', 'x = 1', getline(1))
    endif

    # the whole-buffer text object
    enew!
    setline(1, ['a', 'b'])
    execute "normal dig"
    g:Equal('ig is the whole buffer', [''], getline(1, '$'))
enddef

def TestActions()
    # the copy keys go to the clipboard: send them to a plain register here, the real clipboard is not touched
    actions.SetClipboardRegister('x')
    enew!
    edit notes/file.txt
    setline(1, ['    first line', '      second line', '    third'])
    actions.CopyFilePath(':.')
    g:Equal('relative path', 'notes/file.txt', getreg('x'))
    actions.CopyFileName('%:t:r')
    g:Equal('name without extension', 'file', getreg('x'))
    cursor(2, 7)
    actions.CopyFilePathWithPosition(':.')
    g:Equal('path with position', 'notes/file.txt:2:7', getreg('x'))
    execute "normal! 1GVj\<Esc>"
    actions.CopyFilePathWithPosition(':.', true)
    g:Equal('path with line range', 'notes/file.txt:1-2', getreg('x'))
    execute "normal! 1G0wvee\<Esc>"
    actions.CopyFilePathWithPosition(':.', true)
    g:Equal('path with column range', 'notes/file.txt:1:5-14', getreg('x'))
    setfiletype text
    execute "normal! 1GVjj\<Esc>"
    actions.CopySelectionWithReference()
    g:Equal('selection with reference: dedented, fenced', [
        'notes/file.txt:1-3', '```text', 'first line', '  second line', 'third', '```',
    ], getreg('x')->split("\n"))
    setline(1, 'has ``` inside')
    execute "normal! 1GV\<Esc>"
    actions.CopySelectionWithReference()
    g:Equal('fence longer than the backticks inside', '````text', getreg('x')->split("\n")[1])
    enew!
enddef

# what the autocommands of TestAutoSave heard
var heard: list<string> = []

# config/autocmds.vim: a buffer that is left is saved, and those who wait for a save hear of it.
def TestAutoSave()
    const file = getcwd() .. '/autosaved.txt'
    writefile(['one'], file)
    execute 'edit' fnameescape(file)
    augroup TestAutoSave
        autocmd!
        autocmd BufWritePre <buffer> heard->add('before')
        autocmd BufWritePost <buffer> heard->add('after ' .. expand('<afile>:t'))
    augroup END
    setline(1, 'two')
    doautocmd <nomodeline> BufLeave
    g:Equal('leaving a modified buffer writes it', [['two'], false], [readfile(file), &modified])
    g:Equal('the save is announced, and nothing runs before it (no formatting)', ['after autosaved.txt'], heard)
    doautocmd <nomodeline> BufLeave
    g:Equal('an unmodified buffer is not written again', 1, len(heard))
    setline(1, 'three')
    setlocal buftype=nowrite
    doautocmd <nomodeline> BufLeave
    g:Equal('a special buffer is left alone', ['two'], readfile(file))
    setlocal buftype=
    setlocal nomodified
    autocmd! TestAutoSave
    bwipeout!
    delete(file)
enddef

def Test()
    TestToggle()
    TestKeys()
    TestMappings()
    TestActions()
    TestAutoSave()
enddef

g:RunTest(Test)