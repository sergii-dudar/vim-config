vim9script
# Completion: Vim's own autocompletion ('autocomplete'). Its sources are functions, listed in 'complete' of a
# buffer (F{func}); Vim asks them as the text is typed and shows what they offer in one menu:
#
#   icon of the kind   the item   what it is (a type, a description)   the source it comes from
#
# The lines of all sources stand in one table: the names in a column, what they are in a column, the sources
# in a column (Table). The table is made anew for every text: each source answers that Vim shall ask it again
# when a character is typed or deleted, and then gives the lines for the text as it stands, from what it has
# (the last answer of the server, the snippets, the files of the directory). So the table is as wide as the
# lines that are shown, and a source gives a handful of lines, not all it has.
#
# The first item of a menu is in focus when the menu comes, where it is what is meant (FirstIsMeant): <CR>
# takes it. Vim itself shows the menu of its autocompletion with nothing selected.
#
# • Lsp — the items of the language server (through the omni function of the LSP plugin)
# • ServerItems — which of them are for the typed text
# • Watch — lets only the last answer of a server through to that function
# • Snippets — the snippets of vim-vsnip whose name begins with what is typed
# • Path — the files of the directory that is being typed
# • Buffer — the words of the buffers on screen
# • Sources — the value of 'complete' for a buffer        • Setup — the options, once
# • IsWord — an item is a word of a buffer                 • Shorten — a name as the menu shows it
# • FirstIsMeant — the first item of a menu is the one <CR> takes
# • Claim / Claimed — a source that takes the place alone
# For a source of another module (MapStruct paths):
# • Begin — the source is asked for its column             • Decorate — the icon and the description of an item
# • Table — the items of the source as lines of the menu
#
# A source is called twice (:help complete-functions): for the column where the text to complete begins, then
# for the items. In the second call the typed text can be gone from the line (it is in Vim 9.1), and when Vim
# asks again it hands over the text of its first call: everything a source needs of the line it notes in the
# first call.

# the names of the sources, as the menu shows them
const source_lsp = 'LSP'
const source_snippet = 'Snippet'
const source_path = 'Path'
const source_buffer = 'Buffer'
# words of the buffers are offered from this many typed characters on; this many lines around the cursor of
# each window are read for them
const buffer_min_chars = 3
const buffer_lines = 2000
const buffer_max_items = 8
const path_max_items = 40
# of the items of a server, the first ones for the typed text: the rest comes as the text grows
const lsp_max_items = 200
# The widest name and the widest description of the menu, in cells: what is longer is cut. With the icon and
# the longest name of a source the menu is then at most 'pummaxwidth' wide (Setup).
const name_max = 40
const detail_max = 32
const cut_sign = '…'

# The icon (Nerd Font) and the highlight of each kind of item: the icons of lspkind.nvim, which the menu of
# the Neovim config shows.
const kinds = {
    Text: ['󰉿', 'String'],
    Method: ['󰆧', 'Function'],
    Function: ['󰊕', 'Function'],
    Constructor: ['', 'Special'],
    Field: ['󰜢', 'Identifier'],
    Variable: ['󰀫', 'Identifier'],
    Class: ['󰠱', 'Type'],
    Interface: ['', 'Type'],
    Module: ['', 'Include'],
    Property: ['󰜢', 'Identifier'],
    Unit: ['󰑭', 'Number'],
    Value: ['󰎠', 'Number'],
    Enum: ['', 'Type'],
    Keyword: ['󰌋', 'Keyword'],
    Snippet: ['', 'Special'],
    Color: ['󰏘', 'Special'],
    File: ['󰈙', 'Directory'],
    Reference: ['󰈇', 'Special'],
    Folder: ['󰉋', 'Directory'],
    EnumMember: ['', 'Constant'],
    Constant: ['󰏿', 'Constant'],
    Struct: ['󰙅', 'Type'],
    Event: ['', 'Special'],
    Operator: ['󰆕', 'Operator'],
    TypeParameter: ['󰠱', 'Type'],
}
# the kinds of the language server protocol, by their number
const lsp_kinds = ['', 'Text', 'Method', 'Function', 'Constructor', 'Field', 'Variable', 'Class', 'Interface', 'Module', 'Property',
    'Unit', 'Value', 'Enum', 'Keyword', 'Snippet', 'Color', 'File', 'Reference', 'Folder', 'EnumMember', 'Constant', 'Struct', 'Event',
    'Operator', 'TypeParameter']

