vim9script
# autoload/utils/completion.vim: the sources of the completion menu (files, words of the buffers, the rules
# that keep them quiet), the lines of the menu as a table, the options. The source of the language server is
# tried with a real server in test_lsp.vim, snippets in test_snippets.vim, MapStruct paths in test_mapstruct.vim.

import autoload 'utils/completion.vim'

# What the source {name} (a function name) offers when {text} has just been typed at the end of line 1:
# [the column it starts at, the words]. A source is asked in insert mode, the cursor behind the text.
def Ask(name: string, text: string): list<any>
    setline(1, text)
    g:test_start = -9
    # the expression of <C-r>= is legacy script
    execute $"normal! 1GA\<C-r>=execute('let g:test_start = {name}(1, \"\")')\<CR>\<Esc>"
    const start: number = g:test_start
    if start < 0
        return [start, []]
    endif
    g:test_base = strpart(text, start)
    g:test_items = []
    execute $"normal! 1GA\<C-r>=execute('let g:test_items = {name}(0, g:test_base)')\<CR>\<Esc>"
    var items: any = g:test_items
    # a source that wants to be asked again as the text grows answers with a dictionary
    if type(items) == v:t_dict
        items = items.words
    endif
    return [start, type(items) == v:t_list ? items->mapnew((_, item) => item.word) : []]
enddef

