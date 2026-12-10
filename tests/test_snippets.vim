vim9script
# snippets/java.json and autoload/modules/java/snippets.vim: the snippet file is sound, the imports of a snippet
# are found by its text, import lines land in the right place, and they wait until the snippet is done.

import autoload 'modules/java/snippets.vim'
import autoload 'utils/completion.vim'

def TestFile()
    const file = g:vim_config_dir .. '/snippets/java.json'
    const all: dict<any> = json_decode(readfile(file)->join("\n"))
    g:Check('the file has the snippets', len(all) >= 40)
    var broken: list<string> = []
    for [name, snippet] in items(all)
        if type(get(snippet, 'prefix', 0)) != v:t_string || type(get(snippet, 'body', 0)) != v:t_list || empty(snippet.body)
            broken->add(name)
        endif
        for class_name in get(snippet, 'imports', [])
            if class_name !~# '^\l[a-z0-9_.]*\.\u\w*$'
                broken->add($'{name}: {class_name}')
            endif
        endfor
    endfor
    g:Equal('every snippet has a prefix, a body and sound imports', [], broken)
    const prefixes = all->values()->mapnew((_, snippet) => snippet.prefix)
    g:Equal('one name per snippet: the completion popup shows a name once', len(prefixes), len(prefixes->copy()->sort()->uniq()))
    g:Equal('imports by the text of a snippet', ['org.mapstruct.Mapping'], snippets.ImportsOf('@Mapping(target = "$1", ignore = true)'))
    g:Equal('several lines', ['lombok.Builder', 'lombok.Value'], snippets.ImportsOf("@Value\n@Builder"))
    g:Equal('any other text', [], snippets.ImportsOf('String'))
    g:Check('vsnip is told where the file is', g:vsnip_snippet_dirs->index(g:vim_config_dir .. '/snippets') >= 0)
enddef

def Buffer(lines: list<string>)
    enew!
    setline(1, lines)
enddef

def TestAddImports()
    Buffer(['package a;', '', 'import java.util.List;', 'import java.util.Map;', '', 'class X {', '}'])
    g:Equal('two new imports', 2, snippets.AddImports(['lombok.Value', 'java.util.List', 'lombok.Builder']))
    g:Equal('after the last import, what is there is left out',
        ['package a;', '', 'import java.util.List;', 'import java.util.Map;', 'import lombok.Value;', 'import lombok.Builder;', '', 'class X {', '}'],
        getline(1, '$'))
    g:Equal('nothing to add the second time', 0, snippets.AddImports(['lombok.Value']))

    Buffer(['package a;', '', 'class X {', '}'])
    snippets.AddImports(['lombok.Value'])
    g:Equal('no imports yet: after the package line', ['package a;', '', 'import lombok.Value;', '', 'class X {', '}'], getline(1, '$'))

    Buffer(['package a;', 'class X {', '}'])
    snippets.AddImports(['lombok.Value'])
    g:Equal('no empty line after the package line', ['package a;', '', 'import lombok.Value;', '', 'class X {', '}'], getline(1, '$'))

    Buffer(['class X {', '}'])
    snippets.AddImports(['lombok.Value'])
    g:Equal('no package line', ['import lombok.Value;', '', 'class X {', '}'], getline(1, '$'))

    Buffer(['package a;', '', 'import lombok.*;', '', 'class X {', '}'])
    g:Equal('the whole package is imported already', 0, snippets.AddImports(['lombok.Value']))

    Buffer(['package a;', '', 'import static org.junit.jupiter.api.Assertions.assertEquals;', '', 'class X {', '}'])
    snippets.AddImports(['lombok.Value'])
    g:Equal('a static import is an import line too', 'import lombok.Value;', getline(4))
    enew!
enddef

