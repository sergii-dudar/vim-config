vim9script
# fzf pickers: the ones behind the <leader> picker keys (Snacks picker in the Neovim config).
#
# • Files — files of a directory: hidden files shown, git-ignored and build output hidden (ctrl-e shows all)
# • Grep — live ripgrep in a directory (or in a list of directories)
# • GrepWord — ripgrep for the word under the cursor or the visual selection
# • BuffersOrRecentOrFiles — open buffers, else recent files of the working directory, else its files
# • Recent — recently used files, optionally only those of the working directory
# • Directories — directories; <CR> greps inside, ctrl-d lists the files inside
# • Zoxide — zoxide directories; <CR> changes the working directory and lists its files
# • FilePath — pick a file and paste its path at the cursor (ctrl-a absolute, ctrl-y copies it)
#
# In every picker: ctrl-y moves the preview below / to the right, ctrl-/ hides it; ctrl-v / ctrl-x / ctrl-t open
# the entry in a vertical split / a split / a tab.

import autoload 'utils/project.vim'
import autoload 'utils/notify.vim'
import autoload 'utils/buffer.vim'

const toggle_preview = 'ctrl-y:change-preview-window(down,50%,border-top|right,55%,border-left)'

def Quote(args: list<string>): string
    return args->mapnew((_, arg) => shellescape(arg))->join(' ')
enddef

# The fd command that lists the files of a directory. {excludes}: also hide the build output of the project
# language (lua/plugins/snacks/configs/pickers.lua has the same list).
def FdFiles(dir: string, excludes: bool): string
    var args = ['fd', '--type', 'f', '--type', 'l', '--hidden', '--color', 'never']
    for pattern in excludes ? project.Excludes(dir) : ['.git']
        args->extend(['--exclude', pattern])
    endfor
    return Quote(args)
enddef

# The ripgrep command of the grep pickers, the query is appended as its last argument. It goes through
# bin/rg-query, which prints nothing for an empty query (rg itself would print every line of the tree).
# {dirs}: directories to search when there are several; one directory is the working directory of the picker.
def RgCommand(root: string, extra: list<string> = [], dirs: list<string> = []): string
    var args = [g:vim_config_dir .. '/bin/rg-query', '--column', '--line-number', '--no-heading', '--color=always',
        '--smart-case', '--hidden', '--max-columns=500', '--max-columns-preview']
    for pattern in project.Excludes(root)
        args->extend(['--glob', '!' .. pattern])
    endfor
    return Quote(args + extra + dirs) .. ' '
enddef

# Short name of a directory for a prompt: its last component.
def Label(dir: string): string
    return fnamemodify(dir, ':p')->substitute('/$', '', '')->fnamemodify(':t')
enddef

export def Files(dir: string = '')
    const root = empty(dir) ? getcwd() : fnamemodify(dir, ':p')->substitute('/$', '', '')
    const prompt = $'Files {Label(root)}> '
    const prompt_all = $'Files [all] {Label(root)}> '
    # ctrl-e: with / without the excludes. The prompt carries the state, so the toggle needs no file. The fzf
    # action arguments are delimited by | because the prompt and the command contain parentheses and slashes.
    const toggle_excludes = 'ctrl-e:transform:case "$FZF_PROMPT" in'
        .. $' *"[all]"*) echo "change-prompt|{prompt}|+reload|{FdFiles(root, true)}|";;'
        .. $' *) echo "change-prompt|{prompt_all}|+reload|{FdFiles(root, false)}|";; esac'
    fzf#vim#files(root, fzf#vim#with_preview({
        source: FdFiles(root, true),
        options: ['--prompt', prompt, '--bind', toggle_excludes, '--bind', toggle_preview],
    }), 0)
enddef

# {dirs}: one directory (the working directory when empty) or several, which are all searched.
export def Grep(dirs: list<string> = [], query: string = '')
    const roots = empty(dirs) ? [getcwd()] : dirs
    var spec: dict<any> = {options: ['--bind', toggle_preview]}
    var command: string
    if len(roots) == 1
        spec.dir = roots[0]
        spec.options->extend(['--prompt', $'Grep {Label(roots[0])}> '])
        command = RgCommand(roots[0])
    else
        spec.options->extend(['--prompt', $'Grep [{len(roots)} dirs]> '])
        command = RgCommand(roots[0], [], roots)
    endif
    fzf#vim#grep2(command, query, fzf#vim#with_preview(spec), 0)
enddef

export def GrepWord(dir: string = '')
    const visual = mode() =~# "^[vV\<C-v>]"
    const word = visual ? buffer.SelectedText()->join(' ') : expand('<cword>')
    if visual
        execute "normal! \<Esc>"
    endif
    if empty(trim(word))
        notify.Warn('No word under the cursor')
        return
    endif
    const root = empty(dir) ? getcwd() : dir
    fzf#vim#grep(RgCommand(root, ['--fixed-strings']) .. shellescape(word),
        fzf#vim#with_preview({dir: root, options: ['--prompt', $'Grep "{word}"> ', '--bind', toggle_preview]}), 0)
enddef

