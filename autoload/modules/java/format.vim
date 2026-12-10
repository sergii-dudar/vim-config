vim9script
# Formatting of a Java buffer, the way the Neovim config does it
# (lua/utils/java/jdtls-adaptive-formatter.lua there): jdtls formats with the options of that module, then the
# line breaks and the indentation that IntelliJ keeps are put back. A file formatted in Neovim stays as it is
# here, and the other way round.
#
# The rules that put the line breaks and the indentation back read the syntax tree of the file (Tree-sitter),
# which Vim does not have. So the module itself is run, as it is, in a Neovim without user interface: one short
# process per formatting (java/adaptive-format.lua, about 40 ms). Whenever it wants the edits of jdtls, it
# asks this Vim, which asks its own jdtls: there is no second server and no second copy of the rules.
#
# Without Neovim, its Java parser or that module, jdtls formats alone, with the options the module sends
# (java/jdtls-format-options.json, written by java/export-jdtls-settings.sh): manual wrapping of expressions is
# kept, the rules of the syntax tree are not there. A message says so, once. `g:java_format_with_neovim = false`
# asks for that on purpose.
#
# When Neovim is there and its formatter fails for once (jdtls answers with an error, the helper does not
# answer), the buffer is left as it is and a message says why. It is not formatted by jdtls alone instead: that
# would give the file the other style for this one time.
#
# • Format — format the current buffer, or the lines of the Visual area; false when jdtls is not there for it
# • Engine — what would format now: ['neovim', ''] or ['jdtls', why not Neovim]

import autoload 'utils/notify.vim'
import autoload 'utils/format.vim'
import autoload 'modules/java/jdtls.vim'

const helper_script = g:vim_config_dir .. '/java/adaptive-format.lua'
const options_file = g:vim_config_dir .. '/java/jdtls-format-options.json'
const formatter_module = expand('~/.config/nvim/lua/utils/java/jdtls-adaptive-formatter.lua')
# where nvim-treesitter puts its parsers: the current place, the one of its older versions
const parser_files = ['~/.local/share/nvim/site/parser/java.so', '~/.local/share/nvim/lazy/nvim-treesitter/parser/java.so']
# How long the helper may take for a step of its own (to start, to work between two requests) before it is
# given up. The time jdtls takes for a request is not part of it: the module says how long it waits for that.
const helper_wait_ms = 5000
# how long jdtls may take when it formats alone: what the formatter module gives it for a request
const server_wait_ms = 3000

# it was said once how Java is formatted without the formatter of Neovim
var warned = false

def Parser(): string
    const found = parser_files->mapnew((_, file) => expand(file))->filter((_, file) => filereadable(file))
    return empty(found) ? '' : found[0]
enddef

export def Engine(): list<string>
    if !get(g:, 'java_format_with_neovim', true)
        return ['jdtls', '']
    elseif !executable('nvim')
        return ['jdtls', 'nvim is not installed']
    elseif !filereadable(formatter_module)
        return ['jdtls', $'{fnamemodify(formatter_module, ":~")} is not there']
    elseif empty(Parser())
        return ['jdtls', 'Neovim has no Tree-sitter parser for Java']
    endif
    return ['neovim', '']
enddef

