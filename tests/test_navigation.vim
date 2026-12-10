vim9script
# autoload/utils/harpoon.vim, session.vim, project.vim, buffer.vim; the keys of the file tree; the path in the
# status line.

import autoload 'utils/harpoon.vim'
import autoload 'utils/session.vim'
import autoload 'utils/project.vim'
import autoload 'utils/buffer.vim'

def MakeFile(path: string, lines: list<string> = ['x'])
    mkdir(fnamemodify(path, ':h'), 'p')
    writefile(lines, path)
enddef

def TestHarpoon()
    for name in ['a.txt', 'b.txt', 'sub/c.txt']
        MakeFile(name)
    endfor
    g:Equal('empty list at first', [], harpoon.List())
    edit a.txt
    harpoon.Add()
    edit b.txt
    harpoon.Add()
    harpoon.Add()
    edit sub/c.txt
    harpoon.Add()
    g:Equal('files in the order they were added, no duplicate', ['a.txt', 'b.txt', 'sub/c.txt'], harpoon.List())
    g:Check('the list is stored', filereadable(g:vim_data_dir .. '/harpoon.json'))

    harpoon.Select(1)
    g:Equal('select 1', 'a.txt', expand('%:.'))
    harpoon.Next()
    g:Equal('next', 'b.txt', expand('%:.'))
    harpoon.Select(3)
    g:Equal('select 3', 'sub/c.txt', expand('%:.'))
    harpoon.ToggleLast()
    g:Equal('toggle last goes back', 'b.txt', expand('%:.'))
    harpoon.ToggleLast()
    g:Equal('toggle last again', 'sub/c.txt', expand('%:.'))
    harpoon.Next()
    g:Equal('next wraps around', 'a.txt', expand('%:.'))

    # the menu: an editable list
    harpoon.Menu()
    g:Equal('menu lists the files', ['a.txt', 'b.txt', 'sub/c.txt'], getline(1, '$'))
    g:Equal('menu cursor is on the current file', 1, line('.'))
    :2move 0
    :3delete
    execute "normal q"
    g:Equal('menu edits are saved on close', ['b.txt', 'a.txt'], harpoon.List())
    harpoon.Menu()
    execute "normal! 2G"
    execute "normal \<CR>"
    g:Equal('<CR> in the menu opens the file', 'a.txt', expand('%:.'))

    # another working directory has its own list
    const here = getcwd()
    mkdir('other')
    cd other
    g:Equal('list of another directory', [], harpoon.List())
    execute 'cd' fnameescape(here)
    g:Equal('list of the first directory again', ['b.txt', 'a.txt'], harpoon.List())
enddef

def TestSession()
    g:Equal('session file name', g:vim_state_dir .. '/sessions/%Users%me%project.vim', session.File('/Users/me/project'))

    silent! :%bwipeout!
    edit a.txt
    vsplit b.txt
    session.SaveOnExit()
    g:Check('not saved when this Vim does not own the session', !filereadable(session.File()))
    session.Track()
    # a special buffer must not end up in the session
    buffer.OpenScratchSplit(['scratch'])
    session.SaveOnExit()
    g:Check('saved after Track()', filereadable(session.File()))
    g:Equal('special windows are closed before saving', 2, winnr('$'))

    silent! :%bwipeout!
    g:Equal('everything closed', '', expand('%'))
    g:Check('Load() finds the session', session.Load())
    g:Equal('windows restored', 2, winnr('$'))
    g:Equal('buffers restored', ['a.txt', 'b.txt'], tabpagebuflist()->mapnew((_, buf) => bufname(buf))->sort())

    silent! :%bwipeout!
    delete(session.File())
    session.Track()
    session.SaveOnExit()
    g:Check('an empty Vim does not write a session', !filereadable(session.File()))
    session.Stop()
    edit a.txt
    session.SaveOnExit()
    g:Check('Stop(): no session on exit', !filereadable(session.File()))
enddef

def TestProject()
    const root = $TEST_TMP .. '/projects'
    MakeFile(root .. '/java/pom.xml')
    MakeFile(root .. '/rust/Cargo.toml')
    MakeFile(root .. '/plain/readme.txt')
    g:Equal('java project', 'java', project.Lang(root .. '/java'))
    g:Equal('rust project', 'rust', project.Lang(root .. '/rust'))
    g:Equal('no language', '', project.Lang(root .. '/plain'))
    g:Check('java excludes', project.Excludes(root .. '/java')->index('**/target/classes') >= 0)
    g:Equal('common excludes only', ['.git', '.idea'], project.Excludes(root .. '/plain'))

    mkdir(root .. '/repo/.git', 'p')
    MakeFile(root .. '/repo/src/main/App.java')
    g:Equal('git root of a file', resolve(root .. '/repo'), resolve(project.GitRoot(root .. '/repo/src/main/App.java')))
    g:Equal('git root of a directory', resolve(root .. '/repo'), resolve(project.GitRoot(root .. '/repo/src')))
    g:Equal('outside git', '', project.GitRoot('/'))
    # signs in the name of a directory that mean something to finddir()
    const odd = root .. "/feature#123 [x], 50% {a} $HOME it's"
    mkdir(odd .. '/.git', 'p')
    MakeFile(odd .. '/src/Main.java')
    g:Equal('git root with signs in its name', resolve(odd), resolve(project.GitRoot(odd .. '/src/Main.java')))
    # the .git file of a worktree inside a repository: the nearest one counts
    MakeFile(root .. '/repo/worktrees/wt/.git', ['gitdir: elsewhere'])
    MakeFile(root .. '/repo/worktrees/wt/a/b.txt')
    g:Equal('the .git file of a worktree', resolve(root .. '/repo/worktrees/wt'), resolve(project.GitRoot(root .. '/repo/worktrees/wt/a/b.txt')))
    g:Equal('a directory given with a slash at its end', resolve(root .. '/repo'), resolve(project.GitRoot(root .. '/repo/src/')))

    g:Check('no file argument', !project.HasFileArgs())