# Recently used files that still exist, most recent first: the buffers of this session, then the list Vim
# remembered from earlier ones (v:oldfiles). Paths are relative to the working directory where possible.
def RecentFiles(cwd_only: bool): list<string>
    const cwd = getcwd() .. '/'
    const current = expand('%:p')
    var seen: dict<bool> = {}
    var files: list<string> = []
    const buffers = getbufinfo({buflisted: 1})
        ->filter((_, buf) => !empty(buf.name) && getbufvar(buf.bufnr, '&buftype') == '')
        ->sort((a, b) => b.lastused - a.lastused)
        ->mapnew((_, buf) => buf.name)
    for file in buffers + v:oldfiles
        const path = fnamemodify(file, ':p')
        if seen->has_key(path) || path ==# current || (cwd_only && stridx(path, cwd) != 0) || !filereadable(path)
            continue
        endif
        seen[path] = true
        files->add(fnamemodify(path, ':~:.'))
    endfor
    return files
enddef

export def Recent(cwd_only: bool = true)
    const files = RecentFiles(cwd_only)
    if empty(files)
        notify.Info('No recent files')
        return
    endif
    fzf#run(fzf#wrap('recent', fzf#vim#with_preview({
        source: files,
        options: ['--prompt', cwd_only ? 'Recent (cwd)> ' : 'Recent> ', '--scheme', 'path', '--multi',
            '--no-sort', '--bind', toggle_preview],
    }), 0))
enddef

def HasFileBuffers(): bool
    return getbufinfo({buflisted: 1})
        ->indexof((_, buf) => !empty(buf.name) && getbufvar(buf.bufnr, '&buftype') == '') >= 0
enddef

export def BuffersOrRecentOrFiles()
    if HasFileBuffers()
        fzf#vim#buffers('', fzf#vim#with_preview({placeholder: '{1}', options: ['--bind', toggle_preview]}), 0)
    elseif !empty(RecentFiles(true))
        notify.Info('No buffers to show, opening recent files')
        Recent(true)
    else
        notify.Info('No buffers or recent files to show, opening files')
        Files()
    endif
enddef

def DirectoriesSink(lines: list<string>)
    if len(lines) < 2
        return
    endif
    const key = lines[0]
    const dirs = lines[1 :]
    if key == 'ctrl-d'
        Files(dirs[0])
    else
        Grep(dirs)
    endif
enddef

export def Directories()
    const preview = executable('eza')
        ? 'eza --tree --icons --level=1 --color=always --group-directories-first {}'
        : 'ls -la {}'
    fzf#run(fzf#wrap('directories', {
        source: 'fd --type d --hidden --exclude .git --color never',
        'sink*': DirectoriesSink,
        options: ['--prompt', 'Directories> ', '--multi', '--scheme', 'path', '--expect', 'ctrl-d,ctrl-s',
            '--preview', preview, '--bind', toggle_preview,
            '--header', 'enter / ctrl-s: grep inside   ctrl-d: files inside'],
    }, 0))
enddef

def ZoxideSink(dir: string)
    if !isdirectory(dir)
        notify.Warn('Not a directory: ' .. dir)
        return
    endif
    execute 'cd' fnameescape(dir)
    notify.Info('cd ' .. fnamemodify(dir, ':~'))
    Files(dir)
enddef

export def Zoxide()
    if !executable('zoxide')
        notify.Error('zoxide is not installed')
        return
    endif
    fzf#run(fzf#wrap('zoxide', {
        source: 'zoxide query --list',
        sink: ZoxideSink,
        options: ['--prompt', 'Zoxide> ', '--scheme', 'path', '--no-sort',
            '--preview', executable('eza') ? 'eza --icons --color=always --group-directories-first {}' : 'ls {}'],
    }, 0))
enddef

# Byte range [start, end) of the content of the quoted string around the cursor on the current line, [] when the
# cursor is not inside one.
def StringAtCursor(): list<number>
    const line = getline('.')
    const cursor = col('.') - 1
    for quote in ['"', "'"]
        var start = stridx(line, quote)
        while start >= 0
            const stop = stridx(line, quote, start + 1)
            if stop < 0
                break
            endif
            if cursor >= start && cursor <= stop
                return [start + 1, stop]
            endif
            start = stridx(line, quote, stop + 1)
        endwhile
    endfor
    return []
enddef

def FilePathSink(visual: bool, lines: list<string>)
    if len(lines) < 2
        return
    endif
    const key = lines[0]
    const path = key == 'ctrl-a' ? fnamemodify(lines[1], ':p') : lines[1]
    if key == 'ctrl-y'
        setreg('+', path)
        notify.Info('Copied: ' .. path)
        return
    endif
    const span = visual ? [] : StringAtCursor()
    if !empty(span)
        # inside a string literal: the path replaces its content
        const line = getline('.')
        setline('.', strpart(line, 0, span[0]) .. path .. strpart(line, span[1]))
        cursor(line('.'), span[0] + len(path))
        return
    endif
    const saved = getreginfo('z')
    setreg('z', path, 'v')
    # P in visual mode replaces the selection and leaves the registers alone
    execute 'silent normal!' (visual ? 'gv"zP' : '"zp')
    setreg('z', saved)
enddef

# Pick a file of the working directory and put its path into the buffer: over the visual selection, over the
# content of the string literal under the cursor, or after the cursor.
export def FilePath()
    const visual = mode() =~# "^[vV\<C-v>]"
    if visual
        execute "normal! \<Esc>"
    endif
    fzf#run(fzf#wrap('filepath', fzf#vim#with_preview({
        source: FdFiles(getcwd(), true),
        'sink*': (lines) => FilePathSink(visual, lines),
        options: ['--prompt', 'Path> ', '--scheme', 'path', '--expect', 'ctrl-y,ctrl-a', '--bind', toggle_preview,
            '--header', 'enter: paste relative path   ctrl-a: paste absolute path   ctrl-y: copy'],
    }), 0))
enddef