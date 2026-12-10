vim9script
# Components of the status line (lightline, configured in plugins/ui.vim). They run on every redraw of the status
# line, so each of them only reads values that are already there.
#
# • GitBranch — current branch (from vim-fugitive, no process is started)
# • RootDir — name of the working directory
# • FilePath — icon, path relative to the working directory (worked out once per name of the buffer), modified /
#   read-only marks
# • Hunks — added / changed / removed line counts of the buffer (vim-gitgutter)
# • Diagnostics — error / warning / info / hint counts of the buffer (language servers)
# • Lsp — names of the language servers of the buffer
# • FileType — file type of the buffer
# • Zoom — marks a window zoomed with <leader>zz

import autoload 'utils/langserver.vim'

const special_names = {
    fern: '󰙅 Explorer',
    qf: '󰁨 Quickfix',
    help: '󰋖 Help',
    undotree: '󰕌 Undo tree',
    fugitive: '󰊢 Git',
    fugitiveblame: '󰊢 Blame',
    dbui: '󰆼 Databases',
    'vim-plug': '󰏖 Plugins',
}

var has_nerdfont = true

export def GitBranch(): string
    if !exists('*g:FugitiveHead') || winwidth(0) < 70
        return ''
    endif
    const branch = g:FugitiveHead(7)
    return empty(branch) ? '' : "\ue0a0 " .. branch
enddef

export def RootDir(): string
    return winwidth(0) < 100 ? '' : '󱉭 ' .. fnamemodify(getcwd(), ':t')
enddef

# File type icon of the current buffer (vim-nerdfont), looked up once per buffer name.
def Icon(): string
    const name = expand('%:t')
    if get(b:, 'statusline_icon_for', '') !=# name
        b:statusline_icon_for = name
        b:statusline_icon = ''
        if has_nerdfont
            try
                b:statusline_icon = nerdfont#find(name) .. ' '
            catch
                # the plugin is not installed: do not ask again
                has_nerdfont = false
            endtry
        endif
    endif
    return b:statusline_icon
enddef

# The class of a jdtls class file buffer: jdt://contents/<jar or module>/<package>/<Class>.class?=... becomes
# "<package>.<Class> (<jar>)".
def ClassFileLabel(uri: string): string
    const parts = matchlist(uri, '^jdt://contents/\([^/]*\)/\([^/]*\)/\([^/?]*\)\.\%(class\|java\)')
    if empty(parts)
        return 'class file'
    endif
    return $"\ue256 {parts[2]}.{parts[3]} ({parts[1]})"
enddef

# The path of the buffer as the status line shows it: relative to the working directory, else from the home
# directory. To work it out Vim asks the system (it changes into the directory of the file and back): more than
# all the other components take together. So it is worked out once per name of the buffer. Vim keeps that name
# relative to the working directory, whichever window or tab the directory belongs to: the name changes
# whenever the path would.
def RelativePath(): string
    const name = bufname()
    if get(b:, 'statusline_path_for', '') !=# name || !exists('b:statusline_path')
        b:statusline_path_for = name
        b:statusline_path = expand('%:~:.')
    endif
    return b:statusline_path
enddef

export def FilePath(): string
    if special_names->has_key(&filetype)
        return special_names[&filetype]
    endif
    if &buftype == 'terminal'
        return "\uf489 Terminal"
    endif
    if bufname() =~# '^jdt://'
        return ClassFileLabel(bufname())
    endif
    const path = RelativePath()
    if empty(path)
        return '[No Name]'
    endif
    const marks = (&modified ? ' ●' : '') .. (&readonly || !&modifiable ? " \uf023" : '')
    const icon = &buftype == '' ? Icon() : ''
    # room for the other components: shorten the directories first
    const narrow = strwidth(icon .. path) > winwidth(0) - 45
    return icon .. (narrow ? pathshorten(path) : path) .. marks
enddef

export def Hunks(): string
    if !exists('*g:GitGutterGetHunkSummary') || winwidth(0) < 100
        return ''
    endif
    const [added, modified, removed] = g:GitGutterGetHunkSummary()
    var parts: list<string> = []
    if added > 0
        parts->add($'+{added}')
    endif
    if modified > 0
        parts->add($'~{modified}')
    endif
    if removed > 0
        parts->add($'-{removed}')
    endif
    return parts->join(' ')
enddef

# Nerd Font fa-times_circle, fa-warning, fa-info_circle, fa-lightbulb_o: the signs of the diagnostics.
const diagnostic_icons = [['Error', "\uf057"], ['Warn', "\uf071"], ['Info', "\uf05a"], ['Hint', "\uf0eb"]]

export def Diagnostics(): string
    const counts = langserver.DiagnosticCounts()
    var parts: list<string> = []
    for [severity, icon] in diagnostic_icons
        if get(counts, severity, 0) > 0
            parts->add($'{icon} {counts[severity]}')
        endif
    endfor
    return parts->join(' ')
enddef

export def Lsp(): string
    if winwidth(0) < 110
        return ''
    endif
    const names = langserver.Names()
    return empty(names) ? '' : "\uf085 " .. names
enddef

export def FileType(): string
    return winwidth(0) < 80 || special_names->has_key(&filetype) ? '' : &filetype
enddef

export def Zoom(): string
    return get(t:, 'zoomed', false) ? '󰊓 ZOOM' : ''
enddef