# An item gets the icon of its {kind} (a name of `kinds`) and its description {detail}: what it is. Table
# makes the line of the menu of it.
export def Decorate(item: dict<any>, kind: string, detail: string): dict<any>
    const [icon, highlight] = get(kinds, kind, kinds.Text)
    item.kind = icon
    item.kind_hlgroup = highlight
    item.menu = detail->tr("\t", ' ')
    return item
enddef

# --- the menu as a table ----------------------------------------------------------------------------------------
# Vim lines up the icons and the names. What follows a name is one text to Vim: the description and the name
# of the source. For the sources to stand in a column too, every description of a menu is filled up to the
# same width.

# the width of the descriptions in the menu that is being put together
var detail_width = 0
# where the sources are asked for that menu (buffer, line, column, text of the line), and whether its width
# is set
var table_place: list<any> = []
var table_set = false

# Vim asks a source again while its menu is open: a character was typed or deleted.
def Again(): bool
    return !empty(complete_info(['mode']).mode)
enddef

# For a source that is asked for its column. A menu is put together for every text anew, the sources are
# asked one after the other: the first call for a text begins a table. The menu that comes of it gets its
# first item in focus (OnMenuChanged).
export def Begin()
    focus_wanted = true
    const place = [bufnr(), line('.'), col('.'), getline('.')]
    if place != table_place || !Again()
        table_place = place
        table_set = false
    endif
enddef

# {text} in at most {width} cells of the screen
def Fit(text: string, width: number): string
    if strdisplaywidth(text) <= width
        return text
    endif
    var cut = strcharpart(text, 0, width - 1)
    while strdisplaywidth(cut) >= width
        cut = strcharpart(cut, 0, strchars(cut) - 1)
    endwhile
    return cut .. cut_sign
enddef

# A name as the menu shows it: a long one is cut.
export def Shorten(name: string): string
    return Fit(name, name_max)
enddef

def Line(item: dict<any>, source: string, width: number): dict<any>
    var line = copy(item)
    const name: string = get(item, 'abbr', item.word)
    if strdisplaywidth(name) > name_max
        line.abbr = Shorten(name)
    endif
    if width == 0
        line.menu = source
    else
        const detail = Fit(item.menu, width)
        line.menu = detail .. repeat(' ', width - strdisplaywidth(detail) + 2) .. source
    endif
    return line
enddef

# The {items} of one source (each went through Decorate) as lines of the menu; {source}: its name.
#
# The first source that has lines for a menu sets the width of the descriptions: that of its widest one. The
# sources after it keep to that width (their lines come into the same menu). This holds as long as every
# source of a menu is asked again for every text: a line that stayed from an earlier text would keep the
# width of then.
export def Table(items: list<dict<any>>, source: string): list<dict<any>>
    if empty(items)
        return items
    endif
    if !table_set
        table_set = true
        detail_width = min([detail_max, items->mapnew((_, item) => strdisplaywidth(item.menu))->max()])
    endif
    const width = detail_width
    return items->mapnew((_, item) => Line(item, source, width))
enddef

# --- the first item in focus ------------------------------------------------------------------------------------
# Vim shows the menu of its autocompletion with no item selected, and has no option for another way that
# leaves the typed text alone. So the first item is selected here, every time a menu is put together: a key is
# fed that does what <Down> does in a menu, which selects an item without putting it into the text (<C-n>
# puts it there). What is typed stays as it was typed, the next character narrows the menu as before, and
# <CR> takes the item that is seen in focus.

# the sources were asked: the menu that comes of it is to get its focus
var focus_wanted = false

