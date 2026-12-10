vim9script
# Run and test (overseer.nvim in the Neovim config, same keys).
#
#   <leader>rr  run the current file          <leader>rl  run the last command again
#   <leader>rs  stop                          <leader>ro  show / hide the output
#   <leader>tt  test under the cursor         <leader>tf  tests of the file
#   <leader>ta  all tests                     <leader>tl  last test run again
#   <leader>ts  stop                          <leader>to  show / hide the output
#   <leader>tv  report: all tests (Java)      <leader>tO  output of the test under the cursor (Java)
#   <leader>tL  load the report of the last run (Java)
#
# In a Markdown buffer <leader>rr shows the text instead: as a page in the browser that follows the editing
# (autoload/modules/preview.vim, live-preview.nvim in the Neovim config).
#
# The output is a terminal window at the bottom (autoload/modules/runner.vim). Java tests go through the JUnit
# console launcher with the class path of jdtls (autoload/modules/java/run.vim); the other languages through
# vim-test, which knows pytest, go test, cargo, busted, jest, dotnet test, ...

import autoload 'utils/keys.vim'
import autoload 'modules/runner.vim'
import autoload 'modules/java/run.vim' as java
import autoload 'modules/java/report.vim'

Plug 'vim-test/vim-test', {'on': ['TestNearest', 'TestFile', 'TestSuite', 'TestLast', 'TestVisit']}
# the test command of vim-test runs in the output window
g:test#custom_strategies = {runner: (command) => runner.RunShell(command)}
g:test#strategy = 'runner'
g:test#echo_command = 0
if executable('cargo-nextest')
    g:test#rust#runner = 'cargonextest'
endif

# the page of the preview and its renderers: loaded and set up by the first preview
plug#('previm/previm', {on: []})

# {kind}: 'method', 'file' or 'all'.
def Test(kind: string)
    if &filetype ==# 'java'
        java.Test(kind, (spec) => runner.Run(spec))
        return
    endif
    execute {method: 'TestNearest', file: 'TestFile', all: 'TestSuite'}[kind]
enddef

keys.Group('<leader>r', 'code runner')
keys.Group('<leader>t', 'tests runner')
keys.Map('n', '<leader>rr', () => runner.RunCurrent(), 'Run Current')
keys.Map('n', '<leader>rl', () => runner.RunLast(), 'Re-Run Last')
keys.Map('n', '<leader>rs', () => runner.Stop(), 'Stop')
keys.Map('n', '<leader>ro', () => runner.ToggleOutput(), 'Toggle Output')
keys.Map('n', '<leader>tt', () => Test('method'), 'Run Current Test')
keys.Map('n', '<leader>tf', () => Test('file'), 'Run File Tests')
keys.Map('n', '<leader>ta', () => Test('all'), 'Run All Tests')
keys.Map('n', '<leader>tl', () => runner.RunLast(), 'Re-Run Last')
keys.Map('n', '<leader>ts', () => runner.Stop(), 'Stop')
keys.Map('n', '<leader>to', () => runner.ToggleOutput(), 'Toggle Test Output')
keys.Map('n', '<leader>tv', () => report.ShowTree(), 'Test Report')
keys.Map('n', '<leader>tO', () => report.ShowOutput(java.ClassName(), java.TestMethod()), 'Output of the Test under the Cursor')
keys.Map('n', '<leader>tL', () => report.Load(java.ModulePath(), true), 'Load Last Test Report')

# signs and report window of the test results (autoload/modules/java/report.vim)
def TestHighlights()
    highlight default link JavaTestPassedSign GreenSign
    highlight default link JavaTestFailedSign RedSign
    highlight default link JavaTestSkippedSign YellowSign
enddef
TestHighlights()
augroup TestHighlights
    autocmd!
    autocmd ColorScheme * TestHighlights()
augroup END