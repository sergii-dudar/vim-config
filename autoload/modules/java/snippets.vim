vim9script
# The Java snippets of this config (snippets/java.json: the LuaSnip snippets of the Neovim config in the format
# vim-vsnip reads) and the one thing a snippet file cannot say: the imports a snippet needs. They are listed in
# the file under the extra key "imports", which vim-vsnip ignores.
#
# • OnCompleteDone — a completion ended: when it was one of these snippets, its imports are noted for the buffer
# • Note — the same for a snippet that is expanded by its name and <Tab>: its text is given
# • Flush — add the noted imports of the current buffer, now or once the snippet is filled in
# • AddImports — add import lines for the classes that are not imported yet
# • AddImportLines — the same for lines that are given whole ("import static a.B.c;")
# • BuilderType / BuilderTypeOf — the type in "Type name = " before the cursor (JAVA_BUILDER_TYPE of `buildsnip`)
# • RegisterVariables — make that variable known to vim-vsnip
#
# The imports are not added at once: vim-vsnip ends a snippet when text changes outside of it, and <Tab> would
# stop finding its fields. They come when the last field is reached, when insert mode is left, and in any case
# before the file is written.
#
# The completion popup shows one entry per snippet name, so a snippet with variants has one name per variant:
# @mapping, @mapping-ignore, @mapping-expression.

const snippets_file = g:vim_config_dir .. '/snippets/java.json'

# text of a snippet -> the classes it needs; read from the file on first use
var imports_by_body: dict<list<string>> = {}
var loaded = false
# buffer number -> classes still to import
var pending: dict<list<string>> = {}

def Load()
    if loaded
        return
    endif
    loaded = true
    if !filereadable(snippets_file)
        return
    endif
    const snippets: dict<any> = json_decode(readfile(snippets_file)->join("\n"))
    for snippet in snippets->values()
        if snippet->has_key('imports')
            const body: any = snippet.body
            imports_by_body[type(body) == v:t_list ? body->join("\n") : body] = snippet.imports
        endif
    endfor
enddef

# The classes the snippet with this text needs ([] for any other text).
export def ImportsOf(body: string): list<string>
    Load()
    return get(imports_by_body, body, [])
enddef

# --- adding import lines ----------------------------------------------------------------------------------------

# Into the current buffer: after the last import, else after the package line, else at the top. A class that
# is imported already, by name or with its whole package, is left out. Returns the number of lines added.
export def AddImports(classes: list<string>): number
    const lines = getline(1, '$')
    var missing: list<string> = []
    for class_name in classes
        const package_name = class_name->substitute('\.[^.]*$', '', '')
        if lines->index($'import {package_name}.*;') < 0
            missing->add($'import {class_name};')
        endif
    endfor
    return AddImportLines(missing)
enddef

# {import_lines}: whole lines. A line that is in the buffer already is left out; the place is the same.
export def AddImportLines(import_lines: list<string>): number
    const lines = getline(1, '$')
    var block: list<string> = []
    for line in import_lines
        if lines->index(line) < 0 && block->index(line) < 0
            block->add(line)
        endif
    endfor
    if empty(block)
        return 0
    endif
    const added = len(block)
    var after = 0
    for lnum in range(len(lines), 1, -1)
        if lines[lnum - 1] =~# '^import\s'
            after = lnum
            break
        endif
    endfor
    if after == 0
        after = lines->match('^package\s') + 1
        # an empty line before the imports when there is a package line, and one behind them
        if after > 0
            block = [''] + block
        endif
        if !empty(get(lines, after, ''))
            block->add('')
        endif
    endif
    append(after, block)
    return added
enddef

# --- when ---------------------------------------------------------------------------------------------------------

# A snippet is being filled in and has a field to go to.
def HasFieldsLeft(): bool
    return exists('*vsnip#jumpable') && vsnip#jumpable(1)
enddef

# Add what is noted for the current buffer. Without {force} only when no snippet would be cut short by it.
export def Flush(force: bool = false)
    const key = string(bufnr())
    if !pending->has_key(key) || (!force && HasFieldsLeft())
        return
    endif
    const classes = pending->remove(key)
    silent! autocmd! JavaSnippetImports * <buffer>
    AddImports(classes)
enddef

def FlushInNormalMode()
    if mode() ==# 'n'
        Flush(true)
    endif
enddef

# {item}: v:completed_item. user_data of a snippet of vim-vsnip is JSON text with its body ({vsnip: {snippet:
# [lines]}}); the LSP plugin keeps the completion item of the server there, a snippet of which has its text in
# textEdit.
export def OnCompleteDone(item: dict<any>)
    var data: any = get(item, 'user_data', '')
    if type(data) == v:t_string
        if data !~# '^\s*{'
            return
        endif
        try
            data = json_decode(data)
        catch
            return
        endtry
    endif
    if type(data) != v:t_dict
        return
    endif
    const own: any = get(data, 'vsnip', {})
    if type(own) == v:t_dict && own->has_key('snippet')
        const body: any = own.snippet
        Note(type(body) == v:t_list ? body->join("\n") : $'{body}')
        return
    endif
    const edit: any = get(data, 'textEdit', {})
    Note(type(edit) == v:t_dict ? get(edit, 'newText', '') : '')
enddef

# {body}: the text of the snippet that is being expanded in the current buffer.
export def Note(body: string)
    const classes = ImportsOf(body)
    if empty(classes)
        return
    endif
    const key = string(bufnr())
    pending[key] = get(pending, key, []) + classes
    augroup JavaSnippetImports
        autocmd! * <buffer>
        # this one belongs to no buffer: the line above leaves it, and every snippet would add one more
        autocmd! User vsnip#jump
        # the last field was reached
        autocmd User vsnip#jump Flush()
        # insert mode is left for good: not for a moment only, as when a field with a default text gets selected
        autocmd InsertLeave <buffer> timer_start(50, (_) => FlushInNormalMode())
        autocmd BufWritePre <buffer> Flush(true)
    augroup END
    # a snippet without fields is done as soon as it is expanded (the expansion follows this event)
    timer_start(50, (_) => Flush())
enddef

# --- the variable of `buildsnip` ----------------------------------------------------------------------------------

# "Order order = " gives "Order": `buildsnip` becomes Order.builder().….build();
export def BuilderTypeOf(text: string): string
    return matchlist(text, '\(\u\w*\)\s\+\w\+\s*=\s*\w*$')->get(1, '')
enddef

# The same for the text before the cursor.
export def BuilderType(): string
    return BuilderTypeOf(strpart(getline('.'), 0, col('.') - 1))
enddef

export def RegisterVariables()
    vsnip#variable#register('JAVA_BUILDER_TYPE', (_) => BuilderType())
enddef