# The first of {items} (the items of the menu) is what is meant: <CR> takes it, and it is in focus. That is so
# in code (a buffer with a language server: b:completion_accept_first, plugins/lsp.vim), unless the item is
# only a word of a buffer, a guess, or exactly what is typed already (a keyword such as `end`, or the menu that
# came back after an item was accepted): there is nothing to accept then, and the key is a line break.
# Accepting adds something where the menu shows more than the word (the brackets of a call), and always for a
# snippet: its name is typed, its text comes.
export def FirstIsMeant(items: list<dict<any>>): bool
    if !get(b:, 'completion_accept_first', false) || empty(items) || IsWord(items[0])
        return false
    endif
    const first = items[0]
    const typed = matchstr(strpart(getline('.'), 0, col('.') - 1), '[[:alnum:]_@-]*$')
    const shown: string = empty(get(first, 'abbr', '')) ? first.word : first.abbr
    return first.word !=# typed || shown !=# Shorten(typed) || get(first, 'kind', '') ==# kinds.Snippet[0]
enddef

# For CompleteChanged: a menu was put together, or its selection moved. A menu of the sources of this module
# that has nothing selected gets its first item in focus. Once per menu: a selection the user takes away with
# <Up> stays away.
def OnMenuChanged()
    if !focus_wanted
        return
    endif
    const info = complete_info(['mode', 'pum_visible', 'selected'])
    if !info.pum_visible || info.selected >= 0 || info.mode !=# 'keyword'
        return
    endif
    focus_wanted = false
    if FirstIsMeant(complete_info(['items']).items)
        feedkeys("\<Plug>(completion-focus)")
    endif
enddef

# What the fed key does when its turn comes: nothing when the menu is gone or has a selection by now, else
# what <Down> does. The event of a changed menu is held back for that moment: on it the LSP plugin would ask
# the server for the documentation of the first item at every typed character and show it next to the menu.
# It still does when the selection is moved by hand.
def FocusKeys(): string
    const info = complete_info(['pum_visible', 'selected'])
    if !info.pum_visible || info.selected >= 0
        return ''
    endif
    return "\<Cmd>set eventignore+=CompleteChanged\<CR>\<Down>\<Cmd>set eventignore-=CompleteChanged\<CR>"
enddef

# --- a source that takes the place alone ------------------------------------------------------------------------
# Where a source knows exactly what can stand (the members of a mapping path), the words of the buffer and
# the items of the server are noise. Such a source stands first in 'complete' and claims the place when it is
# asked for its column; the sources after it are asked for the same text and stay out.

var claim: list<number> = []

def Place(): list<number>
    return [bufnr(), b:changedtick, line('.'), col('.')]
enddef

export def Claim()
    claim = Place()
enddef

export def Claimed(): bool
    return claim == Place()
enddef

# --- the language server ----------------------------------------------------------------------------------------

# Every typed character asks the server anew, and the menu waits for the answer to what was asked last. The
# omni function of the LSP plugin takes the first answer that arrives, which can be the one to an earlier
# request: the menu then shows the items of an older text, and jdtls refuses to say more about them ("Invalid
# completion proposal": it only knows the items of its last answer). So only the answer to the last request is
# let through to the plugin, and a request that is no longer waited for is cancelled.

# {Reply}: the callback of the plugin for the answer: the server, the result, an error.
def PassLatest(asked: number, Reply: func, server: dict<any>, result: any, error: any)
    if asked == server.completionAsked
        # answered: the next request has nothing to cancel
        server.completionRequest = 0
        Reply(server, result, error)
    endif
enddef

def OnlyLatest(Original: func, server: dict<any>, method: string, params: any, Reply: func): number
    if method !=# 'textDocument/completion'
        return Original(method, params, Reply)
    endif
    if server.completionRequest > 0
        server.sendNotification('$/cancelRequest', {id: server.completionRequest})
    endif
    server.completionAsked += 1
    const asked: number = server.completionAsked
    server.completionRequest = Original(method, params, (answering, result, error) => PassLatest(asked, Reply, answering, result, error))
    return server.completionRequest
enddef

# For LspAttached: the server that completes in the current buffer is watched, once.
export def Watch()
    var server = lsp#buffer#CurbufGetServer('completion')
    if empty(server) || server->has_key('completionAsked')
        return
    endif
    server.completionAsked = 0
    server.completionRequest = 0
    server.rpc_a = function(OnlyLatest, [server.rpc_a, server])
