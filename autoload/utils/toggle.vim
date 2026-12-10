vim9script
# Toggles.
#
# • Word — switch the word (or symbol) under the cursor to its counterpart: true -> false,
#   public -> protected -> private (toggle.nvim in the Neovim config, same word list)
# • Option — flip a boolean option of the window / buffer and say what it is now
# • OptionValue — switch an option between two values
# • LineNumbers — line numbers on / off, 'relativenumber' included
# • Zoom — show the current window alone in a tab of its own, and back

import autoload 'utils/notify.vim'

# Lower-case words are also matched Capitalized and in UPPER CASE.
const word_groups = [
    ['true', 'false'], ['yes', 'no'], ['on', 'off'], ['or', 'and'], ['in', 'out'], ['up', 'down'],
    ['get', 'set'], ['min', 'max'], ['asc', 'desc'], ['top', 'bottom'], ['all', 'none'], ['add', 'remove'],
    ['row', 'column'], ['prev', 'next'], ['head', 'tail'], ['push', 'pop'], ['send', 'receive'],
    ['show', 'hide'], ['open', 'close'], ['read', 'write'], ['lock', 'unlock'], ['load', 'unload'],
    ['allow', 'deny'], ['todo', 'done'], ['first', 'last'], ['inner', 'outer'], ['start', 'stop'],
    ['begin', 'end'], ['above', 'below'], ['focus', 'blur'], ['before', 'after'], ['width', 'height'],
    ['active', 'inactive'], ['source', 'target'], ['import', 'export'], ['enable', 'disable'],
    ['enabled', 'disabled'], ['encode', 'decode'], ['attach', 'detach'], ['resolve', 'reject'],
    ['encrypt', 'decrypt'], ['visible', 'hidden'], ['include', 'exclude'], ['connect', 'disconnect'],
    ['success', 'failure'], ['subscribe', 'unsubscribe'], ['serialize', 'deserialize'],
    ['horizontal', 'vertical'], ['public', 'protected', 'private'], ['left', 'center', 'right'],
    ['foo', 'bar', 'baz'],
]
const symbol_groups = [
    ['&&', '||'], ['==', '!='], ['[', ']'], ['(', ')'], ['{', '}'], ['-', '+'], ['*', '/'], ['<', '>'],
    ["'", '"'],
]

var replacements: dict<string> = {}

def Capitalize(word: string): string
    return toupper(word[0]) .. word[1 :]
enddef

def Replacements(): dict<string>
    if !empty(replacements)
        return replacements
    endif
    for group in word_groups
        for index in range(len(group))
            const from = group[index]
            const to = group[(index + 1) % len(group)]
            replacements[from] = to
            replacements[Capitalize(from)] = Capitalize(to)
            replacements[toupper(from)] = toupper(to)
        endfor
    endfor
    for group in symbol_groups
        for index in range(len(group))
            replacements[group[index]] = group[(index + 1) % len(group)]
        endfor
    endfor
    return replacements
enddef

# Replace {length} characters starting at byte column {col} (1-based) of the current line.
def ReplaceAt(col: number, old: string, new: string)
    const line = getline('.')
    setline('.', strpart(line, 0, col - 1) .. new .. strpart(line, col - 1 + len(old)))
enddef

export def Word()
    const table = Replacements()
    const view = winsaveview()
    const line = getline('.')
    const cursor = col('.')

    # the word under the cursor
    const word = expand('<cword>')
    if table->has_key(word)
        # start of the word: the last match that begins at or before the cursor
        var start = -1
        var from = 0
        while true
            const found = match(line, '\V\<' .. escape(word, '\') .. '\>', from)
            if found < 0 || found >= cursor
                break
            endif
            start = found
            from = found + 1
        endwhile
        if start >= 0 && cursor <= start + len(word)
            ReplaceAt(start + 1, word, table[word])
            winrestview(view)
            return
        endif
    endif

    # a two-character symbol that covers the cursor, then the single character under it
    for width in [2, 1]
        for offset in range(width)
            const start = cursor - 1 - offset
            if start < 0
                continue
            endif
            const symbol = strpart(line, start, width)
            if table->has_key(symbol)
                ReplaceAt(start + 1, symbol, table[symbol])
                winrestview(view)
                return
            endif
        endfor
    endfor
    notify.Info('Nothing to toggle under the cursor')
enddef

export def Option(name: string, label: string = '')
    execute $'setlocal {name}!'
    const enabled = eval($'&l:{name}')
    notify.Info($'{empty(label) ? name : label}: {enabled ? "on" : "off"}')
enddef

export def OptionValue(name: string, on: any, off: any, label: string = '')
    const current = eval($'&{name}')
    const value = current == on ? off : on
    execute $'set {name}={value}'
    notify.Info($'{empty(label) ? name : label}: {value}')
enddef

export def LineNumbers()
    if &l:number || &l:relativenumber
        w:saved_line_numbers = [&l:number, &l:relativenumber]
        setlocal nonumber norelativenumber
        notify.Info('Line numbers: off')
    else
        const saved = get(w:, 'saved_line_numbers', [true, true])
        &l:number = saved[0]
        &l:relativenumber = saved[1]
        notify.Info('Line numbers: on')
    endif
enddef

export def Zoom()
    if get(t:, 'zoomed', false)
        tabclose
        return
    endif
    if winnr('$') == 1
        notify.Info('Zoom: this is the only window')
        return
    endif
    tab split
    t:zoomed = true
enddef