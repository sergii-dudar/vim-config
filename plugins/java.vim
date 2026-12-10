vim9script
# Java: jdtls and the keys around it (lua/plugins/editor/java/ in the Neovim config).
#
# The server is registered only when Vim was started inside a Java project (autoload/modules/java/jdtls.vim
# finds the root); it starts with the first Java file. No plugin: the LSP client is yegappan/lsp, the jdtls
# specifics are own code.
#
#   <leader>jc…  compile                      <leader>jd…  restart, update the build configuration, wipe
#   <leader>cx…  extract variable / constant / method (visual mode: of the selection)
#   <leader>ci   add all missing imports      <leader>ce   method body: block <-> expression
#   <leader>cc   the first fitting quick fix of the line
#   <leader>cR   rename the class with its file           :JavaMove {path}  move it to another package
#   <leader>jt…  stack traces into the quickfix list (autoload/modules/java/trace.vim)
#   <leader>j,   find a file in the sources of the dependencies   <leader>j/  grep in them   <leader>jw  the word
#   <leader>je   open the sources of one dependency in the file tree       :DepSearchReset
#   <leader>ji   static import for the word under the cursor       <leader>jI  the same with a picker
#   MapStruct: completion of the paths in @Mapping strings of *Mapper.java; :MapStructStatus / Restart / Stop
#   Spring Boot: its language server beside jdtls in a Spring Boot project (autoload/modules/java/springboot.vim)
#   :FileTemplate  templates for new files (autoload/modules/java/template.vim)
#
# Run, test and debug keys are in plugins/runner.vim and plugins/debug.vim.

import autoload 'utils/keys.vim'
import autoload 'modules/java/jdtls.vim'
import autoload 'modules/java/trace.vim'
import autoload 'modules/java/template.vim'
import autoload 'modules/java/snippets.vim'
import autoload 'modules/java/move.vim'
import autoload 'modules/java/deps.vim'
import autoload 'modules/java/staticimport.vim'
import autoload 'modules/java/mapstruct.vim'
import autoload 'utils/completion.vim'
import autoload 'modules/java/springboot.vim'

# set when the Spring Boot language server is registered
var spring_boot_project = false

augroup JavaConfig
    autocmd!
    autocmd User LspSetup {
        # not a constant: the LSP plugin completes the definition in place
        var server = jdtls.Server()
        if !empty(server)
            g:LspAddServer([server])
            jdtls.Setup()
            # the Spring Boot language server, after jdtls: jdtls stays the first server of a Java buffer
            if springboot.Enabled()
                var spring_server = springboot.Server()
                g:LspAddServer([spring_server])
                spring_boot_project = true
            endif
        endif
    }
    # application.yml / application.properties of a Spring Boot project: a file type of their own, named like
    # the language id the Spring server expects (ftplugin/ makes them behave as YAML / properties). This is
    # defined before the file type detection of Vim, which then leaves the file type alone.
    autocmd BufRead,BufNewFile application*.yml,application*.yaml,bootstrap*.yml,bootstrap*.yaml,application*.properties,bootstrap*.properties {
        if !empty(jdtls.Root()) && !jdtls.IsOutside(expand('<afile>:p')) && springboot.Enabled()
            execute 'setlocal filetype=' .. springboot.ConfigFileType(expand('<afile>:p'))
        endif
    }
    # A Java file of another project must not be sent to the jdtls of this one. The second name keeps the Java
    # syntax and file type plugin, but no language server is registered for it.
    autocmd FileType java {
        if !empty(jdtls.Root()) && jdtls.IsOutside(expand('<afile>:p'))
            setlocal filetype=java.outside
        endif
    }
    # a new, empty Java file gets its package line and a type that fits its name and package
    autocmd FileType java {
        if line('$') == 1 && empty(getline(1))
            template.OnFileType(str2nr(expand('<abuf>')))
        endif
    }
    # the imports of the Java snippets of this config (snippets/java.json)
    autocmd CompleteDone *.java if !empty(v:completed_item) | snippets.OnCompleteDone(v:completed_item) | endif
    # vim-plug says so when vim-vsnip is loaded (with the first insert)
    autocmd User vim-vsnip snippets.RegisterVariables()
    # MapStruct: the paths in @Mapping(target = "…", source = "…") of a mapper are completed from the types of
    # its method (autoload/modules/java/mapstruct.vim): a source of the completion menu, the first one of such
    # a buffer. The menu also opens right after the quote that begins a path.
    autocmd TextChangedI *Mapper.java mapstruct.OnTextChanged()
    # after the generic LSP keys of plugins/lsp.vim: gd and friends also go into the classes of libraries
    autocmd User LspAttached {
        if &filetype ==# 'java'
            jdtls.OnAttach()
            if expand('%:t') =~# 'Mapper\.java$'
                &l:complete = completion.Sources(true, ['Fmodules#java#mapstruct#Source'])
            endif
        endif
        if spring_boot_project
            # what one of the two servers wanted of the other before that one was up
            springboot.OnJdtlsReady()
            springboot.OnServerAttached()
        endif
    }
    # the source of a library class, served by jdtls
    autocmd BufReadCmd jdt://* jdtls.ReadClassFile()
