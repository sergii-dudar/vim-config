vim9script
# Formatting (conform.nvim in the Neovim config): a command-line formatter per file type, the language server
# otherwise; Java has a formatter of its own (autoload/modules/java/format.vim). Only the lines that changed
# are replaced, so marks, signs and the cursor stay where they are.
#
# • Buffer — format the current buffer
# • OnSave — the BufWritePre handler: format unless switched off (g:autoformat / b:autoformat) or in diff mode
# • Toggle — switch format-on-save for all buffers or for the current one
# • Formatter — the command that would format the current buffer ([] when it is the language server's job)
# • Apply — put formatted text into the buffer, changed lines only

import autoload 'utils/notify.vim'
import autoload 'modules/java/format.vim' as java_format

# The formatter reads the buffer on stdin and writes the result to stdout. {file} is replaced by the path of the
# buffer (formatters pick their config file and dialect from it).
const formatters = {
    lua: ['stylua', '--stdin-filepath', '{file}', '-'],
    sh: ['beautysh', '-'],
    python: ['ruff', 'format', '--stdin-filename', '{file}', '-'],
    kotlin: ['ktfmt', '-'],
    css: ['prettier', '--stdin-filepath', '{file}'],
    markdown: ['prettier', '--stdin-filepath', '{file}'],
    terraform: ['terraform', 'fmt', '-'],
    sql: ['sqlfluff', 'format', '--dialect', 'ansi', '-'],
}

export def Formatter(): list<string>
    const command = get(formatters, &filetype, [])
    if empty(command) || !executable(command[0])
        return []
    endif
    const file = empty(expand('%:p')) ? $'stdin.{&filetype}' : expand('%:p')
    return command->mapnew((_, arg) => arg == '{file}' ? file : arg)
enddef

# Where line {lnum} of the old text stands once the {hunks} are applied: lines above it came and went. A line
# that was replaced itself is found at the same place of what replaced it.
def Moved(lnum: number, hunks: list<dict<any>>): number
    var shift = 0
    for hunk in hunks
        const first = hunk.from_idx + 1
        const last = hunk.from_idx + hunk.from_count
        if last < lnum
            shift += hunk.to_count - hunk.from_count
        elseif first <= lnum
            return max([first + shift + min([lnum - first, hunk.to_count - 1]), 1])
        endif
    endfor
    return lnum + shift
enddef

# The lines between the first and the last line that differ, as one hunk: for a Vim that was built without the
# diff library (the one of macOS).
def MiddleHunk(current: list<string>, formatted: list<string>): list<dict<number>>
    const shorter = min([len(current), len(formatted)])
    var head = 0
    while head < shorter && current[head] ==# formatted[head]
        head += 1
    endwhile
    var tail = 0
    while tail < shorter - head && current[-1 - tail] ==# formatted[-1 - tail]
        tail += 1
    endwhile
    return [{from_idx: head, from_count: len(current) - head - tail, to_idx: head, to_count: len(formatted) - head - tail}]
enddef

# Replace the buffer text by {formatted}. Only the changed hunks are touched, from the bottom up so that the
# line numbers above a hunk stay valid. Inside a hunk the lines are rewritten in place, and only what it has
# more or less than before is added or deleted: marks and signs stay on their lines, and the cursor and the
# window stay on the text they were on.
export def Apply(formatted: list<string>): bool
    const current = getline(1, '$')
    if current == formatted
        return false
    endif
    var view = winsaveview()
    # a hunk replaces `from_count` lines at index `from_idx` by `to_count` lines at `to_idx`
    const found: any = diff(current, formatted, {output: 'indices'})
    const hunks: list<dict<any>> = type(found) == v:t_list ? found : MiddleHunk(current, formatted)
    for hunk in reverse(copy(hunks))
        const lines = formatted[hunk.to_idx : hunk.to_idx + hunk.to_count - 1]
        const rewritten = min([hunk.from_count, hunk.to_count])
        if rewritten > 0
            setline(hunk.from_idx + 1, lines[: rewritten - 1])
        endif
        if hunk.to_count > rewritten
            append(hunk.from_idx + rewritten, lines[rewritten :])
        elseif hunk.from_count > rewritten
            deletebufline('', hunk.from_idx + rewritten + 1, hunk.from_idx + hunk.from_count)
        endif
    endfor
    view.lnum = Moved(view.lnum, hunks)
    view.topline = Moved(view.topline, hunks)
    winrestview(view)
    return true
enddef

def RunFormatter(command: list<string>): bool
    const input = getline(1, '$')
    const output = systemlist(command->mapnew((_, arg) => shellescape(arg))->join(' ') .. ' 2>/dev/null', input)
    if v:shell_error != 0
        notify.Warn($'{command[0]} failed (exit code {v:shell_error}): buffer left as it is')
        return false
    endif
    if empty(output) && !empty(input->join(''))
        # a formatter that prints nothing for a non-empty buffer did not format it
        return false
    endif
    return Apply(output)
enddef

def HasLspFormatter(): bool
    if !exists('*g:LspServerReady') || !g:LspServerReady()
        return false
    endif
    return !empty(lsp#buffer#CurbufGetServer('documentFormatting'))
enddef

# {quiet}: no message when there is nothing to format with (used on save).
export def Buffer(quiet: bool = false)
    if !&modifiable || &buftype != ''
        return
    endif
    const command = Formatter()
    if !empty(command)
        RunFormatter(command)
    elseif &filetype ==# 'java'
        # By jdtls with the rules of the Neovim config, or not at all: what the server makes of a plain request
        # (the next branch) is another style.
        if !java_format.Format() && !quiet
            notify.Info('jdtls is not there to format this buffer')
        endif
    elseif HasLspFormatter()
        # the server must know the latest text; the request itself is synchronous: the edits are in the buffer
        # when the command returns
        listener_flush()
        execute 'silent! LspFormat'
    elseif !quiet
        notify.Info($'No formatter for file type "{&filetype}"')
    endif
enddef

export def OnSave()
    if &diff || !get(b:, 'autoformat', get(g:, 'autoformat', true))
        return
    endif
    # A formatter that fails must not keep the file from being written: an error that leaves this handler
    # ends the :write it runs in.
    try
        Buffer(true)
    catch
        notify.Warn($'Formatting failed, the file is written as it is: {v:exception}')
    endtry
enddef

export def Toggle(buffer_only: bool = false)
    if buffer_only
        b:autoformat = !get(b:, 'autoformat', get(g:, 'autoformat', true))
        notify.Info('Format on save (this buffer): ' .. (b:autoformat ? 'on' : 'off'))
    else
        g:autoformat = !get(g:, 'autoformat', true)
        notify.Info('Format on save: ' .. (g:autoformat ? 'on' : 'off'))
    endif
enddef