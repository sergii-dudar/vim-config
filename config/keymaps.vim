vim9script
# Global keymaps: lua/config/keymaps.lua of the Neovim config plus the LazyVim defaults it builds on.
# Plugin keys are in plugins/<area>.vim next to the plugin they belong to.

import autoload 'utils/keys.vim'
import autoload 'utils/actions.vim'
import autoload 'utils/buffer.vim'
import autoload 'utils/toggle.vim'
import autoload 'utils/terminal.vim'
import autoload 'utils/session.vim'
import autoload 'utils/diff.vim'
import autoload 'utils/json.vim'
import autoload 'utils/decode.vim'
import autoload 'utils/project.vim'

const Map = keys.Map

# --- movement -----------------------------------------------------------------------------------------------
# by screen line when no count is given (wrapped lines)
Map('nx', 'j', "v:count == 0 ? 'gj' : 'j'", 'Down', {expr: true})
Map('nx', '<Down>', "v:count == 0 ? 'gj' : 'j'", 'Down', {expr: true})
Map('nx', 'k', "v:count == 0 ? 'gk' : 'k'", 'Up', {expr: true})
Map('nx', '<Up>', "v:count == 0 ? 'gk' : 'k'", 'Up', {expr: true})

Map('nx', 'K', '8kzz', '8 lines up')
Map('nx', 'J', '8jzz', '8 lines down')
Map('nx', 'H', '^', 'First non-blank of the line')
Map('nx', 'L', '$', 'End of the line')
Map('n', '<leader>J', '<Cmd>join<CR>', 'Join with next line')

# keep the cursor in the middle of the screen
Map('n', '<C-u>', '<C-u>zz')
Map('n', '<C-d>', '<C-d>zz')
Map('n', 'n', 'nzz')
Map('n', 'N', 'Nzz')

# in insert mode: step over a bracket or quote without leaving it
Map('i', '<C-l>', '<Right>')
Map('i', '<C-h>', '<Left>')

# horizontal scrolling with the mouse
Map('n', '<S-ScrollWheelUp>', '5zh')
Map('n', '<S-ScrollWheelDown>', '5zl')

# --- search -------------------------------------------------------------------------------------------------
Map('n', '<Esc>', '<Cmd>nohlsearch<CR>', 'Clear search highlight')
Map('n', '<leader>ur', '<Cmd>nohlsearch<Bar>diffupdate<Bar>redraw!<CR>', 'Redraw / Clear hlsearch / Diff Update')
Map('n', 'g/', () => actions.SearchClipboard(), 'Search clipboard (slash-escaped)')
Map('x', '<leader>R', () => actions.ReplaceSelectionPrompt(), 'Replace with prompt')

# --- editing ------------------------------------------------------------------------------------------------
# no macro recording: `q` is the close key of many windows
Map('n', 'q', '<Nop>')
Map('n', '<C-a>', 'gg<S-v>G', 'Select all')
Map('ixns', '<C-s>', '<Cmd>wall<CR><Esc>', 'Save All Files')

# replace the selection with the default register without yanking it
Map('x', '<leader>p', '"_dP', 'Replace selected from default register')
# paste the last yank (register 0 is not overwritten by deletions)
Map('i', '<C-r>', '<C-r>0')

# move lines (Alt+j / Alt+k) and indent (Alt+h / Alt+l)
Map('n', '<M-j>', "<Cmd>execute 'move .+' .. v:count1<CR>==", 'Move Down')
Map('n', '<M-k>', "<Cmd>execute 'move .-' .. (v:count1 + 1)<CR>==", 'Move Up')
Map('i', '<M-j>', '<Esc><Cmd>move .+1<CR>==gi', 'Move Down')
Map('i', '<M-k>', '<Esc><Cmd>move .-2<CR>==gi', 'Move Up')
Map('x', '<M-j>', ":<C-u>execute \"'<,'>move '>+\" .. v:count1<CR>gv=gv", 'Move Down')
Map('x', '<M-k>', ":<C-u>execute \"'<,'>move '<-\" .. (v:count1 + 1)<CR>gv=gv", 'Move Up')
Map('n', '<M-h>', '<<', 'Indent less')
Map('n', '<M-l>', '>>', 'Indent more')
Map('x', '<M-h>', '<gv', 'Indent less')
Map('x', '<M-l>', '>gv', 'Indent more')

# keep the selection when indenting
Map('x', '<', '<gv')
Map('x', '>', '>gv')

