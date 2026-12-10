vim9script
# Run the current file and show the output: the job overseer.nvim and the runners under
# lua/plugins/overseer/tasks/lang/ do in the Neovim config. One command at a time, in a terminal window at the
# bottom that is reused.
#
# • Run — run a command in the output window: {cmd, cwd, env, title, on_exit, after_build}
# • RunShell — the same for a shell command line (the strategy vim-test uses, plugins/runner.vim)
# • RunCurrent — run the file of the current buffer with the command of its file type; a Markdown text is not
#   run but shown, as a page in the browser (autoload/modules/preview.vim)
# • RunLast — run the last command again
# • Stop — stop the running command
# • ToggleOutput — show / hide the output window
# • IsRunning — a command is running
# • WhenOutput — call a function once the output of the running command has a line that matches a pattern

import autoload 'utils/notify.vim'
import autoload 'modules/preview.vim'
import autoload 'modules/java/run.vim' as java

const output_rows = 10
const bash_path = has('mac') && executable('/opt/homebrew/bin/bash') ? '/opt/homebrew/bin/bash' : '/bin/bash'

var output_buf = -1
var last_spec: dict<any> = {}
var started_at: list<any> = []
# A command waits for jdtls to compile before it starts: the number of that wait, 0 when none does. A newer
# run or a stop makes the wait void.
var waiting = 0
var waits = 0

def File(): string
    return expand('%:p')
enddef

def Shell(command: string): list<string>
    return ['/bin/sh', '-c', command]
enddef

# Compile to /tmp, run, remove: the C and C++ runners of the Neovim config.
def CompileAndRun(compile: string): list<string>
    const binary = '/tmp/' .. expand('%:t:r')
    return Shell($'{compile} -o {shellescape(binary)} && {shellescape(binary)}; status=$?; rm -f {shellescape(binary)}; exit $status')
enddef

# File type -> function that returns what to run: {cmd: [...], cwd: '...'} ({} = nothing to run, with a message).
const commands: dict<func> = {
    sh: () => ({cmd: [bash_path, File()]}),
    bash: () => ({cmd: [bash_path, File()]}),
    zsh: () => ({cmd: ['zsh', File()]}),
    lua: () => ({cmd: ['lua', File()]}),
    python: () => ({cmd: [executable('python3.14') ? 'python3.14' : 'python3', File()]}),
    go: () => ({cmd: ['go', 'run', File()]}),
    javascript: () => ({cmd: ['deno', 'run', File()]}),
    typescript: () => ({cmd: ['deno', 'run', File()]}),
    rust: () => ({cmd: ['cargo', '-q', 'run'], cwd: expand('%:p:h')}),
    cs: () => ({cmd: ['dotnet', 'run'], cwd: expand('%:p:h')}),
    c: () => ({
        cmd: CompileAndRun($'gcc -g -std=c17 -Wno-format {shellescape(expand("%:t"))}'),
        cwd: expand('%:p:h'),
    }),
    cpp: () => ({
        cmd: CompileAndRun($'g++ -std=c++23 -g {shellescape(expand("%:t:r"))}*.cpp'),
        cwd: expand('%:p:h'),
    }),
    yaml: () => ({cmd: Shell($'kubectl apply -f {shellescape(File())} && echo {shellescape(File())} has successfully applied')}),
    java: () => java.RunCommand(),
}

def OutputWindow(): number
    return output_buf > 0 && bufexists(output_buf) ? bufwinid(output_buf) : -1
enddef

