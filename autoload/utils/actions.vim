vim9script
# Callbacks of the global keymaps (lua/utils/keymap-actions.lua in the Neovim config).
#
# • OpenCheatSheet — open the personal Vim cheat sheet in a split
# • OpenCwdNotes — open the scratch note of the working directory
# • CopyFilePath / CopyFilePathWithPosition / CopyFileName — copy the path or name of the current file
# • CopySelectionWithReference — copy the selection as "relative/path:range" + fenced code (AI prompt)
# • SearchClipboard — start a / search prefilled with the clipboard
# • ReplaceSelectionPrompt — start :%s for the selected text, asking on every match

import autoload 'utils/notify.vim'
import autoload 'utils/buffer.vim'

def CurrentBufferPath(): string
    const path = expand('%:p')
    if empty(path)
        notify.Warn('No file path for current buffer')
    endif
    return path
enddef

# Register the copy functions write to: the system clipboard, unless the tests point it at a plain register.
var clipboard_register = '+'

export def SetClipboardRegister(name: string)
    clipboard_register = name
enddef

def CopyToClipboard(text: string, summary: string = '')
    setreg(clipboard_register, text)
    notify.Info('Copied: ' .. (empty(summary) ? text : summary))
enddef

def ExitVisualMode()
    if mode() =~# "^[vV\<C-v>]"
        execute "normal! \<Esc>"
    endif
enddef

# The active (or last) visual selection: mode, the corner positions and the selected lines.
def VisualSelection(): dict<any>
    const active = mode() =~# "^[vV\<C-v>]"
    const kind = active ? mode() : (empty(visualmode()) ? 'V' : visualmode())
    const pos1 = getpos(active ? 'v' : "'<")
    const pos2 = getpos(active ? '.' : "'>")
    var [start_line, start_col, end_line, end_col] = [pos1[1], pos1[2], pos2[1], pos2[2]]
    if kind == "\<C-v>"
        # the cursor can sit on any corner of the block
        [start_line, end_line] = [min([start_line, end_line]), max([start_line, end_line])]
        [start_col, end_col] = [min([start_col, end_col]), max([start_col, end_col])]
    elseif start_line > end_line || (start_line == end_line && start_col > end_col)
        [start_line, end_line] = [end_line, start_line]
        [start_col, end_col] = [end_col, start_col]
    endif
    if kind == 'V'
        start_col = 1
    endif
    # linewise marks report v:maxcol and an empty line reports 0: clamp to a real column
    end_col = max([1, min([end_col, len(getline(end_line))])])
    return {
        kind: kind,
        start_line: start_line,
        start_col: start_col,
        end_line: end_line,
        end_col: end_col,
        lines: getregion(pos1, pos2, {type: kind}),
    }
enddef

# "L1-L2" for whole lines, otherwise "L:C1-C2" or "L1:C1-L2:C2".
def SelectionPosition(sel: dict<any>): string
    if sel.kind == 'V'
        return sel.start_line == sel.end_line ? $'{sel.start_line}' : $'{sel.start_line}-{sel.end_line}'
    endif
    if sel.start_line == sel.end_line
        return $'{sel.start_line}:{sel.start_col}-{sel.end_col}'
    endif
    return $'{sel.start_line}:{sel.start_col}-{sel.end_line}:{sel.end_col}'
enddef

# Strip the leading whitespace shared by every non-blank line; blank lines become empty.
def Dedent(lines: list<string>): list<string>
    var common = ''
    var found = false
    for line in lines
        if line =~ '\S'
            const indent = matchstr(line, '^\s*')
            if !found
                common = indent
                found = true
            else
                while !empty(common) && indent[: len(common) - 1] !=# common
                    common = common[: -2]
                endwhile
            endif
            if empty(common)
                break
            endif
        endif
    endfor
    if empty(common)
        return lines
    endif
    const width = len(common)
    return lines->mapnew((_, line) => line =~ '\S' ? line[width :] : '')
