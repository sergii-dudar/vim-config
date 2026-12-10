vim9script
# A short list of files per working directory with direct keys to jump to them: what harpoon2 does in the Neovim
# config, same keys.
#
# • Add — add the current file to the list
# • Menu — edit the list in a small window: reorder or delete lines, <CR> opens the file, `q` closes
# • Select — open file number N of the list
# • Next — open the next file of the list (wraps around)
# • ToggleLast — go back to the list entry that was open before the current one
# • List — the files of the working directory, relative paths

import autoload 'utils/notify.vim'

const store_file = g:vim_data_dir .. '/harpoon.json'
const menu_max_height = 12

# {working directory: [relative path, ...]}, read once and written on every change
var store: dict<any> = {}
var loaded = false
var current_index = -1
var last_index = -1

def Load()
    if loaded
        return
    endif
    loaded = true
    if filereadable(store_file)
        try
            store = json_decode(readfile(store_file)->join("\n"))
        catch
            notify.Warn('Could not read ' .. store_file)
        endtry
    endif
enddef

def Save()
    if !isdirectory(g:vim_data_dir)
        mkdir(g:vim_data_dir, 'p', 0o700)
    endif
    writefile([json_encode(store)], store_file)
enddef

export def List(): list<string>
    Load()
    return get(store, getcwd(), [])->mapnew((_, file) => $'{file}')
enddef

def SetList(files: list<string>)
    Load()
    if empty(files)
        if store->has_key(getcwd())
            store->remove(getcwd())
        endif
    else
        store[getcwd()] = files
    endif
    Save()
enddef

def CurrentFile(): string
    return &buftype == '' ? expand('%:.') : ''
enddef

export def Add()
    const file = CurrentFile()
    if empty(file)
        notify.Warn('Harpoon: this buffer is not a file')
        return
    endif
    var files = List()
    if files->index(file) >= 0
        notify.Info($'Harpoon: already in the list ({files->index(file) + 1})')
        return
    endif
    files->add(file)
    SetList(files)
    notify.Info($'Harpoon: added as {len(files)}: {file}')
enddef

export def Select(number: number)
    const files = List()
    if number < 1 || number > len(files)
        notify.Warn($'Harpoon: no file {number}')
        return
    endif
    const previous = files->index(CurrentFile())
    if previous >= 0 && previous != number - 1
        last_index = previous
    elseif current_index >= 0 && current_index != number - 1
        last_index = current_index
    endif
    current_index = number - 1
    const file = files[number - 1]
    if fnamemodify(file, ':p') ==# expand('%:p')
        return
    endif
    execute 'edit' fnameescape(file)
enddef

export def Next()
    const files = List()
    if empty(files)
        notify.Warn('Harpoon: the list is empty')
        return
    endif
    const index = files->index(CurrentFile())
    Select((index < 0 ? current_index + 1 : index + 1) % len(files) + 1)
enddef

export def ToggleLast()
    if last_index >= 0
        Select(last_index + 1)
    endif
enddef

def MenuLines(): list<string>
    return getline(1, '$')->map((_, line) => trim(line))->filter((_, line) => !empty(line))
enddef

def MenuSync()
    SetList(MenuLines())
    setlocal nomodified
enddef

def MenuClose()
    MenuSync()
    close
enddef

def MenuOpen()
    const file = trim(getline('.'))
    MenuSync()
    close
    if !empty(file)
        Select(List()->index(file) + 1)
    endif
enddef

export def Menu()
    const files = List()
    const current = files->index(CurrentFile())
    execute $'botright :{min([max([len(files), 1]), menu_max_height])}new'
    setlocal buftype=acwrite bufhidden=wipe noswapfile nobuflisted nonumber norelativenumber signcolumn=no
    setlocal winfixheight cursorline
    silent! file harpoon://menu
    setline(1, files)
    setlocal nomodified
    if current >= 0
        cursor(current + 1, 1)
    endif
    nnoremap <buffer> <nowait> <silent> q <ScriptCmd>MenuClose()<CR>
    nnoremap <buffer> <nowait> <silent> <Esc> <ScriptCmd>MenuClose()<CR>
    nnoremap <buffer> <nowait> <silent> <CR> <ScriptCmd>MenuOpen()<CR>
    augroup HarpoonMenu
        autocmd! * <buffer>
        autocmd BufWriteCmd <buffer> MenuSync()
        autocmd BufLeave <buffer> ++once MenuSync()
    augroup END
enddef