enddef

# what is typed of the word that is completed
var lsp_typed = ''
# where the server was asked last: the buffer, the line, the column the word begins at, the text before it
var lsp_place: list<any> = []
# What the server sent for a word, when that is all it has for it: {place, typed, items}. The lines of the menu
# are then made of this for every text the word grows into, and the server is not asked again.
var lsp_answer: dict<any> = {}
# the lines are made of that answer this time
var lsp_reused = false

# The items of a server for the menu, the ones for {typed} (what stands before the cursor of the word that is
# completed), at most {limit} of them.
#
# An item is for the typed text when its word begins with it, any case. The word is what Vim inserts and
# narrows the menu by; a server can mean a longer text, which its edit puts in when the item is accepted (the
# snippet engine does that). Two things are put right for it here:
# - a key that is typed as a path (spring.application.name in YAML, where the edit is the nested key): the
#   word of such an item is the first line of the edit, so the item is taken by its label, and the label is
#   made its word;
# - the text of an edit that came apart from its range (textEditText of LSP 3.17; jdtls sends a call with its
#   brackets and arguments that way): the LSP plugin joins the range with the bare name instead.
export def ServerItems(items: list<dict<any>>, typed: string, limit: number = 0): list<dict<any>>
    const prefix = tolower(typed)
    var offered: list<dict<any>> = []
    for item in items
        const data: any = get(item, 'user_data', {})
        const from_server = type(data) == v:t_dict
        if stridx(tolower(item.word), prefix) != 0
            const label: string = from_server ? get(data, 'label', '') : ''
            if label !~# '^[A-Za-z0-9_.$-]\+$' || stridx(tolower(label), prefix) != 0 || type(get(data, 'textEdit', 0)) != v:t_dict
                continue
            endif
            item.word = label
        endif
        if from_server && data->has_key('textEditText') && type(get(data, 'textEdit', 0)) == v:t_dict
            data.textEdit.newText = data.textEditText
        endif
        offered->add(Decorate(item, from_server ? get(lsp_kinds, get(data, 'kind', 1), 'Text') : 'Text', get(item, 'menu', '')))
        if limit > 0 && len(offered) >= limit
            break
        endif
    endfor
    return offered
enddef

# The last answer of the server is all it has for the word at the cursor: the word still begins where it did,
# after the same text, and with what the server was asked for.
def AnswerHolds(): bool
    if empty(lsp_answer)
        return false
    endif
    const [buf, lnum, column, before] = lsp_answer.place
    if buf != bufnr() || lnum != line('.') || col('.') - 1 < column
        return false
    endif
    const text = getline('.')
    const typed = strpart(text, column, col('.') - 1 - column)
    return strpart(text, 0, column) ==# before && typed =~# '^\k*$' && stridx(typed, lsp_answer.typed) == 0
enddef

export def Lsp(findstart: number, base: string): any
    if !exists('*g:LspOmniFunc')
        return findstart == 1 ? -2 : v:none
    endif
    if findstart == 1
        Begin()
        if Claimed()
            return -2
        endif
        lsp_reused = Again() && AnswerHolds()
        if lsp_reused
            const begins: number = lsp_answer.place[2]
            lsp_typed = strpart(getline('.'), begins, col('.') - 1 - begins)
            return begins
        endif
        lsp_answer = {}
        # asks the server, and says where the word begins
        const column: any = g:LspOmniFunc(1, '')
        if type(column) == v:t_number && column >= 0
            lsp_typed = strpart(getline('.'), column, col('.') - 1 - column)
            lsp_place = [bufnr(), line('.'), column, strpart(getline('.'), 0, column)]
            # the items are chosen here (ServerItems), not by the plugin: it would go by their word alone
            var asked_server = lsp#buffer#CurbufGetServer('completion')
            asked_server.omniCompleteKeyword = ''
        endif
        return column
    endif
    if lsp_reused
        return {words: Table(ServerItems(lsp_answer.items, lsp_typed, lsp_max_items), source_lsp), refresh: 'always'}
    endif
    # waits for the answer of the server, and gives up when a key is typed meanwhile
    const result: any = g:LspOmniFunc(0, base)
    if type(result) != v:t_list
        return result
    endif
    # A server that has more than it sent is asked again as the text grows; the answer of one that sent
    # everything is kept for that.
    const server = lsp#buffer#CurbufGetServer('completion')
    if !get(server, 'completeItemsIsIncomplete', false)
        lsp_answer = {place: lsp_place, typed: lsp_typed, items: result}
    endif
    return {words: Table(ServerItems(result, lsp_typed, lsp_max_items), source_lsp), refresh: 'always'}
