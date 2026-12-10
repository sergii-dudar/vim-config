vim9script
# The whole config loads without an error and the main pieces are in place.

def Test()
    const errors = execute('messages')->split("\n")->filter((_, line) => line =~# '\<E\d\+:\|^Error')
    g:Equal('no error messages at start', [], errors)
    g:Equal('colour scheme', 'islands-dark', get(g:, 'colors_name', ''))
    g:Check('true colour', &termguicolors)
    g:Check('undo files in the state directory', &undodir =~# 'state/vim/undo')
    g:Check('no swap file', !&swapfile)
    g:Equal('leader', ' ', g:mapleader)
    g:Equal('indent', [4, 4, true], [&tabstop, &shiftwidth, &expandtab])
    if has('keymap')
        g:Equal('Ukrainian keymap', 'ukrainian-custom', &keymap)
        g:Equal('English by default', 0, &iminsert)
    endif

    const maps = [
        ['n', '<Space>,'], ['n', '<Space>/'], ['n', '<Space><Space>'], ['n', '<Space>e'], ['n', '<Space>gg'],
        ['n', '<Space>yf'], ['x', '<Space>yp'], ['n', '<Space>H'], ['n', '<Space>h'], ['n', '<Space>3'],
        ['n', '<C-N>'], ['n', '<C-P>'], ['n', 'K'], ['x', 'J'], ['n', 'gsa'], ['x', 's'], ['n', 's'],
        ['n', '<M-m>'], ['n', '<M-j>'], ['n', '<C-H>'], ['n', ']h'], ['n', 'gcc'], ['n', '<Space>Cd'],
        ['x', '<Space>Cjb'], ['n', '<Space>'], ['n', '<Esc>'], ['i', '<C-R>'], ['n', '<C-]>'], ['n', 'gS'],
        ['n', '<Space>uu'], ['n', '<Space>D'], ['n', '<Space>qs'], ['n', '<Space>zz'], ['n', '<Space>ge'],
        ['n', '<Space>k'], ['n', '<Space>ca'], ['n', '<Space>cr'], ['n', '<Space>cf'], ['n', '<Space>uf'],
        ['i', '<Tab>'], ['s', '<Tab>'], ['i', '<C-@>'],
    ]
    for [mode, lhs] in maps
        g:Check($'mapping {mode} {lhs}', !empty(maparg(lhs, mode)))
    endfor
    g:Equal('q does not record', '<Nop>', maparg('q', 'n'))
    g:Equal('no global terminal mapping on <Esc><Esc> (fzf popup)', '', maparg('<Esc><Esc>', 't'))

    for command in ['Files', 'RG', 'Fern', 'Git', 'GitGutter', 'UndotreeToggle', 'DBUI', 'WhichKey', 'DiffClipboard',
            'ChangedFiles', 'DiffPanel', 'Notifications', 'EnableBinary', 'DisableBinary', 'TmuxNavigateLeft',
            'SplitjoinSplit', 'PlugStatus']
        g:Check($'command :{command}', exists(':' .. command) == 2)
    endfor

    g:Check('which-key: git group', get(g:which_key_map, 'g', {})->get('name', '') == '+git')
    g:Equal('which-key: description', 'Find Files (cwd)', g:which_key_map[','][1])
    g:Check('which-key: visual map', g:which_key_map_visual->has_key('y'))
    g:Check('file type of *.avsc', execute('autocmd filetypedetect BufRead *.avsc') =~# 'json')
    g:Check('indent guides in listchars', &l:listchars =~# 'leadmultispace')

    # loaded on demand: the LSP plugin with the first file of a language, the snippets with the first insert
    g:Check('the LSP plugin is not loaded at start', !exists('g:loaded_lsp'))
    g:Check('the debugger is not loaded at start', !exists('*vimspector#Launch'))
    setfiletype lua
    g:Check('a lua buffer loads the LSP plugin', exists('g:loaded_lsp') && exists(':LspHover') == 2)

    # The cursor does not blink. In kitty the code that shows the cursor would also start its blinking. Only an
    # ordinary start reads the codes of the terminal, so another Vim is asked; nothing is checked where kitty is
    # not installed.
    system('infocmp xterm-kitty')
    if v:shell_error == 0
        const answer = $TEST_TMP .. '/cursor-codes'
        const report = $'call writefile([&t_ve, &t_EI, &t_SI, &t_SR], "{answer}")'
        system($'TERM=xterm-kitty {shellescape(v:progpath)} -N -u {shellescape(g:vim_config_dir .. "/vimrc")} --not-a-term'
            .. $' -c {shellescape(report)} -c "qa!" </dev/null >/dev/null 2>&1')
        const codes = readfile(answer)
        g:Equal('kitty: showing the cursor does not start its blinking', "\e[?25h", codes[0])
        g:Equal('the shapes are the ones that do not blink', ["\e[2 q", "\e[6 q", "\e[4 q"], codes[1 : 3])
    endif
enddef

g:RunTest(Test)