# a command is running, or about to: it waits for the build
export def IsRunning(): bool
    return waiting > 0 || (output_buf > 0 && bufexists(output_buf) && term_getstatus(output_buf) =~# 'running')
enddef

def OnExit(spec: dict<any>, status: number)
    const seconds = printf('%.1f', reltimefloat(reltime(started_at)))
    const title = get(spec, 'title', spec.cmd[0])
    if status == 0
        notify.Info($'✓ {title} ({seconds} s)')
    else
        notify.Warn($'✗ {title}: exit code {status} ({seconds} s)')
    endif
    if spec->has_key('on_exit')
        const OnEnd: func = spec.on_exit
        OnEnd(status)
    endif
enddef

# The command of {spec} can be started now; says why not.
def Startable(spec: dict<any>): bool
    if empty(get(spec, 'cmd', []))
        return false
    endif
    if !executable(spec.cmd[0])
        notify.Error($'{spec.cmd[0]} is not installed')
        return false
    endif
    if IsRunning()
        notify.Warn('A command is still running: <leader>rs stops it')
        return false
    endif
    return true
enddef

# {Started}: see Run.
def Tell(Started: func, started: bool)
    if Started != null_function
        Started(started)
    endif
enddef

# The wait {wait} for the build is over: start the command, unless a stop made the wait void.
def Built(wait: number, spec: dict<any>, Started: func)
    if wait != waiting
        Tell(Started, false)
        return
    endif
    waiting = 0
    Open(spec)
    Tell(Started, true)
enddef

# Options: cmd (list, required), cwd, env, title, on_exit (function called with the exit code), after_build (a
# command of Java: it starts once jdtls has compiled what was saved, see autoload/modules/java/run.vim).
# {Started} is called with true when the command was started, with false when it was not (nothing to run, a
# command is still running, stopped while it waited for the build).
export def Run(spec: dict<any>, Started: func = null_function)
    if !Startable(spec)
        Tell(Started, false)
    elseif get(spec, 'after_build', false)
        waits += 1
        waiting = waits
        const wait = waits
        java.WhenBuilt(() => Built(wait, spec, Started))
    else
        Open(spec)
        Tell(Started, true)
    endif
enddef

def Open(spec: dict<any>)
    const previous_window = win_getid()
    const winid = OutputWindow()
    if winid > 0
        win_gotoid(winid)
    else
        execute $'botright :{output_rows}new'
        setlocal winfixheight
    endif
    const old_buf = output_buf
    last_spec = spec
    started_at = reltime()
    output_buf = term_start(spec.cmd, {
        curwin: true,
        cwd: get(spec, 'cwd', getcwd()),
        env: get(spec, 'env', {}),
        term_name: $'run: {get(spec, "title", spec.cmd->join(" "))}',
        exit_cb: (_, status) => OnExit(spec, status),
    })
    setlocal nobuflisted bufhidden=hide nolist
    if old_buf > 0 && old_buf != output_buf && bufexists(old_buf)
        execute 'silent! bwipeout!' old_buf
    endif
    win_gotoid(previous_window)
enddef

# {Done} is called with the matching line; nothing happens when the command ends first or {limit_ms} pass.
export def WhenOutput(pattern: string, Done: func, limit_ms: number = 30000, waited_ms: number = 0)
    if output_buf <= 0 || !bufexists(output_buf)
        return
    endif
    const index = getbufline(output_buf, 1, '$')->match(pattern)
    if index >= 0
        Done(getbufline(output_buf, index + 1)[0])
    elseif IsRunning() && waited_ms < limit_ms
        timer_start(100, (_) => WhenOutput(pattern, Done, limit_ms, waited_ms + 100))
    endif
enddef

export def RunShell(command: string)
    Run({cmd: Shell(command), title: command})
enddef

export def RunCurrent()
    if &filetype ==# 'vim'
        # a Vim script runs in this Vim
        silent update
        source %
        notify.Info('Sourced ' .. expand('%:t'))
        return
    endif
    if preview.Shows(&filetype)
        # a text to read, not a program
        preview.Open()
        return
    endif
    if !commands->has_key(&filetype)
        notify.Warn($'No runner for file type "{&filetype}"')
        return
    endif
    if empty(File())
        notify.Warn('The buffer has no file')
        return
    endif
    # what runs is the file on disk
    silent! update
    var spec = commands[&filetype]()
    if empty(spec)
        return
    endif
    spec.title = get(spec, 'title', expand('%:t'))
    Run(spec)
enddef

export def RunLast()
    if empty(last_spec)
        notify.Info('Nothing was run yet')
        return
    endif
    Run(last_spec)
enddef

export def Stop()
    if !IsRunning()
        notify.Info('Nothing is running')
        return
    endif
    if waiting > 0
        # not started yet: it will not be
        waiting = 0
    else
        job_stop(term_getjob(output_buf))
    endif
    notify.Info('Stopped')
enddef

export def ToggleOutput()
    const winid = OutputWindow()
    if winid > 0
        win_execute(winid, 'hide')
    elseif output_buf > 0 && bufexists(output_buf)
        const previous_window = win_getid()
        execute $'botright sbuffer {output_buf}'
        execute $'resize {output_rows}'
        setlocal winfixheight
        win_gotoid(previous_window)
    else
        notify.Info('No output yet')
    endif
enddef