enddef

# --- snippets ---------------------------------------------------------------------------------------------------

# what is typed of the name of a snippet, and the snippets of the buffer (noted while a word is typed)
var snippet_typed = ''
var snippet_items: list<dict<any>> = []

export def Snippets(findstart: number, base: string): any
    if findstart == 1
        Begin()
        if Claimed()
            return -2
        endif
        if !Again()
            snippet_items = []
        endif
        # the name of a snippet can begin with a sign: "@mapping"
        const before = strpart(getline('.'), 0, col('.') - 1)
        snippet_typed = matchstr(before, '[[:alnum:]_@-]\+$')
        return empty(snippet_typed) ? -2 : len(before) - len(snippet_typed)
    endif
    # vim-vsnip is loaded with the first insert (plugins/lsp.vim)
    if !exists('*vsnip#get_complete_items') || empty(snippet_typed)
        return v:none
    endif
    if empty(snippet_items)
        snippet_items = vsnip#get_complete_items(bufnr())
    endif
    const prefix = tolower(snippet_typed)
    var items: list<dict<any>> = []
    for item in snippet_items
        # by the beginning of the name, any case: the first item is the one that is meant
        if stridx(tolower(item.word), prefix) == 0
            item.icase = 1
            items->add(Decorate(item, 'Snippet', get(item, 'menu', '')->substitute('^\[v\]\s*', '', '')))
        endif
    endfor
    return {words: Table(items, source_snippet), refresh: 'always'}
enddef

# --- files ------------------------------------------------------------------------------------------------------

# what is typed of the path, and the directory that was read for it: {dir, names, kinds}
var path_typed = ''
var path_listing: dict<any> = {}

# The path that ends at the cursor: it begins with ./ ../ ~/ or /, or with the name of a directory. Not a
# comment (//), not the end of a tag (</), not a division.
def PathBefore(before: string): string
    const typed = matchstr(before, '\%(^\|[^A-Za-z0-9_.~/<-]\)\zs\%(\~\|\.\.\=\|[A-Za-z0-9_.-]\+\)\=\%(/[A-Za-z0-9_.@-]*\)\+$')
    return typed =~# '//' ? '' : typed
enddef

# The kind of the file {name} of the directory that was read.
def PathKind(name: string): string
    var kinds_read: dict<string> = path_listing.kinds
    if !kinds_read->has_key(name)
        kinds_read[name] = isdirectory(path_listing.dir .. '/' .. name) ? 'Folder' : 'File'
    endif
    return kinds_read[name]
enddef

export def Path(findstart: number, base: string): any
    if findstart == 1
        Begin()
        if Claimed()
            return -2
        endif
        if !Again()
            path_listing = {}
        endif
        const before = strpart(getline('.'), 0, col('.') - 1)
        path_typed = PathBefore(before)
        if empty(path_typed)
            return -2
        endif
        # only the last part of the path is replaced
        return len(before) - len(matchstr(path_typed, '[^/]*$'))
    endif
    if empty(path_typed)
        return v:none
    endif
    const head = matchstr(path_typed, '^.*/')
    # a relative path counts from the directory of the file
    const dir = head =~# '^[/~]' ? expand(head) : simplify(expand('%:p:h') .. '/' .. head)
    if get(path_listing, 'dir', '') !=# dir
        path_listing = {dir: dir, names: isdirectory(dir) ? readdir(dir)->sort() : [], kinds: {}}
    endif
    const prefix = tolower(matchstr(path_typed, '[^/]*$'))
    var items: list<dict<any>> = []
    for name in path_listing.names
        if stridx(tolower(name), prefix) == 0
            items->add(Decorate({word: name, icase: 1}, PathKind(name), ''))
            if len(items) >= path_max_items
                break
            endif
        endif
    endfor
    return {words: Table(items, source_path), refresh: 'always'}
