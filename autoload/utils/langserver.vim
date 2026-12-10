vim9script
# Language servers for yegappan/lsp: which ones exist on this machine, with which settings (the servers of the
# Neovim config: lua/plugins/editor/lsp-servers.lua and the LazyVim language extras).
#
# • EnsureToolPath — make the programs Mason installed for Neovim visible to Vim
# • Servers — the server definitions whose program is installed (on $PATH or in Mason's directory)
# • FileTypes — every file type a server is defined for (the LSP plugin is loaded with the first such file)
# • Run — run a command of the LSP plugin, with a plain message where no server is involved
# • Options — the options of the LSP plugin
# • ToggleInlayHints / ToggleDiagnostics — switch them for all buffers
# • HighlightReferences / ClearReferences — mark the symbol under the cursor in the buffer (on CursorHold)
# • Names — names of the servers attached to the current buffer (status line)
# • DiagnosticCounts — errors / warnings / ... of the current buffer (status line)

import autoload 'utils/notify.vim'

# Mason (the installer of the Neovim config) keeps the servers, formatters and linters here. They are used from
# there: nothing is installed twice.
const mason_bin = expand('~/.local/share/nvim/mason/bin')

var inlay_hints = true
var diagnostics = true

# `path` is the program name; `syncInit` for servers that are slow to answer "initialize".
const servers: list<dict<any>> = [
    {
        name: 'lua_ls',
        filetype: ['lua'],
        path: 'lua-language-server',
        args: [],
        rootSearch: ['.luarc.json', '.luarc.jsonc', '.stylua.toml', 'stylua.toml', '.git/'],
        workspaceConfig: {
            Lua: {
                workspace: {checkThirdParty: false},
                completion: {callSnippet: 'Replace'},
                doc: {privateName: ['^_']},
                hint: {enable: true, setType: false, paramType: true, paramName: 'Disable', semicolon: 'Disable', arrayIndex: 'Disable'},
                # stylua formats (autoload/utils/format.vim)
                format: {enable: false},
            },
        },
    },
    {
        name: 'bashls',
        filetype: ['sh', 'bash', 'zsh'],
        path: 'bash-language-server',
        args: ['start'],
    },
    {
        name: 'jsonls',
        filetype: ['json', 'jsonc'],
        path: 'vscode-json-language-server',
        args: ['--stdio'],
        initializationOptions: {provideFormatter: true},
        workspaceConfig: {json: {format: {enable: true}, validate: {enable: true}}},
    },
    {
        name: 'yamlls',
        filetype: ['yaml'],
        path: 'yaml-language-server',
        args: ['--stdio'],
        workspaceConfig: {
            redhat: {telemetry: {enabled: false}},
            yaml: {
                keyOrdering: false,
                format: {enable: true},
                validate: true,
                schemaStore: {enable: true, url: 'https://www.schemastore.org/api/json/catalog.json'},
            },
        },
    },
    {
        name: 'marksman',
        filetype: ['markdown'],
        path: 'marksman',
        args: ['server'],
    },
    {
        name: 'pyright',
        filetype: ['python'],
        path: 'pyright-langserver',
        args: ['--stdio'],
        rootSearch: ['pyproject.toml', 'setup.py', 'setup.cfg', 'requirements.txt', 'pyrightconfig.json', '.git/'],
        workspaceConfig: {
            python: {analysis: {autoSearchPaths: true, useLibraryCodeForTypes: true, diagnosticMode: 'openFilesOnly'}},
        },
    },
    {
        # lint + format + organize imports; hover and the rest come from pyright
        name: 'ruff',
        filetype: ['python'],
        path: 'ruff',
        args: ['server'],
        features: {hover: false, completion: false, definition: false},
    },
    {
        name: 'rust_analyzer',
        filetype: ['rust'],
        path: 'rust-analyzer',
        args: [],
        syncInit: true,
        rootSearch: ['Cargo.toml'],
        initializationOptions: {
            cargo: {allFeatures: true, loadOutDirsFromCheck: true, buildScripts: {enable: true}},
            checkOnSave: true,
            procMacro: {enable: true},
        },
    },
    {
        name: 'clangd',
        filetype: ['c', 'cpp', 'objc', 'objcpp'],
        path: 'clangd',
        args: ['--background-index', '--clang-tidy', '--header-insertion=iwyu', '--completion-style=detailed',
            '--function-arg-placeholders', '--fallback-style=llvm'],
    },
    {
        name: 'gopls',
        filetype: ['go', 'gomod', 'gowork', 'gotmpl'],
        path: 'gopls',
        args: [],
        syncInit: true,
        rootSearch: ['go.work', 'go.mod', '.git/'],
        workspaceConfig: {
            gopls: {gofumpt: true, staticcheck: true, usePlaceholders: true, completeUnimported: true, semanticTokens: true},
        },
    },
    {
        name: 'vtsls',
        filetype: ['javascript', 'javascriptreact', 'typescript', 'typescriptreact'],
        path: 'vtsls',
        args: ['--stdio'],
        rootSearch: ['tsconfig.json', 'jsconfig.json', 'package.json', '.git/'],
    },
    {
        name: 'lemminx',
        filetype: ['xml', 'xsd', 'xsl', 'xslt', 'svg'],
        path: 'lemminx',
        args: [],
    },
    {
        name: 'taplo',
        filetype: ['toml'],
        path: 'taplo',
        args: ['lsp', 'stdio'],
    },
    {
        name: 'dockerls',
        filetype: ['dockerfile'],
        path: 'docker-langserver',
        args: ['--stdio'],
    },
    {
        name: 'terraformls',
        filetype: ['terraform', 'terraform-vars'],
        path: 'terraform-ls',
        args: ['serve'],
    },
    {
        name: 'helm_ls',
        filetype: ['helm'],
        path: 'helm_ls',
        args: ['serve'],
    },
]