enddef

def TestBuffer()
    silent! :%bwipeout!
    edit a.txt
    edit b.txt
    vsplit
    const windows = winnr('$')
    buffer.Delete()
    g:Equal('Delete keeps the windows', windows, winnr('$'))
    g:Equal('Delete shows the other buffer', 'a.txt', expand('%:.'))
    g:Check('the buffer is gone', !buflisted('b.txt'))

    edit b.txt
    edit sub/c.txt
    buffer.DeleteOthers()
    g:Equal('DeleteOthers', ['sub/c.txt'], getbufinfo({buflisted: 1})->mapnew((_, buf) => fnamemodify(buf.name, ':.')))

    enew!
    setline(1, ['alpha beta', 'gamma'])
    execute "normal! 1G0wve\<Esc>"
    g:Equal('SelectedText: charwise', ['beta'], buffer.SelectedText())
    execute "normal! 1GVj\<Esc>"
    g:Equal('SelectedText: linewise', ['alpha beta', 'gamma'], buffer.SelectedText())
    enew!
enddef

# plugins/navigation.vim: the keys of the file tree
def TestTree()
    MakeFile('tree/one.txt')
    MakeFile('tree/sub/two.txt')
    edit tree/one.txt
    const editor = win_getid()
    execute 'Fern tree -drawer'
    # the tree is filled in the background
    var waited = 0
    while &filetype !=# 'fern' && waited < 3000
        sleep 20m
        waited += 20
    endwhile
    g:Equal('the tree is open', 'fern', &filetype)
    # <C-h/j/k/l> move between windows and tmux panes: the tree must not keep them for itself (fern has them
    # for the parent directory, marks and redraw), or it could not be left with these keys
    g:Equal('<C-h> <C-j> <C-k> <C-l> are not keys of the tree', [0, 0, 0, 0],
        ['<C-h>', '<C-j>', '<C-k>', '<C-l>']->mapnew((_, key) => get(maparg(key, 'n', false, true), 'buffer', 0)))
    g:Check('they move between windows there too', maparg('<C-h>', 'n') =~# 'TmuxNavigateLeft' && maparg('<C-l>', 'n') =~# 'TmuxNavigateRight')
    g:Equal('the keys of the tree itself are there', [1, 1], ['<BS>', 'l']->mapnew((_, key) => get(maparg(key, 'n', false, true), 'buffer', 0)))

    # the mouse: a double click opens or closes a directory and opens a file (the tree works in the background)
    const tree = win_getid()
    const Shows = (name: string): bool => getline(1, '$')->indexof((_, line) => line =~# name) >= 0
    g:Check('the tree lists the directory and the file', g:WaitFor(() => Shows('sub') && Shows('one\.txt'), 3000))
    g:Check('a closed directory hides what is in it', !Shows('two\.txt'))
    search('sub', 'w')
    execute "normal \<2-LeftMouse>"
    g:Check('a double click opens a directory', g:WaitFor(() => Shows('two\.txt'), 3000))
    g:Equal('and the cursor stays on it', true, getline('.') =~# 'sub')
    execute "normal \<2-LeftMouse>"
    g:Check('another one closes it', g:WaitFor(() => !Shows('two\.txt'), 3000))
    # another file in the window beside the tree, then the click in the tree
    win_gotoid(editor)
    MakeFile('tree/other.txt')
    edit tree/other.txt
    win_gotoid(tree)
    search('one\.txt', 'w')
    execute "normal \<2-LeftMouse>"
    g:Check('a double click on a file opens it in the window beside the tree',
        g:WaitFor(() => win_getid() == editor && expand('%:t') ==# 'one.txt', 3000))
    win_gotoid(tree)
    g:Equal('more clicks in a row select nothing in the tree', ['<Nop>', '<Nop>'],
        ['<3-LeftMouse>', '<4-LeftMouse>']->mapnew((_, key) => maparg(key, 'n')))
    close
    enew!
enddef

# autoload/ui/statusline.vim: the path of the buffer is worked out once per name of the buffer, and that name
# follows the working directory.
def TestStatusLine()
    const start = getcwd()
    const root = start .. '/statusline'
    MakeFile(root .. '/dir/a.txt')
    execute 'cd' fnameescape(root)
    edit dir/a.txt
    const Path = (): string => ui#statusline#FilePath()->substitute('^\S\+\s', '', '')
    g:Equal('the path from the working directory', 'dir/a.txt', Path())
    g:Equal('asked again: the same', 'dir/a.txt', Path())
    execute 'cd' fnameescape(root .. '/dir')
    g:Equal('it follows the working directory', 'a.txt', Path())
    execute 'lcd' fnameescape(root)
    g:Equal('also the one of a window', 'dir/a.txt', Path())
    split
    execute 'lcd' fnameescape(root .. '/dir')
    g:Equal('each window by its own directory', 'a.txt', Path())
    wincmd p
    g:Equal('and back', 'dir/a.txt', Path())
    only
    setline(1, 'changed')
    g:Equal('the mark of a modified buffer is not part of what is kept', 'dir/a.txt ●', Path())
    setlocal nomodified
    silent file dir/b.txt
    g:Equal('a buffer that gets another name', 'dir/b.txt', Path())
    enew!
    g:Equal('no name', '[No Name]', ui#statusline#FilePath())
    execute 'cd' fnameescape(start)
enddef

def Test()
    TestHarpoon()
    TestSession()
    TestProject()
    TestBuffer()
    TestTree()
    TestStatusLine()
enddef

g:RunTest(Test)