enddef

# --- words of the buffers on screen -----------------------------------------------------------------------------

# what was typed of the word when the source was asked for its column
var word_typed = ''

# The words of the windows that begin with {typed}, the nearest lines of each window only.
def Words(typed: string): list<dict<any>>
    # as 'smartcase': a capital in what is typed makes the case count
    const pattern = (typed =~# '\u' ? '\C' : '\c') .. '\<' .. escape(typed, '\.*^$~[]') .. '\k\+'
    var seen: dict<bool> = {}
    var items: list<dict<any>> = []
    for window in range(1, winnr('$'))
        const buf = winbufnr(window)
        const last = getbufinfo(buf)[0].linecount
        const first = max([line('.', win_getid(window)) - buffer_lines / 2, 1])
        for found in matchbufline(buf, pattern, first, min([first + buffer_lines, last]))
            if !seen->has_key(found.text)
                seen[found.text] = true
                items->add(Decorate({word: found.text, icase: 1}, 'Text', ''))
                if len(items) >= buffer_max_items
                    return Table(items, source_buffer)
                endif
            endif
        endfor
    endfor
    return Table(items, source_buffer)
enddef

export def Buffer(findstart: number, base: string): any
    if findstart == 1
        Begin()
        if Claimed()
            return -2
        endif
        const before = strpart(getline('.'), 0, col('.') - 1)
        word_typed = matchstr(before, '\k\+$')
        return empty(word_typed) ? -2 : len(before) - len(word_typed)
    endif
    # The few words for one letter are not the ones for three, and below three letters there are none. What
    # stands there now is the text that was noted with the column.
    return {words: len(word_typed) < buffer_min_chars ? [] : Words(word_typed), refresh: 'always'}
enddef

# An item of the menu that is a mere word of a buffer: a guess, not something the code calls for.
export def IsWord(item: dict<any>): bool
    return trim(get(item, 'menu', '')) ==# source_buffer
enddef

# --- the options ------------------------------------------------------------------------------------------------

# 'complete' of a buffer: {first}, the sources of a module that come before the others (F{func} values); the
# language server when the buffer has one; snippets, files, the words of the buffers.
export def Sources(with_server: bool, first: list<string> = []): string
    return (first + (with_server ? ['Futils#completion#Lsp'] : [])
        + ['Futils#completion#Snippets', 'Futils#completion#Path', 'Futils#completion#Buffer'])->join(',')
enddef

export def Setup()
    set autocomplete
    # Vim selects no item while the menu comes by itself, and leaves no choice there: the first item gets its
    # focus by a key (OnMenuChanged). The documentation of an item is shown next to the menu once the server
    # has sent it.
    set completeopt=menuone,popuphidden
    set completepopup=width:80,highlight:Pmenu,align:item,border:off
    # the icon first, as in the menu of blink.cmp
    set completeitemalign=kind,abbr,menu
    # room for the widest line of the table: icon, name_max, detail_max, the longest name of a source
    set pummaxwidth=90
    &complete = Sources(false)
    # The key that puts the first item in focus (OnMenuChanged feeds it). It can arrive when insert mode was
    # left already: in every other mode it is nothing.
    noremap <Plug>(completion-focus) <Nop>
    noremap! <Plug>(completion-focus) <Nop>
    tnoremap <Plug>(completion-focus) <Nop>
    inoremap <expr> <Plug>(completion-focus) <SID>FocusKeys()
    augroup CompletionSetup
        autocmd!
        autocmd CompleteChanged * OnMenuChanged()
        # should the event ever stay held back (FocusKeys)
        autocmd InsertLeave * set eventignore-=CompleteChanged
        # A prompt (the console of the debugger) has a completion of its own on <C-x><C-o>: no menu comes by
        # itself there, as blink.cmp is off in prompts in the Neovim config. Without sources rather than
        # without 'autocomplete': that option is global in Vim 9.1.
        autocmd InsertEnter * if &buftype ==# 'prompt' | setlocal complete= | endif
    augroup END
enddef