# Signs of the diagnostics: Nerd Font fa-times_circle, fa-warning, fa-info_circle, fa-lightbulb_o.
const options = {
    # The menu is Vim's own autocompletion (autoload/utils/completion.vim): the plugin only answers its omni
    # function. Snippets and the words of the buffers are sources of that menu, not items of the plugin.
    autoComplete: false,
    omniComplete: true,
    # prefix match, any case: the items keep the order the server ranked them in (a fuzzy match would re-sort)
    completionMatcher: 'icase',
    filterCompletionDuplicates: true,
    # the server may send snippets (a call with its arguments): vim-vsnip expands them
    snippetSupport: true,
    showSignature: true,
    showInlayHints: true,
    semanticHighlight: true,
    # the symbol under the cursor is marked on CursorHold instead (plugins/lsp.vim): the option of the plugin asks
    # the server on every cursor move
    autoHighlight: false,
    autoHighlightDiags: true,
    showDiagWithSign: true,
    showDiagWithVirtualText: true,
    diagVirtualTextAlign: 'after',
    showDiagInPopup: true,
    # A diagnostic in a balloon under the mouse needs 'balloonevalterm': the terminal then reports every
    # movement of the mouse and Vim hides and shows the cursor for each report, so the cursor flickers while
    # the mouse moves. The text of a diagnostic is behind its line already.
    showDiagInBalloon: false,
    showDiagOnStatusLine: false,
    diagSignErrorText: "",
    diagSignWarningText: "",
    diagSignInfoText: "",
    diagSignHintText: "",
    usePopupInCodeAction: true,
    popupBorder: true,
    outlineOnRight: true,
    outlineWinSize: 40,
    # a server that is not installed is skipped by Servers(): no message about it
    ignoreMissingServer: true,
}

export def Options(): dict<any>
    return deepcopy(options)
enddef

# Put Mason's directory on $PATH of Vim, at the end: a program installed on the system wins over Mason's copy.
# Servers, formatters and the programs they start themselves (shellcheck for bash-language-server) are found
# through it.
export def EnsureToolPath()
    if isdirectory(mason_bin) && stridx($PATH, mason_bin) < 0
        $PATH = $PATH .. ':' .. mason_bin
    endif
enddef

export def Servers(): list<dict<any>>
    EnsureToolPath()
    return deepcopy(servers)->filter((_, server) => executable(server.path) == 1)
enddef

export def FileTypes(): list<string>
    var filetypes: list<string> = []
    for server in servers
        filetypes->extend(server.filetype)
    endfor
    return filetypes->sort()->uniq()
enddef

# {command}: an Ex command of the LSP plugin, e.g. 'LspHover'. The plugin is only loaded once a file with a
# language server was opened: before that its commands do not exist.
export def Run(command: string)
    if exists(':' .. command->split()[0]) == 2
        execute command
    else
        notify.Info('No language server for this buffer')
    endif
enddef

export def ToggleInlayHints()
    inlay_hints = !inlay_hints
    Run('LspInlayHints ' .. (inlay_hints ? 'enable' : 'disable'))
    notify.Info('Inlay hints: ' .. (inlay_hints ? 'on' : 'off'))
enddef

export def ToggleDiagnostics()
    diagnostics = !diagnostics
    Run('LspDiag highlight ' .. (diagnostics ? 'enable' : 'disable'))
    notify.Info('Diagnostics: ' .. (diagnostics ? 'on' : 'off'))
enddef

export def HighlightReferences()
    if mode() == 'n' && !empty(lsp#buffer#CurbufGetServer('documentHighlight'))
        execute 'silent! LspHighlight'
    endif
enddef

export def ClearReferences()
    execute 'silent! LspHighlightClear'
enddef

export def Names(): string
    if !exists('g:loaded_lsp')
        return ''
    endif
    return lsp#buffer#CurbufGetServers()->mapnew((_, server) => server.name)->join(' ')
enddef

export def DiagnosticCounts(): dict<number>
    if !exists('g:loaded_lsp')
        return {}
    endif
    return lsp#lsp#ErrorCount()
enddef