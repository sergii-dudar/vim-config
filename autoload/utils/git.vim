vim9script
# Git helpers on top of vim-fugitive, vim-gitgutter and fzf.
#
# • DefaultBranch — the default branch of the repository: origin/HEAD, else main / master / develop
# • CompleteRefs — command-line completion of branches and tags
# • ChangedFiles — picker of the changed files: uncommitted, or against a ref from its fork point with HEAD
# • ToggleChangedBase — the same picker, switching between uncommitted and the default branch on every call
# • DiffPanel — the whole diff (uncommitted or against a ref) in a split at the bottom
# • Conflicts — the conflicted files of a merge / rebase in the quickfix list, 3-way diff of the first one
# • TakeSide — in that 3-way diff, take the hunk under the cursor from "ours" (2) or "theirs" (3)
# • BlameLine — who changed the current line last, in a popup
# • ToggleLineBlame — show that at the end of the cursor line while the cursor rests there
# • Browse — open the current file (and line or selection) on the web page of the repository, or copy the link

import autoload 'utils/notify.vim'
import autoload 'utils/project.vim'

const blame_type = 'git_line_blame'
const border_chars = ['─', '│', '─', '│', '╭', '╮', '╯', '╰']

var changed_against_default = false
var line_blame_enabled = false
var line_blame_job: job = null_job

def GitLines(dir: string, args: string): list<string>
    const output = systemlist($'git -C {shellescape(dir)} {args}')
    return v:shell_error == 0 ? output : []
enddef

def Root(): string
    const path = expand('%:p')
    const root = project.GitRoot(empty(path) ? getcwd() : path)
    return empty(root) ? project.GitRoot(getcwd()) : root
enddef

export def DefaultBranch(dir: string = ''): string
    const root = empty(dir) ? Root() : dir
    const head = GitLines(root, 'symbolic-ref --quiet --short refs/remotes/origin/HEAD')
    if !empty(head)
        return head[0]
    endif
    for name in ['main', 'master', 'develop']
        if !empty(GitLines(root, $'rev-parse --verify --quiet {name}'))
            return name
        endif
    endfor
    return ''
enddef

export def CompleteRefs(arglead: string, _cmdline: string, _cursorpos: number): list<string>
    const refs = GitLines(Root(), "for-each-ref --format='%(refname:short)' refs/heads refs/tags refs/remotes")
    return (['HEAD'] + refs)->filter((_, ref) => stridx(ref, arglead) == 0)
enddef

# The commit a ref is compared from: its fork point with HEAD, so that only the changes of this branch show.
def ForkPoint(root: string, ref: string): string
    const base = GitLines(root, $'merge-base {shellescape(ref)} HEAD')
    return empty(base) ? ref : base[0]
enddef

# {ref} empty: uncommitted changes (staged, unstaged, untracked).
export def ChangedFiles(ref: string = '')
    const root = Root()
    if empty(root)
        notify.Warn('Not in a git repository')
        return
    endif
    if empty(ref)
        fzf#vim#gitfiles('?', fzf#vim#with_preview({placeholder: '', dir: root}), 0)
        return
    endif
    const base = ForkPoint(root, ref)
    const pager = executable('delta') ? ' | delta --width=${FZF_PREVIEW_COLUMNS:-80}' : ''
    fzf#run(fzf#wrap('git-changed', {
        source: $'git diff --name-only {shellescape(base)}',
        dir: root,
        options: ['--prompt', $'Changed vs {ref}> ', '--multi', '--scheme', 'path',
            '--preview', $'git diff --color=always {shellescape(base)} -- {{}}{pager}',
            '--preview-window', 'right,60%'],
    }, 0))
enddef

export def ToggleChangedBase()
    changed_against_default = !changed_against_default
    if !changed_against_default
        ChangedFiles()
        return
    endif
    const branch = DefaultBranch()
    if empty(branch)
        notify.Warn('No default branch found (origin/HEAD, main, master, develop)')
        changed_against_default = false
        return
    endif
    ChangedFiles(branch)
enddef

export def DiffPanel(ref: string = '')
    if !exists(':Git')
        notify.Error('vim-fugitive is not loaded')
        return
    endif
    const root = Root()
    const target = empty(ref) ? 'HEAD' : ForkPoint(root, ref)
    # --paginate: fugitive shows the output in a buffer; <CR> on a diff line goes to that line of the file
    execute $'botright Git --paginate diff {target}'
    execute 'resize' float2nr(&lines * 0.45)
    setlocal bufhidden=wipe nobuflisted
enddef

export def Conflicts()
    if !exists(':Git')
        notify.Error('vim-fugitive is not loaded')
        return
    endif
    const root = Root()
    if empty(GitLines(root, 'diff --name-only --diff-filter=U'))
        notify.Info('No merge conflicts: showing the status')
        execute 'Git'
        return
    endif
    # the conflicts go to the quickfix list and the first file is opened; then the 3-way diff:
    # left "ours" (//2), middle the file with the markers, right "theirs" (//3)
    execute 'Git mergetool'
    execute 'Gvdiffsplit!'
enddef

export def TakeSide(side: number)
    if !&diff
        notify.Info('Not in a diff')
        return
    endif
    execute $'diffget //{side}'
    diffupdate
enddef

