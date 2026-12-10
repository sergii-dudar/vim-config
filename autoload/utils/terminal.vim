vim9script
# Programs in a terminal inside Vim.
#
# • Float — run a command in a popup terminal that closes when the command ends
# • Lazygit — lazygit for a directory; `e` on a file opens it in this Vim instead of a nested editor
# • Yazi — yazi at a path; the files chosen there are opened
# • Toggle — a shell in a split at the bottom, hidden and shown again with the same key (job keeps running)

import autoload 'utils/notify.vim'

const border_chars = ['─', '│', '─', '│', '╭', '╮', '╯', '╰']
const toggle_height_ratio = 0.4
const quit_grace_ms = 500
const close_poll_ms = 10
const close_force_after = 20
const close_give_up_after = 200

# File (and line) that the program in a popup terminal asked this Vim to open, opened once the popup is gone:
# a popup terminal blocks every other window while it is open.
var pending_edit: dict<any> = {}
var toggle_buf = -1

def Size(ratio: float, total: number, reserved: number): number
    return ratio <= 0.0 ? total - reserved : max([10, float2nr(total * ratio) - reserved])
enddef

# Run {Done} once the popup {winid} is gone. The job has ended at this point, but the popup closes a moment
# later, when its last output has been read: a command run before that (:edit of the chosen file) would act on
# the popup window itself.
def WhenClosed(winid: number, Done: func, attempt: number = 0)
    if empty(popup_getpos(winid)) || attempt > close_give_up_after
        Done()
        return
    endif
    if attempt > close_force_after
        silent! popup_close(winid)
    endif
    timer_start(close_poll_ms, (_) => WhenClosed(winid, Done, attempt + 1))
enddef

# Options:
#   cwd     working directory of the command (default: the working directory of Vim)
#   env     extra environment variables
#   width, height   fraction of the screen, 0 (the default) fills it
#   title   popup title
#   OnExit  function called with the exit status after the popup has closed
export def Float(cmd: list<string>, opts: dict<any> = {}): number
    if !executable(cmd[0])
        notify.Error($'{cmd[0]} is not installed')
        return -1
    endif
    # screen minus the border, the tab line and the command line
    const width = Size(get(opts, 'width', 0.0), &columns, 2)
    const height = Size(get(opts, 'height', 0.0), &lines, 4)
    const OnExit: func = get(opts, 'OnExit', (_) => 0)
    var winid = 0
    const buf = term_start(cmd, {
        hidden: true,
        term_finish: 'close',
        cwd: get(opts, 'cwd', getcwd()),
        env: get(opts, 'env', {}),
        exit_cb: (_, status) => timer_start(0, (_) => WhenClosed(winid, () => {
            # the program may have changed files that are open here (lazygit: checkout, stash, ...)
            silent! checktime
            OnExit(status)
            OpenPendingEdit()
        })),
    })
    if buf == 0
        notify.Error($'Could not start {cmd[0]}')
        return -1
    endif
    winid = popup_create(buf, {
        minwidth: width,
        maxwidth: width,
        minheight: height,
        maxheight: height,
        title: get(opts, 'title', ''),
        border: [],
        borderchars: border_chars,
        borderhighlight: ['FloatBorder'],
        highlight: 'Normal',
        zindex: 200,
    })
    return buf
enddef

def OpenPendingEdit()
    if empty(pending_edit)
        return
    endif
    const target = pending_edit
    pending_edit = {}
    if isdirectory(target.file)
        execute 'cd' fnameescape(target.file)
        return
    endif
    execute 'edit' fnameescape(target.file)
    if target.line > 0
        execute $'normal! {target.line}Gzz'
    endif
enddef

# Terminal API entry (see |terminal-api|): `bin/vim-edit <file> [line]`, run by a program inside a terminal of
# this Vim, lands here. The program is asked to quit, the file opens when its popup has closed.
def g:Tapi_VimEdit(bufnr: number, args: list<any>)
    pending_edit = {file: args[0], line: len(args) > 1 ? str2nr($'{args[1]}') : 0}
    const job = term_getjob(bufnr)
    if job == null_job || job_status(job) != 'run'
        OpenPendingEdit()
        return
    endif
    term_sendkeys(bufnr, 'q')
    timer_start(quit_grace_ms, (_) => {
        if job_status(job) == 'run'
            job_stop(job)
        endif
    })
enddef

def LazygitConfigFiles(): string
    # the user's own config first, then the override that routes "edit" to this Vim
    const override = g:vim_config_dir .. '/lazygit/vim.yml'
    const config_dir = trim(system('lazygit -cd'))
    const base = v:shell_error == 0 ? config_dir .. '/config.yml' : ''
    return filereadable(base) ? $'{base},{override}' : override
enddef

export def Lazygit(dir: string = '')
    if !executable('lazygit')
        notify.Error('lazygit is not installed')
        return
    endif
    Float(['lazygit'], {
        cwd: empty(dir) ? getcwd() : dir,
        env: {LG_CONFIG_FILE: LazygitConfigFiles(), VIM_EDIT: g:vim_config_dir .. '/bin/vim-edit'},
    })
enddef

def OpenChosenFiles(chooser_file: string)
    if !filereadable(chooser_file)
        return
    endif
    const files = readfile(chooser_file)->filter((_, file) => !empty(file))
    delete(chooser_file)
    if empty(files)
        return
    endif
    execute 'edit' fnameescape(files[0])
    for file in files[1 :]
        execute 'badd' fnameescape(file)
    endfor
enddef

# {path}: a file to start on or a directory to start in (default: the current file, else the working directory).
export def Yazi(path: string = '')
    const current = expand('%:p')
    const target = !empty(path) ? path : (filereadable(current) ? current : getcwd())
    const chooser_file = tempname()
    Float(['yazi', target, '--chooser-file', chooser_file], {
        width: 0.9,
        height: 0.9,
        OnExit: (_) => OpenChosenFiles(chooser_file),
    })
enddef

def ToggleWindow(): number
    return toggle_buf > 0 && bufexists(toggle_buf) ? bufwinid(toggle_buf) : -1
enddef

export def Toggle(dir: string = '')
    const winid = ToggleWindow()
    if winid > 0
        if winid == win_getid()
            # leave Terminal-Job mode first, a window cannot be hidden from it
            hide
        else
            win_gotoid(winid)
            if mode() != 't'
                normal! i
            endif
        endif
        return
    endif
    const height = float2nr(&lines * toggle_height_ratio)
    if toggle_buf > 0 && bufexists(toggle_buf) && term_getstatus(toggle_buf) =~ 'running'
        execute $'botright sbuffer {toggle_buf}'
        execute $'resize {height}'
        normal! i
        return
    endif
    execute $'botright terminal ++rows={height} ++kill=term'
    toggle_buf = bufnr()
    setlocal nobuflisted bufhidden=hide
    if !empty(dir)
        term_sendkeys(toggle_buf, $"cd {shellescape(dir)} && clear\<CR>")
    endif
enddef