def TestWhen()
    edit Mapper.java
    setline(1, ['package a;', '', 'interface Mapper {', '    @Mapping(target = "", ignore = true)', '}'])
    # what the snippet source of the completion menu leaves in v:completed_item: the item of vim-vsnip, its
    # body as JSON text
    const item = {word: '@mapping', user_data: json_encode({vsnip: {snippet: ['@Mapping(target = "$1", ignore = true)']}})}
    snippets.OnCompleteDone(item)
    g:Equal('not at once', 5, line('$'))
    sleep 120m
    g:Equal('shortly after, when no snippet is being filled in', 'import org.mapstruct.Mapping;', getline(3))
    g:Equal('with its empty lines', ['package a;', '', 'import org.mapstruct.Mapping;', '', 'interface Mapper {'], getline(1, 5))

    # a snippet the language server sent has its text in an edit; the same import again
    snippets.OnCompleteDone({word: 'x', user_data: {label: '@mapping', textEdit: {newText: '@Mapping(target = "$1", ignore = true)'}}})
    snippets.Flush(true)
    g:Equal('an import that is there is not added again', 7, line('$'))

    # other completions are none of its business
    snippets.OnCompleteDone({word: 'x'})
    snippets.OnCompleteDone({word: 'x', user_data: 'plain text'})
    snippets.OnCompleteDone({word: 'x', user_data: {textEdit: {newText: 'String'}}})
    snippets.Flush(true)
    g:Equal('other completions add nothing', 7, line('$'))

    # before the file is written, whatever the state of the snippet
    snippets.OnCompleteDone({word: '@val', user_data: {textEdit: {newText: "@Value\n@Builder"}}})
    doautocmd <nomodeline> BufWritePre
    g:Equal('before the file is written', ['import org.mapstruct.Mapping;', 'import lombok.Builder;', 'import lombok.Value;'], getline(3, 5))
    g:Equal('one listener for the end of a snippet, however many snippets were expanded', 1,
        len(autocmd_get({group: 'JavaSnippetImports', event: 'User'})))

    g:Equal('the type of the variable that is assigned', 'Order', snippets.BuilderTypeOf('        Order order = '))
    g:Equal('with the name of the snippet still there', 'OrderDto', snippets.BuilderTypeOf('final OrderDto dto = buildsn'))
    g:Equal('no assignment: nothing', '', snippets.BuilderTypeOf('return '))
    g:Equal('a variable without a type before it: nothing', '', snippets.BuilderTypeOf('order = '))
    enew!
enddef

# The names the snippet source of the completion menu (autoload/utils/completion.vim) offers when {typed}
# stands before the cursor: asked in insert mode, first for the column, then for the items.
def PopupNames(typed: string): list<string>
    return PopupItems(typed)->mapnew((_, item) => item.word)
enddef

def PopupItems(typed: string): list<dict<any>>
    setline(1, typed)
    g:test_start = -9
    # the expression of <C-r>= is legacy script
    execute "normal! 1GA\<C-r>=execute('let g:test_start = utils#completion#Snippets(1, \"\")')\<CR>\<Esc>"
    const start: number = g:test_start
    if start < 0
        return []
    endif
    # the source answers with its lines, and that it wants to be asked again as the text grows
    const answer: any = completion.Snippets(0, strpart(typed, start))
    const items: any = type(answer) == v:t_dict ? answer.words : answer
    return type(items) == v:t_list ? items : []
enddef

def TestPopup()
    # the snippet plugins come with the first insert
    doautocmd <nomodeline> InsertEnter
    g:Check('vim-vsnip is loaded', exists('g:loaded_vsnip'))
    edit Names.java
    g:Equal('only the snippets whose name starts with what is typed', ['@mapping-ignore'], PopupNames('    @mapping-i'))
    g:Equal('a family of names', ['@mapper', '@mapping', '@mapping-expression', '@mapping-ignore'], PopupNames('    @map')->sort())
    g:Check('a name of letters, after other text', PopupNames('    foo(mainc')->index('mainc') >= 0)
    g:Check('not a snippet that only has the letters', PopupNames('    @mapping-i')->index('@component-configuration') < 0)
    g:Equal('nothing typed: no snippets', [], PopupNames('    foo( '))
    g:Equal('any case', ['assertEq'], PopupNames('asserteq'))
    const item = PopupItems('    @mapping-i')[0]
    g:Equal('the line of the menu: what the snippet is, and that it is one', 'Mapping ignore  Snippet', item.menu->substitute('^.\{-}\zeMapping', '', ''))
    g:Check('with the icon of snippets', strchars(item.kind) == 1 && item.kind_hlgroup ==# 'Special')
    g:Check('and its body for the snippet engine, which expands it when the item is accepted', json_decode(item.user_data).vsnip.snippet->join() =~# '@Mapping(target')
    set nomodified
    enew!
enddef

def Test()
    TestFile()
    TestAddImports()
    TestWhen()
    TestPopup()
enddef

g:RunTest(Test)