# The Visual area, as the formatter module asks for it; {} in the other modes.
def Selection(): dict<any>
    if mode() !=# 'v' && mode() !=# 'V'
        return {}
    endif
    return {mode: mode(), from: getpos('v')[1 : 2], to: getpos('.')[1 : 2], inclusive: &selection !=# 'exclusive'}
enddef

def Uri(): string
    return lsp#util#LspFileToUri(expand('%:p'))
enddef

# What the helper gets to format: the text of the buffer, how it is indented, the lines of {selection}.
def Task(server: dict<any>, selection: dict<any>): dict<any>
    var task: dict<any> = {
        module: formatter_module,
        parser: Parser(),
        uri: Uri(),
        encoding: $'utf-{get(server, "posEncoding", 16)}',
        lines: getline(1, '$'),
        shiftwidth: shiftwidth(),
        tabstop: &tabstop,
        expandtab: &expandtab ? true : false,
    }
    if !empty(selection)
        task.selection = selection
    endif
    return task
enddef

# What jdtls says to a {request} of the formatter module, as the answer for the helper. The module says how
# long it waits for jdtls.
def Answer(server: dict<any>, request: dict<any>): dict<any>
    const wait: any = get(request, 'timeout', -1)
    const reply: dict<any> = server.rpc(request.method, request.params,
        {handleError: false, timeout: type(wait) == v:t_number ? wait : -1})
    return empty(reply) ? {error: 'jdtls did not answer'} : {result: reply.result ?? []}
enddef

# Why nothing came from the helper since {asked}: it took too long, or it is gone (then the wait ends at once).
def Silence(asked: list<any>): string
    const waited_ms = reltimefloat(reltime(asked)) * 1000
    return waited_ms < helper_wait_ms ? 'it ended without a result' : $'no answer within {helper_wait_ms / 1000} seconds'
enddef

# Let the formatter module of the Neovim config format the text of the buffer: [true, the formatted lines] or
# [false, what went wrong]. Every request of the module for jdtls is made here, to {server}.
def RunModule(server: dict<any>, selection: dict<any>): list<any>
    # Vim hands $VIM and $VIMRUNTIME down to its child processes: with them Neovim would look for its own
    # runtime files in the directory of Vim
    var job = job_start(['env', '-u', 'VIM', '-u', 'VIMRUNTIME', 'nvim', '--headless', '-u', 'NONE', '-i', 'NONE', '-n', '-l', helper_script],
        {mode: 'nl', err_io: 'null'})
    if job_status(job) !=# 'run'
        return [false, 'nvim did not start']
    endif
    const channel = job_getchannel(job)
    try
        ch_sendraw(channel, json_encode(Task(server, selection)) .. "\n")
        while true
            const asked = reltime()
            const line = ch_read(channel, {timeout: helper_wait_ms})
            if empty(line)
                return [false, Silence(asked)]
            endif
            const message: dict<any> = json_decode(line)
            if message->has_key('lines')
                const lines: list<string> = message.lines
                return [true, lines]
            elseif !message->has_key('request')
                const problem: any = get(message, 'error', 'no result')
                return [false, type(problem) == v:t_string ? problem : string(problem)]
            endif
            ch_sendraw(channel, json_encode(Answer(server, message.request)) .. "\n")
        endwhile
    catch
        return [false, v:exception]
    finally
        if job_status(job) ==# 'run'
            job_stop(job)
        endif
    endtry
    return [false, 'no result']
enddef

# The options the formatter module sends with every request, for jdtls formatting alone.
def ModuleOptions(): dict<any>
    if !filereadable(options_file)
        return {}
    endif
    try
        return json_decode(readfile(options_file)->join("\n"))
    catch
        return {}
    endtry
enddef

# jdtls formats alone: the whole buffer, or the lines of {selection}.
def FormatByServer(server: dict<any>, selection: dict<any>)
    var params: dict<any> = {
        textDocument: {uri: Uri()},
        options: {tabSize: shiftwidth(), insertSpaces: &expandtab ? true : false}->extend(ModuleOptions()),
    }
    var method = 'textDocument/formatting'
    if !empty(selection)
        const first: number = min([selection.from[0], selection.to[0]])
        const last: number = max([selection.from[0], selection.to[0]])
        var range: dict<dict<number>> = {start: {line: first - 1, character: 0}, end: {line: last - 1, character: charcol([last, '$']) - 1}}
        server.encodeRange(bufnr(), range)
        params.range = range
        method = 'textDocument/rangeFormatting'
    endif
    # not a constant: the positions of the edits are converted in place
    var reply: dict<any> = server.rpc(method, params, {timeout: server_wait_ms})
    if empty(reply) || empty(reply.result)
        return
    endif
    var edits: list<dict<any>> = reply.result
    if server.needOffsetEncoding
        for edit in edits
            server.decodeRange(bufnr(), edit.range)
        endfor
    endif
    lsp#textedit#ApplyTextEdits(bufnr(), edits)
enddef

# The formatter of Neovim failed with {problem}: the buffer stays as it is.
def NotFormatted(problem: string)
    var message = $'Java was not formatted: the formatter of Neovim failed ({problem})'
    if !warned
        warned = true
        message ..= '. `let g:java_format_with_neovim = v:false` formats with jdtls alone'
    endif
    notify.Warn(message)
enddef

# {selection}: the lines to format when they are not the Visual area (see Selection).
export def Format(selection: dict<any> = Selection()): bool
    const server = jdtls.Running()
    if empty(server) || empty(lsp#buffer#CurbufGetServer('documentFormatting')) || jdtls.IsOutside(expand('%:p'))
        return false
    endif
    # jdtls must know the text that is formatted
    listener_flush()
    const [engine, reason] = Engine()
    if engine ==# 'neovim'
        const [formatted, result] = RunModule(server, selection)
        if formatted
            format.Apply(result)
        else
            NotFormatted(result)
        endif
    else
        # no message when it was asked for
        if !warned && !empty(reason)
            warned = true
            notify.Warn($'Java is formatted by jdtls alone, without the line breaks and indentation of IntelliJ: {reason}')
        endif
        FormatByServer(server, selection)
    endif
    if mode() ==# 'v' || mode() ==# 'V'
        execute "normal! \<Esc>"
    endif
    return true
enddef