augroup END

# :FileTemplate [name] [choice] puts another template into an empty Java buffer; without a name: a menu
command! -nargs=* -complete=customlist,modules#java#template#Complete FileTemplate template.Command(<f-args>)

keys.Group('<leader>j', 'java')
keys.Group('<leader>jc', 'jdtls code / compile')
keys.Group('<leader>jd', 'jdtls data control')
keys.Map('n', '<leader>jcc', () => jdtls.Compile(), 'JDTLS Compile')
keys.Map('n', '<leader>jci', () => jdtls.Compile(), 'JDTLS [C]ompile [I]ncremental')
keys.Map('n', '<leader>jcf', () => jdtls.Compile(true), 'JDTLS [C]ompile [F]ull')
keys.Map('n', '<leader>jdr', () => jdtls.Restart(), 'JDTLS [R]estart')
keys.Map('n', '<leader>jdu', () => jdtls.UpdateProjectConfig(), 'JDTLS Update Config [module of current buf / pom.xml]')
keys.Map('n', '<leader>jdU', () => jdtls.UpdateProjectConfig(true), 'JDTLS Update Config [all modules]')
keys.Map('n', '<leader>jdf', () => jdtls.WipeDataAndRestart(), 'JDTLS Wipe Data and [F]ull Restart')

# refactorings and fixes of jdtls by key (the full list: <leader>ca, in visual mode for the selection)
keys.Group('<leader>cx', 'extract')
keys.Map('n', '<leader>cxv', () => jdtls.Extract('variable'), 'Extract Variable')
keys.Map('x', '<leader>cxv', () => jdtls.Extract('variable', true), 'Extract Variable')
keys.Map('n', '<leader>cxc', () => jdtls.Extract('constant'), 'Extract Constant')
keys.Map('x', '<leader>cxc', () => jdtls.Extract('constant', true), 'Extract Constant')
keys.Map('x', '<leader>cxm', () => jdtls.Extract('method', true), 'Extract Method')
keys.Map('n', '<leader>ci', () => jdtls.LineAction('imports'), 'Resolve imports [jdtls]')
keys.Map('n', '<leader>ce', () => jdtls.LineAction('body'), 'Toggle method body block/expression [jdtls]')
keys.Map('n', '<leader>cc', () => jdtls.LineAction('context'), 'Context Apply First Code Action [jdtls]')
# rename and move with the package, the imports and the references following (autoload/modules/java/move.vim)
keys.Map('n', '<leader>cR', () => move.RenameCurrent(), 'Rename File (Java)')
command! -nargs=1 -complete=file JavaMove move.Command(<q-args>)

# the sources of the dependencies (autoload/modules/java/deps.vim)
keys.Map('n', '<leader>j,', () => deps.Files(), 'Find File in Dependencies')
keys.Map('n', '<leader>j/', () => deps.Grep(), 'Grep in Dependencies')
keys.Map('n', '<leader>jw', () => deps.GrepWord(), 'Grep Word (cword) in Dependencies')
keys.Map('n', '<leader>je', () => deps.Explore(), 'Explore Dependency (jar)')
command! DepSearchReset deps.Reset()
command! MapStructStatus mapstruct.Status()
command! MapStructRestart mapstruct.Restart()
command! MapStructStop mapstruct.Stop()
command! MapStructGotoDefinition if !mapstruct.GotoPathItem() | echo 'Not on a path of @Mapping / @ValueMapping' | endif
# a static import for the word under the cursor, found with ripgrep (autoload/modules/java/staticimport.vim)
keys.Map('n', '<leader>ji', () => staticimport.QuickImport(), 'Static Import Quick')
keys.Map('n', '<leader>jI', () => staticimport.Find(), 'Static Import Search')

# stack traces: from a log, the output of a test run, a pasted text
keys.Group('<leader>jt', 'java trace')
keys.Map('n', '<leader>jtp', () => trace.Buffer(), '[J]ava buffer [t]race [p]arse to qflist')
keys.Map('x', '<leader>jtp', () => trace.Selection(), '[J]ava selected [t]race [p]arse to qflist')
keys.Map('n', '<leader>jtl', () => trace.Line(), '[J]ava [t]race current [l]ine parse to qflist')
keys.Map('n', '<leader>jtb', () => trace.OpenFrame(), '[J]ava [t]race current line open in [b]uffer')
keys.Map('n', '<leader>jts', () => trace.Scratch(), '[J]ava [t]race [s]cratch buffer')