def TestMenuLine()
    const item = completion.Decorate({word: 'getName'}, 'Method', 'String')
    g:Equal('what the item is', 'String', item.menu)
    g:Check('an icon for the kind', strchars(item.kind) == 1 && item.kind !=# 'M')
    g:Equal('the highlight of the kind', 'Function', item.kind_hlgroup)
    g:Equal('a kind that is not known is shown as text', completion.Decorate({word: 'x'}, 'Text', '').kind,
        completion.Decorate({word: 'x'}, 'Nothing', '').kind)
enddef

# a source with descriptions, for a menu of several sources
def g:TestTyped(findstart: number, base: string): any
    if findstart == 1
        completion.Begin()
        return 0
    endif
    return completion.Table([
        completion.Decorate({word: 'alpha'}, 'Variable', 'SomeLongTypeName'),
        completion.Decorate({word: 'alpaca'}, 'Variable', 'int'),
    ], 'Typed')
enddef

# a source without descriptions
def g:TestPlain(findstart: number, base: string): any
    if findstart == 1
        completion.Begin()
        return 0
    endif
    return completion.Table([completion.Decorate({word: 'alpenhorn'}, 'Keyword', '')], 'Plain')
enddef

# A source that is asked again with every character, as the one of a server that has more than it sent: its
# descriptions grow with the text.
def g:TestGrowing(findstart: number, base: string): any
    if findstart == 1
        completion.Begin()
        g:test_growing = matchstr(getline('.'), '\k*\%' .. col('.') .. 'c')
        return 0
    endif
    return {words: completion.Table([completion.Decorate({word: 'alpinist'}, 'Class', repeat('p', len(g:test_growing) * 3))], 'Growing'),
        refresh: 'always'}
enddef

# the last source of that menu: it notes the lines the sources before it gave, every time
def g:TestSpy(findstart: number, base: string): any
    if findstart == 1
        return 0
    endif
    g:test_lines = complete_info(['items']).items->mapnew((_, line) => line.menu)
    return {words: [], refresh: 'always'}
enddef

# the lines of a menu of one source
def Lines(items: list<dict<any>>, source: string): list<dict<any>>
    completion.Begin()
    return completion.Table(items, source)
enddef

def TestTable()
    const Items = (): list<dict<any>> => [
        completion.Decorate({word: 'request'}, 'Variable', 'CardTransferInitiationRequest'),
        completion.Decorate({word: 'REQUESTED'}, 'EnumMember', 'HttpStatus'),
        completion.Decorate({word: 'requireNonNull'}, 'Method', ''),
    ]
    const items = Items()
    const lines = Lines(items, 'LSP')
    g:Equal('the descriptions are filled up to the widest one: the sources stand in a column', [
        'CardTransferInitiationRequest  LSP',
        'HttpStatus                     LSP',
        '                               LSP',
    ], lines->mapnew((_, line) => line.menu))
    g:Equal('the items themselves stay as they were', 'HttpStatus', items[1].menu)
    g:Equal('no description in the whole menu: the source follows the name', ['Buffer', 'Buffer'],
        Lines([completion.Decorate({word: 'x'}, 'Text', ''), completion.Decorate({word: 'y'}, 'Text', '')], 'Buffer')
            ->mapnew((_, line) => line.menu))
    g:Equal('nothing to show: nothing', [], Lines([], 'LSP'))

    const long = Lines([completion.Decorate({word: 'x'}, 'Class', repeat('a', 60))], 'LSP')[0].menu
    g:Equal('a long description is cut, with a sign', [repeat('a', 31) .. '…  LSP', 37], [long, strdisplaywidth(long)])
    const wide = Lines([completion.Decorate({word: 'x'}, 'Text', '日本語'), completion.Decorate({word: 'y'}, 'Text', 'abcd')], 'LSP')
    g:Equal('a wide character takes two cells', ['日本語  LSP', 'abcd    LSP'], wide->mapnew((_, line) => line.menu))
    g:Equal('a tab in a description is a space', 'a b  LSP', Lines([completion.Decorate({word: 'x'}, 'Text', "a\tb")], 'LSP')[0].menu)

    const signature = 'of(' .. repeat('E e, ', 12) .. 'E last)'
    const call = Lines([completion.Decorate({word: 'of', abbr: signature}, 'Method', 'List<E>')], 'LSP')[0]
    g:Equal('a long name is cut too', [40, '…'], [strdisplaywidth(call.abbr), call.abbr[-1 :]])
    g:Equal('what is inserted is not', 'of', call.word)
    g:Check('a name that fits is left alone', !Lines([completion.Decorate({word: 'short'}, 'Text', '')], 'LSP')[0]->has_key('abbr'))
    g:Equal('a name as the menu shows it', ['short', 40], [completion.Shorten('short'), strdisplaywidth(completion.Shorten(repeat('n', 50)))])

    g:Equal('a word of a buffer is known as such (<CR> does not take it unasked)', [true, true, false, false],
        [{menu: 'Buffer'}, {menu: '            Buffer'}, {menu: 'Buffer  LSP'}, lines[0]]->mapnew((_, line) => completion.IsWord(line)))

    # a menu of several sources: the first one that has lines sets the width
    edit words.txt
    setline(1, ['alphabet alpine', ''])
    &l:complete = 'Fg:TestTyped,Futils#completion#Buffer,Fg:TestSpy'
    g:test_lines = []
    execute "normal! 2GAalp\<C-n>\<Esc>"
    g:Equal('the sources of a menu stand in one column, whichever source a line is from', [
        'SomeLongTypeName  Typed',
        'int               Typed',
        '                  Buffer',
        '                  Buffer',
    ], g:test_lines)
    &l:complete = 'Fg:TestPlain,Fg:TestTyped,Fg:TestSpy'
    setline(2, '')
    execute "normal! 2GAalp\<C-n>\<Esc>"
    g:Equal('a menu that began without descriptions stays without', ['Plain', 'Typed', 'Typed'], g:test_lines)
    # A source that is asked again as the text grows. Only the autocompletion asks again in Vim 9.1, and that
    # starts with typed keys alone: there this is tried in a terminal.
    if v:version >= 902
        # every text gets a table of its own
        &l:complete = 'Fg:TestGrowing,Futils#completion#Buffer,Fg:TestSpy'
        setline(2, '')
        execute "normal! 2GAalp\<C-n>\<C-p>\<Esc>"
        g:Equal('asked for three characters', ['ppppppppp  Growing', '           Buffer', '           Buffer'], g:test_lines)
        setline(2, '')
        execute "normal! 2GAalp\<C-n>\<C-p>i\<Esc>"
        g:Equal('asked again for four: its line is wider now, and the words of the buffers follow',
            ['pppppppppppp  Growing', '              Buffer'], g:test_lines)
    endif
    setlocal complete<
    set nomodified
enddef

def TestServerItems()
    # what the LSP plugin makes of the items of a server: the word that is inserted, the item of the server
    const Items = (): list<dict<any>> => [
        {word: 'getName', abbr: 'getName()', menu: 'String', user_data: {label: 'getName', kind: 2, textEditText: 'getName()',
            textEdit: {newText: 'getName', insert: {}, replace: {}}}},
        {word: 'getClass', menu: 'Class<?>', user_data: {label: 'getClass', kind: 2}},
        {word: 'spring:', menu: 'String', user_data: {label: 'spring.application.name', kind: 10, textEdit: {newText: "spring:\n  application:\n    name: ", range: {}}}},
        {word: 'toString', menu: '', user_data: {label: "toString() : String - Override method in 'Object'", kind: 2, textEdit: {newText: 'x', range: {}}}},
        {word: 'plain', menu: 'x', user_data: ''},
    ]
    var offered = completion.ServerItems(Items(), 'getn')
    g:Equal('the items whose word begins with what is typed, any case', ['getName'], offered->mapnew((_, item) => item.word))
    g:Equal('what it is', 'String', offered[0].menu)
    g:Equal('the icon of its kind', 'Function', offered[0].kind_hlgroup)
    g:Equal('the text of an edit that came apart from its range is put into the edit', 'getName()', offered[0].user_data.textEdit.newText)
    offered = completion.ServerItems(Items(), 'spring.app')
    g:Equal('a key typed as a path: taken by its label, which becomes the word', ['spring.application.name'], offered->mapnew((_, item) => item.word))
    g:Check('its edit still writes the nested keys', offered[0].user_data.textEdit.newText =~# "^spring:\n")
    g:Equal('a label that is a description is no word', [], completion.ServerItems(Items(), 'toString()')->mapnew((_, item) => item.word))
    g:Equal('nothing typed: everything', 5, len(completion.ServerItems(Items(), '')))
    g:Equal('an item without the data of a server is text', 'String', completion.ServerItems(Items(), 'pl')[0].kind_hlgroup)
enddef

def TestBuffer()
    edit words.txt
    setline(1, ['', 'alphabet alpine Alpaca', 'beta alphabetic alp', 'gamma'])
    g:Equal('the words that begin with what is typed, each once, not the typed text itself',
        [0, ['alphabet', 'alpine', 'Alpaca', 'alphabetic']], Ask('utils#completion#Buffer', 'alp'))
    g:Equal('only what was typed last is completed', [4, ['gamma']], Ask('utils#completion#Buffer', 'foo gam'))
    g:Equal('a capital makes the case count', [0, ['Alpaca']], Ask('utils#completion#Buffer', 'Alp'))
    g:Equal('two characters are too few', [0, []], Ask('utils#completion#Buffer', 'al'))
    g:Equal('but the source stays in: Vim asks it again when the third one is typed', 'always',
        completion.Buffer(0, 'al').refresh)
    g:Equal('nothing typed', [-2, []], Ask('utils#completion#Buffer', 'alpha '))
    setline(2, range(1, 30)->mapnew((_, n) => $'prefix{n}')->join(' '))
    g:Equal('no more than a handful of them', 8, len(Ask('utils#completion#Buffer', 'pref')[1]))
    # the other windows of the tab page
    new other.txt
    setline(1, ['delta deltoid'])
    wincmd p
    g:Equal('words of another window', [0, ['deltoid']], [Ask('utils#completion#Buffer', 'delt')[0], Ask('utils#completion#Buffer', 'delt')[1]->filter((_, word) => word ==# 'deltoid')])
    wincmd p
    bwipeout!
    set nomodified
enddef

def TestPath()
    mkdir('docs/sub', 'p')
    writefile([], 'docs/one.txt')
    writefile([], 'docs/two.md')
    edit notes.md
    g:Equal('the files of a directory, after its slash', [11, ['one.txt', 'sub', 'two.md']], Ask('utils#completion#Path', 'see ./docs/'))
    g:Equal('by the beginning of the name', [11, ['two.md']], Ask('utils#completion#Path', 'see ./docs/t'))
    g:Equal('a directory by its name alone', [5, ['one.txt', 'sub', 'two.md']], Ask('utils#completion#Path', 'docs/'))
    g:Equal('any case', [7, ['one.txt']], Ask('utils#completion#Path', './docs/ONE'))
    g:Check('from the root', Ask('utils#completion#Path', 'cat /usr/b')[1]->index('bin') >= 0)
    g:Check('from the home directory', !empty(Ask('utils#completion#Path', '~/')[1]))
    g:Equal('a folder and a file have their icons', 2,
        ['Folder', 'File']->mapnew((_, kind) => completion.Decorate({}, kind, '').kind)->uniq()->len())
    g:Equal('not the sign of a comment', [-2, []], Ask('utils#completion#Path', '    //'))
    g:Equal('nor a protocol', [-2, []], Ask('utils#completion#Path', 'https://'))
    g:Equal('not the end of a tag', [-2, []], Ask('utils#completion#Path', '<div></div'))
    g:Equal('not a division', [-2, []], Ask('utils#completion#Path', 'a / b'))
    g:Equal('no such directory: nothing', [], Ask('utils#completion#Path', 'x = total/co')[1])
    # a relative path counts from the directory of the file, not from the working directory
    edit docs/sub/deep.md
    g:Equal('relative to the file', ['one.txt', 'sub', 'two.md'], Ask('utils#completion#Path', '../')[1])
    set nomodified
    edit notes.md
enddef

def TestClaim()
    edit words.txt
    setline(1, ['alphabet alpine', ''])
    cursor(1, 1)
    g:Check('nothing is claimed at first', !completion.Claimed())
    completion.Claim()
    g:Check('claimed for this text and cursor', completion.Claimed())
    g:Equal('the other sources stay out', [-2, -2, -2], [completion.Buffer(1, ''), completion.Path(1, ''), completion.Snippets(1, '')])
    cursor(1, 5)
    g:Check('the cursor moved: free again', !completion.Claimed())
    cursor(1, 1)
    setline(2, 'changed')
    g:Check('the text changed: free again', !completion.Claimed())
    set nomodified
enddef

# The first item of a menu is in focus, and <CR> takes it, where it is what is meant.
def TestFocus()
    enew!
    # an item as the menu has it: {shown} is what the menu shows of it when that is more than its word
    const Item = (word: string, kind: string, source: string, shown: string): dict<any> =>
        completion.Table([completion.Decorate(shown ==# word ? {word: word} : {word: word, abbr: shown}, kind, '')], source)[0]
    # is {item} what is meant when it is the first one of the menu and {typed} stands before the cursor? The
    # question is asked in insert mode: there the cursor stands behind the text.
    const Meant = (typed: string, item: dict<any>): bool => {
        g:test_item = item
        setline(1, '    ' .. typed)
        execute "normal! 1GA\<C-r>=execute('let g:test_meant = utils#completion#FirstIsMeant([g:test_item])')\<CR>\<Esc>"
        return g:test_meant
    }
    const call = Item('getName', 'Method', 'LSP', 'getName()')
    b:completion_accept_first = true
    g:Equal('in code: an item of the server, a snippet, a file; not a mere word of a buffer', [true, true, true, false],
        [call, Item('sout', 'Snippet', 'Snippet', 'sout'), Item('src', 'Folder', 'Path', 'src'), Item('getter', 'Text', 'Buffer', 'getter')]
            ->mapnew((_, item) => Meant('ge', item)))
    g:Check('what is typed already is nothing to accept (a keyword, a field)', !Meant('end', Item('end', 'Keyword', 'LSP', 'end')))
    g:Check('unless accepting adds something: the brackets of a call', Meant('getName', call))
    g:Check('or the text of a snippet whose name is typed in full', Meant('sout', Item('sout', 'Snippet', 'Snippet', 'sout')))
    g:Check('a snippet with a sign in its name', Meant('@mapping', Item('@mapping', 'Snippet', 'Snippet', '@mapping')))
    g:Check('no menu, nothing meant', !completion.FirstIsMeant([]))
    b:completion_accept_first = false
    g:Check('in a text nothing is in focus: <CR> stays a line break', !Meant('ge', call))
    unlet b:completion_accept_first
    g:Check('a buffer without a language server: the same', !Meant('ge', call))

    # the key that is fed for the focus: something in insert mode only
    g:Check('the focus key of insert mode', maparg('<Plug>(completion-focus)', 'i') =~# 'FocusKeys')
    g:Equal('in the other modes it is nothing', ['<Nop>', '<Nop>', '<Nop>', '<Nop>', '<Nop>'],
        ['n', 'x', 'o', 'c', 't']->mapnew((_, mode) => maparg('<Plug>(completion-focus)', mode)))
    g:Check('a changed menu is looked at', !empty(autocmd_get({group: 'CompletionSetup', event: 'CompleteChanged'})))
    unlet g:test_item g:test_meant
    set nomodified
enddef

def TestOptions()
    g:Check('the autocompletion of Vim is on', &autocomplete)
    g:Equal('snippets, files and words everywhere', 'Futils#completion#Snippets,Futils#completion#Path,Futils#completion#Buffer', &g:complete)
    g:Equal('the server first, where there is one',
        'Futils#completion#Lsp,Futils#completion#Snippets,Futils#completion#Path,Futils#completion#Buffer', completion.Sources(true))
    g:Equal('a source of a module before it', 'FOther,Futils#completion#Lsp', completion.Sources(true, ['FOther'])->strpart(0, 28))
    g:Check('the documentation of an item in a popup', &completeopt =~# 'popuphidden' && &completeopt =~# 'menuone')
    g:Equal('the icon comes first', 'kind,abbr,menu', &completeitemalign)
    g:Check('Ctrl+Space opens the menu', maparg('<C-Space>', 'i') =~? 'c-n' && maparg('<C-@>', 'i') =~? 'c-n')
    # an undo break must not be the last key of a typed sign: the autocompletion starts after a typed character
    g:Equal('a dot is the last key of its mapping', ['<C-G>u.', '<C-G>u,', '<C-G>u;'], ['.', ',', ';']->mapnew((_, key) => maparg(key, 'i')))
    doautocmd <nomodeline> InsertEnter
    sleep 20m
    g:Check('<CR> accepts an item of the menu', maparg('<CR>', 'i') =~# 'Enter')
    # a prompt keeps its own completion
    new
    setlocal buftype=prompt
    doautocmd <nomodeline> InsertEnter
    g:Equal('no menu by itself in a prompt: it has no sources', '', &l:complete)
    bwipeout!
    g:Check('everywhere else the sources stay', &autocomplete && &complete =~# 'Buffer')
enddef

def Test()
    TestMenuLine()
    TestTable()
    TestServerItems()
    TestBuffer()
    TestPath()
    TestClaim()
    TestFocus()
    TestOptions()
enddef

g:RunTest(Test)