# undo break points while typing
Map('i', ',', '<C-g>u,')
Map('i', '.', '<C-g>u.')
Map('i', ';', '<C-g>u;')

# comment lines below / above (the `gc` operator itself is the built-in comment package)
Map('n', 'gco', 'o<Esc>Vcx<Esc><Cmd>normal gcc<CR>fxa<BS>', 'Add Comment Below')
Map('n', 'gcO', 'O<Esc>Vcx<Esc><Cmd>normal gcc<CR>fxa<BS>', 'Add Comment Above')

Map('n', '<leader>K', '<Cmd>normal! K<CR>', 'Keywordprg')

# --- windows ------------------------------------------------------------------------------------------------
Map('n', '<leader><Bslash>', '<Cmd>vsplit<Bar>wincmd l<CR>', 'VSplit')
Map('n', '<leader><Bar>', '<Cmd>split<Bar>wincmd j<CR>', 'HSplit')
Map('n', '<C-w>]', '<Cmd>resize +20<CR>', 'Increase height')
Map('n', '<C-w>[', '<Cmd>resize -20<CR>', 'Decrease height')
Map('n', '<C-w>.', '<Cmd>vertical resize +20<CR>', 'Increase width')
Map('n', '<C-w>,', '<Cmd>vertical resize -20<CR>', 'Decrease width')
Map('n', '<C-Up>', '<Cmd>resize +2<CR>', 'Increase Window Height')
Map('n', '<C-Down>', '<Cmd>resize -2<CR>', 'Decrease Window Height')
Map('n', '<C-Left>', '<Cmd>vertical resize -2<CR>', 'Decrease Window Width')
Map('n', '<C-Right>', '<Cmd>vertical resize +2<CR>', 'Increase Window Width')
Map('n', '<leader>zz', () => toggle.Zoom(), 'Toggle Zoom')
Map('n', '<leader>wm', () => toggle.Zoom(), 'Toggle Zoom')

# --- buffers ------------------------------------------------------------------------------------------------
Map('n', '[b', '<Cmd>bprevious<CR>', 'Prev Buffer')
Map('n', ']b', '<Cmd>bnext<CR>', 'Next Buffer')
Map('n', '<leader>bb', '<Cmd>edit #<CR>', 'Switch to Other Buffer')
Map('n', '<leader>`', '<Cmd>edit #<CR>', 'Switch to Other Buffer')
Map('n', '<leader>bd', () => buffer.Delete(), 'Delete Buffer')
Map('n', '<leader>bo', () => buffer.DeleteOthers(), 'Delete Other Buffers')
Map('n', '<leader>bD', '<Cmd>bdelete<CR>', 'Delete Buffer and Window')
Map('n', '<leader>fn', '<Cmd>enew<CR>', 'New File')

# --- tabs ---------------------------------------------------------------------------------------------------
Map('n', '<leader><Tab>l', '<Cmd>tablast<CR>', 'Last Tab')
Map('n', '<leader><Tab>o', '<Cmd>tabonly<CR>', 'Close Other Tabs')
Map('n', '<leader><Tab>f', '<Cmd>tabfirst<CR>', 'First Tab')
Map('n', '<leader><Tab><Tab>', '<Cmd>tabnew<CR>', 'New Tab')
Map('n', '<leader><Tab>]', '<Cmd>tabnext<CR>', 'Next Tab')
Map('n', '<leader><Tab>d', '<Cmd>tabclose<CR>', 'Close Tab')
Map('n', '<leader><Tab>[', '<Cmd>tabprevious<CR>', 'Previous Tab')

# --- quickfix -----------------------------------------------------------------------------------------------
Map('n', '[q', '<Cmd>cprevious<CR>', 'Previous Quickfix')
Map('n', ']q', '<Cmd>cnext<CR>', 'Next Quickfix')
Map('n', '<leader>xq', () => {
    execute getqflist({winid: 0}).winid > 0 ? 'cclose' : 'botright copen'
}, 'Quickfix List')
Map('n', '<leader>xl', () => {
    execute getloclist(0, {winid: 0}).winid > 0 ? 'lclose' : 'silent! lopen'
}, 'Location List')
Map('n', '<leader>xQ', '<Cmd>botright copen<CR>', 'Quickfix List (open)')
Map('n', '<leader>xL', '<Cmd>lopen<CR>', 'Location List (open)')