# The commit that last changed a line, from the output of `git blame --porcelain` for that one line.
def ParseBlame(lines: list<string>): dict<string>
    var info: dict<string> = {hash: '', author: '', time: '', summary: ''}
    if empty(lines)
        return info
    endif
    info.hash = lines[0]->split(' ')[0]
    for line in lines[1 :]
        if line =~# '^author '
            info.author = line[7 :]
        elseif line =~# '^author-time '
            info.time = strftime('%Y-%m-%d %H:%M', str2nr(line[12 :]))
        elseif line =~# '^summary '
            info.summary = line[8 :]
        endif
    endfor
    if info.hash =~ '^0\+$'
        info = {hash: '', author: 'You', time: '', summary: 'Not committed yet'}
    endif
    return info
enddef

def BlameCommand(lnum: number): string
    return $'git -C {shellescape(expand("%:p:h"))} blame --porcelain -L {lnum},{lnum} -- {shellescape(expand("%:t"))}'
enddef

export def BlameLine()
    if empty(expand('%:p')) || &buftype != ''
        return
    endif
    const output = systemlist(BlameCommand(line('.')))
    if v:shell_error != 0
        notify.Warn('No blame for this line (file not tracked?)')
        return
    endif
    const info = ParseBlame(output)
    var lines = [$'{info.author}  {info.time}', info.summary]
    if !empty(info.hash)
        lines->add(info.hash[: 9])
    endif
    popup_atcursor(lines, {
        border: [],
        borderchars: border_chars,
        borderhighlight: ['FloatBorder'],
        highlight: 'Normal',
        padding: [0, 1, 0, 1],
        title: ' Blame ',
        moved: 'any',
    })
enddef

def ClearLineBlame()
    if !empty(prop_type_get(blame_type))
        prop_remove({type: blame_type, all: true})
    endif
enddef

def ShowLineBlame(bufnr: number, lnum: number, output: list<string>)
    if !line_blame_enabled || bufnr != bufnr() || lnum != line('.') || empty(output)
        return
    endif
    const info = ParseBlame(output)
    ClearLineBlame()
    prop_add(lnum, 0, {
        type: blame_type,
        text: $'    {info.author}, {info.time} • {info.summary}',
        text_align: 'after',
    })
enddef

def UpdateLineBlame()
    ClearLineBlame()
    if !line_blame_enabled || empty(expand('%:p')) || &buftype != '' || mode() != 'n'
        return
    endif
    if line_blame_job != null_job && job_status(line_blame_job) == 'run'
        job_stop(line_blame_job)
    endif
    const bufnr = bufnr()
    const lnum = line('.')
    var output: list<string> = []
    line_blame_job = job_start(['/bin/sh', '-c', BlameCommand(lnum)], {
        out_cb: (_, line) => output->add(line),
        err_io: 'null',
        # When the channel closes, all of the output was read (the process can end before that). A blame that
        # failed has printed nothing.
        close_cb: (_) => ShowLineBlame(bufnr, lnum, output),
    })
enddef

export def ToggleLineBlame()
    line_blame_enabled = !line_blame_enabled
    if empty(prop_type_get(blame_type))
        prop_type_add(blame_type, {highlight: 'Comment'})
    endif
    augroup GitLineBlame
        autocmd!
        if line_blame_enabled
            # CursorHold fires after 'updatetime' of rest: nothing runs while the cursor is moving
            autocmd CursorHold * UpdateLineBlame()
            autocmd CursorMoved,InsertEnter,BufLeave * ClearLineBlame()
        endif
    augroup END
    if line_blame_enabled
        UpdateLineBlame()
    else
        ClearLineBlame()
    endif
    notify.Info('Line blame: ' .. (line_blame_enabled ? 'on' : 'off'))
enddef

# https://host/owner/repo from an https or ssh remote url.
def RepositoryUrl(remote: string): string
    var url = remote->substitute('\.git$', '', '')
    url = url->substitute('^git@\([^:]\+\):', 'https://\1/', '')
    url = url->substitute('^ssh://git@\([^/:]\+\)\(:\d\+\)\=/', 'https://\1/', '')
    return url->substitute('^https\=://[^@/]\+@', 'https://', '')
enddef

# {copy_only}: copy the link instead of opening it. In visual mode the link covers the selected lines.
export def Browse(copy_only: bool = false)
    const root = Root()
    const file = expand('%:p')
    if empty(root) || empty(file)
        notify.Warn('Not a file in a git repository')
        return
    endif
    const remote = GitLines(root, 'remote get-url origin')
    if empty(remote)
        notify.Warn('No "origin" remote')
        return
    endif
    const commit = GitLines(root, 'rev-parse HEAD')
    const visual = mode() =~# "^[vV\<C-v>]"
    const [first, last] = visual ? sort([line('v'), line('.')], 'n') : [line('.'), line('.')]
    if visual
        execute "normal! \<Esc>"
    endif
    const path = strpart(file, len(root) + 1)
    const lines = first == last ? $'#L{first}' : $'#L{first}-L{last}'
    const url = $'{RepositoryUrl(remote[0])}/blob/{get(commit, 0, "HEAD")}/{path}{lines}'
    if copy_only
        setreg('+', url)
        notify.Info('Copied: ' .. url)
        return
    endif
    const opener = has('mac') ? 'open' : 'xdg-open'
    job_start([opener, url], {in_io: 'null', out_io: 'null', err_io: 'null'})
enddef