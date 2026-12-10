vim9script
# Keymap helper: one call defines a mapping and its description, as `vim.keymap.set(..., { desc = ... })` does
# in Neovim. Descriptions of <leader> mappings go to g:which_key_map (normal mode) and g:which_key_map_visual,
# the dictionaries vim-which-key shows.
#
# • Map — define a mapping in one or several modes; the right-hand side is a string or a function
# • Group — name a <leader> prefix ("+git")
# • Feed — type the keys of a mapping (what vim-which-key does with the entry that was picked)
#
# In {lhs} and in a string {rhs} write `|` as <Bar>: the mapping is defined with :execute.

g:which_key_map = get(g:, 'which_key_map', {})
g:which_key_map_visual = get(g:, 'which_key_map_visual', {})

var callbacks: list<func> = []

# Run the function of a mapping (the mappings call this through <ScriptCmd>, which resolves here).
def Call(index: number)
    callbacks[index]()
enddef

# Split the keys after <leader> into single keys, named the way vim-which-key names them:
# 'gs' -> ['g', 's'], '<Tab>d' -> ['<Tab>', 'd'], '<space>' -> [' '].
def Tokens(keys: string): list<string>
    const names = {'<space>': ' ', '<bar>': '|', '<bslash>': '\', '<lt>': '<'}
    var tokens: list<string> = []
    var rest = keys
    while !empty(rest)
        const special = matchstr(rest, '^<[^<>]\+>')
        if empty(special)
            tokens->add(rest[0])
            rest = rest[1 :]
        else
            tokens->add(get(names, tolower(special), special))
            rest = rest[strcharlen(special) :]
        endif
    endwhile
    return tokens
enddef

# The dictionary of the prefix {tokens} inside {tree}, created on the way. A key that already holds the entry
# of a mapping becomes a group that keeps the description as its name.
def Node(tree: dict<any>, tokens: list<string>): dict<any>
    var node = tree
    for token in tokens
        if !node->has_key(token)
            node[token] = {name: '+prefix'}
        elseif type(node[token]) != v:t_dict
            # [what to run, description] of a mapping that is also a prefix
            node[token] = {name: node[token][1]}
        endif
        node = node[token]
    endfor
    return node
enddef

def LeaderTokens(lhs: string): list<string>
    if lhs !~? '^<leader>.'
        return []
    endif
    return Tokens(lhs[strcharlen('<leader>') :])
enddef

# Type the keys of a mapping, so that Vim runs it. In visual mode the selection is restored first: the popup
# of vim-which-key has left it.
export def Feed(visual: bool, typed: string)
    feedkeys((visual ? 'gv' : '') .. typed, 'm')
enddef

# The keys behind the notation of a left-hand side: '<leader>y<Tab>' -> ' y' followed by a tab character.
def Typed(lhs: string): string
    const notation = lhs->substitute('\c<leader>', '<Space>', 'g')->escape('\"')->substitute('<', '\\<', 'g')
    return eval($'"{notation}"')
enddef

# An entry of the vim-which-key dictionaries is [what to run, description]. vim-which-key can replay the
# right-hand side of a mapping by itself only when that is plain keys or a `:` command, not for <ScriptCmd> and
# <Cmd> mappings: every entry here types the left-hand side instead.
def Describe(modes: string, lhs: string, desc: string)
    const tokens = LeaderTokens(lhs)
    if empty(tokens) || empty(desc)
        return
    endif
    const typed = Typed(lhs)
    for [mode_chars, tree, visual] in [['n', g:which_key_map, false], ['xv', g:which_key_map_visual, true]]
        if modes =~ $'[{mode_chars}]'
            final node = Node(tree, tokens[: -2])
            const last = tokens[-1]
            if node->has_key(last) && type(node[last]) == v:t_dict
                node[last].name = desc
            else
                node[last] = [function(Feed, [visual, typed]), desc]
            endif
        endif
    endfor
enddef

# Define a mapping.
#   modes: one character per mode, e.g. 'n', 'nx', 'i', 't'
#   Rhs:   a string (keys, <Cmd>...<CR>) or a function without arguments
#   opts:  remap, expr, buffer, nowait: false by default; silent: true by default
export def Map(modes: string, lhs: string, Rhs: any, desc: string = '', opts: dict<any> = {})
    var rhs: string
    if type(Rhs) == v:t_func
        callbacks->add(Rhs)
        rhs = $'<ScriptCmd>Call({len(callbacks) - 1})<CR>'
    else
        rhs = Rhs
    endif
    const args = (get(opts, 'silent', true) ? '<silent>' : '')
        .. (get(opts, 'buffer', false) ? '<buffer>' : '')
        .. (get(opts, 'nowait', false) ? '<nowait>' : '')
        .. (get(opts, 'expr', false) ? '<expr>' : '')
    const command = get(opts, 'remap', false) ? 'map' : 'noremap'
    for mode in modes
        execute $'{mode}{command} {args} {lhs} {rhs}'
    endfor
    if !get(opts, 'buffer', false)
        Describe(modes, lhs, desc)
    endif
enddef

# Name the group of a <leader> prefix, e.g. Group('<leader>g', 'git').
export def Group(lhs: string, name: string, modes: string = 'nx')
    const tokens = LeaderTokens(lhs)
    if empty(tokens)
        return
    endif
    for [mode_chars, tree] in [['n', g:which_key_map], ['xv', g:which_key_map_visual]]
        if modes =~ $'[{mode_chars}]'
            final node = Node(tree, tokens)
            node.name = '+' .. name
        endif
    endfor
enddef