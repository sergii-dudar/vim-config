vim9script
# Language servers, completion, snippets, formatting.
#
#   LSP client   yegappan/lsp: Vim9 script on Vim's built-in LSP channel, no extra runtime
#   servers      autoload/utils/langserver.vim; the programs come from $PATH or from Mason's directory
#   completion   Vim's own autocompletion with sources (autoload/utils/completion.vim): the language server,
#                snippets, files, words of the buffers; MapStruct paths in Java mappers
#   snippets     vim-vsnip with friendly-snippets and the JSON snippets of the Neovim config
#   formatting   autoload/utils/format.vim: command-line formatters, else the language server; on save

import autoload 'utils/keys.vim'
import autoload 'utils/langserver.vim'
import autoload 'utils/format.vim'
import autoload 'utils/completion.vim'
import autoload 'modules/java/snippets.vim' as java_snippets

completion.Setup()

# the servers and formatters Mason installed for Neovim are used from where they are
langserver.EnsureToolPath()

# The LSP plugin (18k lines of Vim9 script, 13 ms to load) comes with the first file a server exists for; the
# snippet engine with the first insert.
plug#('yegappan/lsp', {for: langserver.FileTypes() + ['java', 'spring-boot-properties-yaml', 'spring-boot-properties']})
plug#('hrsh7th/vim-vsnip', {on: []})
# expands a snippet item of the server (a function call with its arguments) when it is accepted
plug#('hrsh7th/vim-vsnip-integ', {on: []})
Plug 'rafamadriz/friendly-snippets'
autocmd InsertEnter * ++once plug#load('vim-vsnip', 'vim-vsnip-integ')

# The servers start when the first file of their type is opened.
augroup LspConfig
    autocmd!
    autocmd User LspSetup {
        g:LspOptionsSet(langserver.Options())
        g:LspAddServer(langserver.Servers())
    }
    autocmd User LspAttached OnAttach()
    autocmd BufWritePre * format.OnSave()
augroup END

# --- snippets -----------------------------------------------------------------------------------------------
# own snippets in VSCode format, shared with Neovim (snippets/<filetype>.json there)
const nvim_snippets = expand('~/.config/nvim/snippets')
# and the ones of this config (snippets/java.json: the LuaSnip snippets of the Neovim config)
g:vsnip_snippet_dirs = [g:vim_config_dir .. '/snippets'] + (isdirectory(nvim_snippets) ? [nvim_snippets] : [])
g:vsnip_snippet_dir = g:vim_data_dir .. '/vsnip'