enddef

# A markdown code fence longer than any backtick run inside the text.
def CodeFence(text: string): string
    var longest = 2
    var start = 0
    while true
        const [run, _, stop] = matchstrpos(text, '`\+', start)
        if stop < 0
            break
        endif
        longest = max([longest, len(run)])
        start = stop
    endwhile
    return repeat('`', longest + 1)
enddef

export def OpenCheatSheet()
    # one cheat sheet for both editors, it lives in the Neovim config
    const path = expand('~/.config/nvim/cheat_sheet/vim_cheat_sheet.md')
    if !filereadable(path)
        notify.Warn('Personal Vim cheat sheet not found')
        return
    endif
    execute 'split' fnameescape(path)
    nnoremap <buffer> <nowait> <silent> q <Cmd>bdelete!<CR>
enddef

# One scratch file per working directory and extension, kept in the data directory of Vim. {extension}: the
# kind of scratch file ('txt' notes by default, e.g. 'lua' or 'sql' for a scratch buffer of that language).
export def OpenCwdNotes(extension: string = 'txt')
    const dir = g:vim_data_dir .. '/scratch'
    if !isdirectory(dir)
        mkdir(dir, 'p', 0o700)
    endif
    const name = getcwd()->substitute('[\\/:]\+', '%', 'g')
    execute 'botright split' fnameescape($'{dir}/{name}.{empty(extension) ? "txt" : extension}')
    execute 'resize' float2nr(&lines * 0.6)
    setlocal bufhidden=wipe nobuflisted
    nnoremap <buffer> <nowait> <silent> q <Cmd>update <Bar> close<CR>
enddef

# {modifier} is a fnamemodify() modifier: ':.' relative to the working directory, ':p' absolute.
export def CopyFilePath(modifier: string)
    const path = CurrentBufferPath()
    if !empty(path)
        CopyToClipboard(fnamemodify(path, modifier))
    endif
enddef

# The path with the cursor position ("path:line:col"), or with the selected range in visual mode.
export def CopyFilePathWithPosition(modifier: string, use_selection: bool = false)
    const path = CurrentBufferPath()
    if empty(path)
        return
    endif
    var position: string
    if use_selection
        position = SelectionPosition(VisualSelection())
        ExitVisualMode()
    else
        position = $'{line(".")}:{col(".")}'
    endif
    CopyToClipboard($'{fnamemodify(path, modifier)}:{position}')
enddef

export def CopySelectionWithReference()
    const path = CurrentBufferPath()
    if empty(path)
        return
    endif
    const sel = VisualSelection()
    ExitVisualMode()
    const reference = $'{fnamemodify(path, ":.")}:{SelectionPosition(sel)}'
    const code = Dedent(sel.lines)->join("\n")
    const fence = CodeFence(code)
    CopyToClipboard([reference, fence .. &filetype, code, fence]->join("\n"), $'{reference} ({len(sel.lines)} lines)')
enddef

# {modifier} is an expand() modifier of the current file: '%:t' name, '%:t:r' name without the extension.
export def CopyFileName(modifier: string)
    const name = expand(modifier)
    if empty(name)
        notify.Warn('No file name for current buffer')
        return
    endif
    CopyToClipboard(name)
enddef

# Open a search prompt prefilled with the clipboard, "/" and "\" escaped so that they are searched literally.
export def SearchClipboard()
    const text = getreg('+')->substitute("\n", '', 'g')->escape('/\')
    feedkeys('/' .. text, 'n')
enddef

# Start `:%s/\V<selection>//gc` with the cursor in the replacement.
export def ReplaceSelectionPrompt()
    const text = buffer.SelectedText()->mapnew((_, line) => escape(line, '/\'))->join('\n')
    ExitVisualMode()
    feedkeys($":%s/\\V{text}//gc\<Left>\<Left>\<Left>", 'n')
enddef