# --- terminal -----------------------------------------------------------------------------------------------
# The keys inside a terminal window (<Esc><Esc>, <C-/>, window moves) are set per terminal in
# config/autocmds.vim: as global terminal mappings they would also act inside the fzf and lazygit popups.
Map('n', '<C-/>', () => terminal.Toggle(), 'Terminal')
Map('n', '<C-_>', () => terminal.Toggle(), 'Terminal')
Map('n', '<leader>ft', () => terminal.Toggle(project.GitRoot()), 'Terminal (Root Dir)')
Map('n', '<leader>fT', () => terminal.Toggle(), 'Terminal (cwd)')

# --- quit, sessions -----------------------------------------------------------------------------------------
Map('n', '<leader>qq', '<Cmd>quit<CR>', 'Quit')
Map('n', '<leader>qQ', '<Cmd>quitall<CR>', 'Quit All')
Map('n', '<leader>qs', () => session.Load(), 'Restore Session')
Map('n', '<leader>ql', () => session.LoadLast(), 'Restore Last Session')
Map('n', '<leader>qd', () => session.Stop(), "Don't Save Current Session")

# --- toggles ------------------------------------------------------------------------------------------------
Map('n', '<leader>us', () => toggle.Option('spell', 'Spelling'), 'Toggle Spelling')
Map('n', '<leader>uw', () => toggle.Option('wrap', 'Wrap'), 'Toggle Wrap')
Map('n', '<leader>uL', () => toggle.Option('relativenumber', 'Relative Number'), 'Toggle Relative Number')
Map('n', '<leader>ul', () => toggle.LineNumbers(), 'Toggle Line Numbers')
Map('n', '<leader>uc', () => toggle.OptionValue('conceallevel', 2, 0, 'Conceal Level'), 'Toggle Conceal Level')
Map('n', '<leader>ub', () => toggle.OptionValue('background', 'dark', 'light', 'Background'), 'Toggle Background')

# --- notes, cheat sheet, plugins ----------------------------------------------------------------------------
Map('n', '<leader>??', () => actions.OpenCheatSheet(), 'Personal Vim Cheat Sheet')
Map('n', '<leader>N', () => actions.OpenCwdNotes(), 'CWD Scratch Notes')
Map('n', '<leader>S', () => actions.OpenCwdNotes(expand('%:e')), 'Scratch Buffer (file type of this buffer)')
Map('n', '<leader>n', '<Cmd>Notifications<CR>', 'Notification History')
Map('n', '<leader>l', '<Cmd>PlugStatus<CR>', 'Plugins')

# --- copy paths ---------------------------------------------------------------------------------------------
Map('n', '<leader>yf', () => actions.CopyFilePath(':.'), 'Copy relative file path')
Map('n', '<leader>yF', () => actions.CopyFilePath(':p'), 'Copy absolute file path')
Map('n', '<leader>yp', () => actions.CopyFilePathWithPosition(':p'), 'Copy absolute file path with position')
Map('x', '<leader>yp', () => actions.CopyFilePathWithPosition(':p', true), 'Copy absolute file path with selection position')
Map('n', '<leader>yP', () => actions.CopyFilePathWithPosition(':.'), 'Copy relative file path with position')
Map('x', '<leader>yP', () => actions.CopyFilePathWithPosition(':.', true), 'Copy relative file path with selection position')
Map('x', '<leader>yc', () => actions.CopySelectionWithReference(), 'Copy selection with reference (AI prompt)')
Map('n', '<leader>yn', () => actions.CopyFileName('%:t:r'), 'Copy file name without ext')
Map('n', '<leader>yN', () => actions.CopyFileName('%:t'), 'Copy file name')

# --- convert ------------------------------------------------------------------------------------------------
Map('n', '<leader>Cjn', () => json.NormalizeBuffer(), 'Convert json to normalized')
Map('x', '<leader>Cjn', () => {
    execute "normal! \<Esc>"
    json.NormalizeSelection()
}, 'Convert selected json to normalized')
Map('x', '<leader>Cjb', () => decode.DecodeSelection(), 'Decode selected base64 or JWT')

# compare with pasted content in a new tab (the right side is an empty scratch buffer: paste there, `q` closes)
Map('n', '<leader>Cd', () => diff.WithClipboard(), 'Diff buffer with pasted content')
Map('x', '<leader>Cd', () => diff.SelectionWithClipboard(), 'Diff selection with pasted content (:w writes back)')