vim9script
# Notifications: a short popup in the top right corner, like vim.notify with Snacks.notifier in the Neovim config.
#
# • Info / Warn / Error — show a notification
# • History — the notifications of this session, newest last (:Notifications)

const levels = {
    info: {title: ' Info ', highlight: 'MoreMsg', time: 3000},
    warn: {title: ' Warning ', highlight: 'WarningMsg', time: 5000},
    error: {title: ' Error ', highlight: 'ErrorMsg', time: 8000},
}
const max_history = 200
const max_width = 80

var history: list<string> = []
var active: list<number> = []

# The first screen line below the notifications that are still on screen, so that a new one does not cover them.
def FreeLine(): number
    active->filter((_, id) => !empty(popup_getpos(id)))
    var line = 2
    for id in active
        const pos = popup_getpos(id)
        line = max([line, pos.line + pos.height])
    endfor
    return line
enddef

def Show(level: string, message: string)
    history->add($'{strftime("%H:%M:%S")} [{level}] {message}')
    if len(history) > max_history
        history->remove(0, len(history) - max_history - 1)
    endif

    # no screen to draw on (-es, tests): the message alone
    if !has('popupwin') || mode(1) =~# '^c[ve]'
        echomsg message
        return
    endif
    const style = levels[level]
    active->add(popup_notification(message->split("\n"), {
        pos: 'topright',
        line: FreeLine(),
        col: &columns - 1,
        minwidth: 20,
        maxwidth: max_width,
        time: style.time,
        title: style.title,
        highlight: 'Normal',
        border: [],
        borderchars: ['─', '│', '─', '│', '╭', '╮', '╯', '╰'],
        borderhighlight: [style.highlight],
        padding: [0, 1, 0, 1],
        zindex: 300,
    }))
enddef

export def Info(message: string)
    Show('info', message)
enddef

export def Warn(message: string)
    Show('warn', message)
enddef

export def Error(message: string)
    Show('error', message)
enddef

export def History(): list<string>
    return copy(history)
enddef