vim9script
# Debugger: vimspector (nvim-dap + dap-ui in the Neovim config), the same function keys.
#
#   <F1>  toggle breakpoint      <F2>  conditional breakpoint     <F4>  evaluate under the cursor / selection
#   <F6>  step out               <F7>  step into                  <F8>  step over
#   <F9>  start / continue       <F10> run to cursor              <F12> end the session, close the debugger
#   <leader>rd  debug the current file                            <leader>du  close the debugger windows
#   <leader>td  debug the test under the cursor (Java)            <leader>tF  debug the tests of the file (Java)
#
# Needs a Vim with +python3 (Homebrew's vim). The plugin is loaded on the first debug key.

import autoload 'utils/keys.vim'
import autoload 'modules/debug.vim'

# `has('python3')` would load the Python library right here (3-12 ms at every start): that check is left to the
# first debug key (debug.Available()).
if has('python3_compiled')
    # the function behind the :Plug command: a command cannot be continued over several lines
    plug#('puremourning/vimspector', {on: [
        '<Plug>VimspectorToggleBreakpoint', '<Plug>VimspectorToggleConditionalBreakpoint',
        '<Plug>VimspectorBalloonEval', '<Plug>VimspectorStepOut', '<Plug>VimspectorStepInto',
        '<Plug>VimspectorStepOver', '<Plug>VimspectorContinue', '<Plug>VimspectorRunToCursor',
        'VimspectorReset', 'VimspectorBreakpoints', 'VimspectorWatch', 'VimspectorEval',
    ]})
    # no key set of the plugin: the keys are the ones below
    g:vimspector_enable_mappings = ''
    # Adapters come from Mason's directory (autoload/modules/debug.vim), not from vimspector's own installer.
    # They are looked up when the plugin is loaded (the first debug key), not at start.
    autocmd User vimspector {
        g:vimspector_adapters = debug.Adapters()
        g:vimspector_configurations = debug.Configurations()
    }
    g:vimspector_sidebar_width = 50
    g:vimspector_bottombar_height = 10
endif

keys.Map('n', '<F1>', '<Plug>VimspectorToggleBreakpoint', 'Toggle Breakpoint', {remap: true})
keys.Map('n', '<F2>', '<Plug>VimspectorToggleConditionalBreakpoint', 'Breakpoint Condition', {remap: true})
keys.Map('nx', '<F4>', '<Plug>VimspectorBalloonEval', 'Eval', {remap: true})
keys.Map('n', '<F6>', '<Plug>VimspectorStepOut', 'Step Out', {remap: true})
keys.Map('n', '<F7>', '<Plug>VimspectorStepInto', 'Step Into', {remap: true})
keys.Map('n', '<F8>', '<Plug>VimspectorStepOver', 'Step Over', {remap: true})
keys.Map('n', '<F9>', '<Plug>VimspectorContinue', 'Run/Continue', {remap: true})
keys.Map('n', '<F10>', '<Plug>VimspectorRunToCursor', 'Run to Cursor', {remap: true})
keys.Map('n', '<F12>', () => debug.Close(), 'Terminate, close the debugger')
keys.Map('n', '<leader>rd', () => debug.DebugCurrent(), 'Debug Current')
keys.Map('n', '<leader>td', () => debug.DebugTest('method'), 'Debug Current Test')
keys.Map('n', '<leader>tF', () => debug.DebugTest('file'), 'Debug File Tests')
keys.Map('n', '<leader>du', () => debug.Close(), 'Close the debugger')
keys.Map('n', '<leader>dE', '<Plug>VimspectorBalloonEval', 'Eval', {remap: true})