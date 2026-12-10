vim9script
# A real language server (lua-language-server) against a small project: attach, keys, definition, hover,
# diagnostics, completion, snippets, formatting. Skipped when the server is not installed.

import autoload 'utils/langserver.vim'
import autoload 'utils/completion.vim'
import autoload 'utils/format.vim'
# The LSP plugin comes with the first file of a language (plugins/lsp.vim): here it is imported before that.
plug#load('lsp')
import autoload 'lsp/lsp.vim'

const wait_limit_ms = 30000

# Wait until {Condition} holds; the sleeps let Vim handle the messages of the server.

def Test()
    const servers = langserver.Servers()
    g:Check('server definitions exist', !empty(servers))
    if servers->indexof((_, server) => server.name == 'lua_ls') < 0
        # nothing to test against on this machine
        return
    endif

    mkdir('proj')
    writefile(['{}'], 'proj/.luarc.json')
    # found by stylua through the path of the buffer
    writefile(['indent_type = "Spaces"', 'indent_width = 4'], 'proj/stylua.toml')
    writefile([
        'local M = {}',
        '',
        'function M.greet(name)',
        '    return "hello " .. name',
        'end',
        '',
        'local value = M.greet("x")',
        'print(undefined_global_xyz, value)',
        'return M',
    ], 'proj/main.lua')

    # the plugin starts on VimEnter, which comes after this script
    g:LspEnable()
    edit proj/main.lua
    g:Check('the server gets ready', g:WaitFor(() => g:LspServerReady(), wait_limit_ms))
    # a balloon under the mouse would make the terminal report every movement of the mouse: the cursor flickers
    g:Check('the plugin asks for no balloons', !&balloonevalterm && empty(&balloonexpr))
    g:Equal('attached server', 'lua_ls', langserver.Names())

    # what OnAttach of plugins/lsp.vim sets up
    g:Check('gd is mapped in the buffer', maparg('gd', 'n', false, true)->get('buffer', 0) == 1)
    g:Check('gr is mapped in the buffer', !empty(maparg('gr', 'n')))
    g:Equal('the server is the first source of the completion menu', 'Futils#completion#Lsp', &l:complete->split(',')[0])
    g:Check('<CR> takes the first item in this buffer', get(b:, 'completion_accept_first', false))
    g:Equal('the menu is the one of Vim: the plugin only answers', 'g:LspOmniFunc', &omnifunc)

    # definition
    cursor(7, 18)
    execute 'LspGotoDefinition'
    g:Check('goto definition lands on the function', g:WaitFor(() => line('.') == 3, wait_limit_ms))

    # hover
    cursor(7, 18)
    const server = lsp.Server()
    const hover = server.rpc('textDocument/hover', server.getTextDocPosition(false))
    g:Check('hover describes the function', string(get(hover, 'result', {})) =~# 'greet')

    # diagnostics: the undefined global
    g:Check('diagnostics arrive', g:WaitFor(() => get(langserver.DiagnosticCounts(), 'Warn', 0) > 0, wait_limit_ms))

    # completion: members of M
    cursor(7, 17)
    const reply = server.rpc('textDocument/completion', server.getTextDocPosition(false))
    const result: any = get(reply, 'result', {})
    const items: list<any> = type(result) == v:t_dict ? get(result, 'items', []) : result
    g:Check('completion offers greet', items->indexof((_, item) => item.label =~# '^greet') >= 0)

    # the snippet engine comes with the first insert; then the snippets of friendly-snippets are known to it
    g:Check('no snippet engine before the first insert', !exists('g:loaded_vsnip'))
    doautocmd <nomodeline> InsertEnter
    g:Check('the first insert loads it', exists('g:loaded_vsnip') && exists('g:loaded_vsnip_integ'))
    g:Check('snippets for lua', !empty(vsnip#source#find(bufnr())->flattennew(1)))
    sleep 20m
    g:Check('<CR> accepts an item of the menu, after lexima has mapped the key', maparg('<CR>', 'i') =~# 'Enter')

    # the source of the menu: asked in insert mode behind "M.gr", first for the column, then for the items
    setline(7, 'local value = M.gr')
    g:test_start = -9
    execute "normal! 7GA\<C-r>=execute('let g:test_start = utils#completion#Lsp(1, \"\")')\<CR>\<Esc>"
    g:Equal('the server source: where the completed text begins', 16, g:test_start)
    # The source waits for the answer and gives up when a key is typed meanwhile. A test has no keyboard to
    # look at (Vim would end at the end of its input): the answer is waited for here.
    g:Check('the server answers', g:WaitFor(() => !lsp.Server().omniCompletePending, wait_limit_ms))
    const offered: any = completion.Lsp(0, 'gr')
    const words: list<dict<any>> = type(offered) == v:t_dict ? offered.words : (type(offered) == v:t_list ? offered : [])
    const greet = words->copy()->filter((_, item) => item.word =~# '^greet')
    g:Check('it offers greet', !empty(greet))
    g:Check('with the name of the source and an icon', !empty(greet) && greet[0].menu =~# 'LSP$' && strchars(greet[0].kind) == 1 && !empty(greet[0].kind_hlgroup))
    setline(7, 'local value = M.greet("x")')

    # formatting with the command-line formatter of the file type
    if executable('stylua')
        g:Equal('formatter of a lua buffer', 'stylua', fnamemodify(format.Formatter()[0], ':t'))
        setline(1, ['local   M={}', '', 'function M.greet(name)', 'return "hello "..name', 'end', '', 'return M'])
        :8,$delete _
        cursor(4, 1)
        format.Buffer()
        g:Equal('formatted', ['local M = {}', '', 'function M.greet(name)', '    return "hello " .. name', 'end', '', 'return M'],
            getline(1, '$'))
        g:Equal('the cursor stays on its line', 4, line('.'))
        g:autoformat = false
        setline(1, 'local   M={}')
        format.OnSave()
        g:Equal('format on save can be switched off', 'local   M={}', getline(1))
        g:autoformat = true
        format.OnSave()
        g:Equal('format on save', 'local M = {}', getline(1))
    endif
    set nomodified
enddef

g:RunTest(Test)