# The snippet whose whole name stands before the cursor, when that name starts with a sign: "@mapping-ignore".
# A name of letters is not expanded by <Tab>: after "c" or "for" the key means something else too often.
def NamedSnippet(): dict<any>
    const context = vsnip#get_context()
    if empty(context)
        return {}
    endif
    const snippet: dict<any> = get(context, 'snippet', {})
    return get(snippet, 'prefix', [])->indexof((_, prefix) => prefix =~# '^\W') >= 0 ? snippet : {}
enddef

# <Tab>: next snippet field; else expand a snippet that is named in full (see NamedSnippet); else step over a
# closing bracket or quote (tabout); else a tab.
def Tab(): string
    if exists('g:loaded_vsnip')
        if vsnip#jumpable(1)
            return "\<Plug>(vsnip-jump-next)"
        endif
        const snippet = NamedSnippet()
        if !empty(snippet)
            if &filetype =~# '^java'
                # a snippet file cannot say which imports a snippet needs
                java_snippets.Note(snippet.body->join("\n"))
            endif
            return "\<Plug>(vsnip-expand)"
        endif
    endif
    const next_char = strpart(getline('.'), col('.') - 1, 1)
    return !empty(next_char) && stridx(')]}>"''`', next_char) >= 0 ? "\<Right>" : "\<Tab>"
enddef

def ShiftTab(): string
    return exists('g:loaded_vsnip') && vsnip#jumpable(-1) ? "\<Plug>(vsnip-jump-prev)" : "\<S-Tab>"
enddef

imap <expr> <Tab> <SID>Tab()
smap <expr> <Tab> <SID>Tab()
imap <expr> <S-Tab> <SID>ShiftTab()
smap <expr> <S-Tab> <SID>ShiftTab()

# --- completion keys (the "enter" preset of blink.cmp) ------------------------------------------------------
#   <CR>       accept the item in focus: in code that is the first one when the menu comes (see Enter)
#   <C-n> <C-p> / arrows   move in the menu      <C-e> close it      <C-y> accept
#   <C-Space>  open the menu without typing      <C-k> signature help
def NewLine(): string
    # lexima owns <CR> in insert mode (new line between brackets): hand the key to it
    return exists('*lexima#expand') ? lexima#expand('<CR>', 'i') : "\<CR>"
enddef

# In code (a buffer with a language server) the first item of the menu is in focus when the menu comes, and
# <CR> takes it, as with the preselected item of blink.cmp and IntelliJ - unless that item is only a word of a
# buffer, a guess (completion.FirstIsMeant has the rule). In a text (prose_filetypes) nothing is in focus and
# the key stays a line break until an item is selected: there a line often ends in a word the menu has a
# longer one for.
const prose_filetypes = ['', 'text', 'markdown', 'gitcommit', 'mail', 'rst', 'asciidoc', 'tex', 'help']

def Enter(): string
    if !pumvisible()
        return NewLine()
    endif
    const info = complete_info(['selected', 'items'])
    if info.selected >= 0
        return "\<C-y>"
    endif
    # Nothing is selected: the first item is not what is meant, or the key was faster than the focus (then
    # <C-n> selects the first item and <C-y> accepts it).
    return completion.FirstIsMeant(info.items) ? "\<C-n>\<C-y>" : "\<C-e>" .. NewLine()
enddef

# lexima maps <CR> with the first insert: this mapping has to come after it
def MapEnter(_: number)
    inoremap <expr> <silent> <CR> <SID>Enter()
enddef
autocmd InsertEnter * ++once timer_start(0, MapEnter)

# <C-n> alone would take the first item: <C-p> goes back to what was typed and leaves the menu open
inoremap <expr> <C-Space> pumvisible() ? '' : "\<C-n>\<C-p>"
# what the terminal sends for Ctrl+Space
inoremap <expr> <C-@> pumvisible() ? '' : "\<C-n>\<C-p>"

# --- keys in a buffer with a language server (LazyVim's LSP keys) -------------------------------------------
def OnAttach()
    # the server is the first source of the menu; its first item is in focus and <CR> takes it (see Enter)
    &l:complete = completion.Sources(true)
    b:completion_accept_first = prose_filetypes->index(&filetype) < 0
    completion.Watch()
    inoremap <buffer> <silent> <C-k> <Cmd>LspShowSignature<CR>

    const Map = (modes: string, lhs: string, rhs: any, desc: string) => keys.Map(modes, lhs, rhs, desc, {buffer: true})
    Map('n', 'gd', '<Cmd>LspGotoDefinition<CR>', 'Goto Definition')
    Map('n', 'gD', '<Cmd>LspGotoDeclaration<CR>', 'Goto Declaration')
    Map('n', 'gr', '<Cmd>LspPeekReferences<CR>', 'References')
    Map('n', 'gI', '<Cmd>LspGotoImpl<CR>', 'Goto Implementation')
    Map('n', 'gy', '<Cmd>LspGotoTypeDef<CR>', 'Goto Type Definition')
    Map('n', 'gK', '<Cmd>LspShowSignature<CR>', 'Signature Help')
    Map('n', 'gai', '<Cmd>LspIncomingCalls<CR>', 'Incoming Calls')
    Map('n', 'gao', '<Cmd>LspOutgoingCalls<CR>', 'Outgoing Calls')
    Map('n', ']d', '<Cmd>LspDiag nextWrap<CR>', 'Next Diagnostic')
    Map('n', '[d', '<Cmd>LspDiag prevWrap<CR>', 'Prev Diagnostic')

    # the symbol under the cursor is marked while the cursor rests on it
    augroup LspReferences
        autocmd! * <buffer>
        autocmd CursorHold <buffer> langserver.HighlightReferences()
        autocmd CursorMoved,InsertEnter <buffer> langserver.ClearReferences()
    augroup END
enddef

# <leader> keys are global, so that which-key lists them; without a server they say so.
keys.Map('n', '<leader>k', () => langserver.Run('LspHover'), 'Hover')
keys.Map('nx', '<leader>ca', () => langserver.Run('LspCodeAction'), 'Code Action')
keys.Map('n', '<leader>cr', () => langserver.Run('LspRename'), 'Rename')
keys.Map('n', '<leader>co', () => langserver.Run('LspOrganizeImports'), 'Organize Imports')
keys.Map('n', '<leader>cd', () => langserver.Run('LspDiag current'), 'Line Diagnostics')
keys.Map('n', '<leader>cl', () => langserver.Run('LspShowAllServers'), 'Lsp Info')
keys.Map('n', '<leader>cs', () => langserver.Run('LspOutline'), 'Symbols (outline)')
keys.Map('n', '<leader>ss', () => langserver.Run('LspDocumentSymbol'), 'Goto Symbol')
keys.Map('n', '<leader>sS', () => langserver.Run('LspSymbolSearch'), 'Goto Symbol (Workspace)')
keys.Map('n', '<leader>xx', () => langserver.Run('LspDiag show'), 'Diagnostics (buffer)')
keys.Map('n', '<leader>uh', () => langserver.ToggleInlayHints(), 'Toggle Inlay Hints')
keys.Map('n', '<leader>ud', () => langserver.ToggleDiagnostics(), 'Toggle Diagnostics')

keys.Group('<leader>p', 'LSP preview', 'n')
keys.Map('n', '<leader>pd', () => langserver.Run('LspPeekDefinition'), 'Preview [d]efinition')
keys.Map('n', '<leader>pt', () => langserver.Run('LspPeekTypeDef'), 'Preview [t]ype definition')
keys.Map('n', '<leader>pi', () => langserver.Run('LspPeekImpl'), 'Preview [i]mplementation')
keys.Map('n', '<leader>pD', () => langserver.Run('LspPeekDeclaration'), 'Preview [D]eclaration')
keys.Map('n', '<leader>pr', () => langserver.Run('LspPeekReferences'), 'Preview [r]eferences')

# --- formatting ---------------------------------------------------------------------------------------------
keys.Map('nx', '<leader>cf', () => format.Buffer(), 'Format')
keys.Map('n', '<leader>uf', () => format.Toggle(), 'Toggle Auto Format (global)')
keys.Map('n', '<leader>uF', () => format.Toggle(true), 'Toggle Auto Format (buffer)')