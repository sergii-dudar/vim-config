vim9script
# Debugging with vimspector (nvim-dap in the Neovim config): adapters, launch configurations per file type and the
# actions behind the debug keys of plugins/debug.vim.
#
# • Available — vimspector can run here (Vim with +python3, plugin installed)
# • Adapters / Configurations — what g:vimspector_adapters and g:vimspector_configurations are set to
# • DebugCurrent — start debugging the file of the current buffer
# • DebugTest — debug the test under the cursor / the file / all tests (Java)
# • Call — run a vimspector function (the plugin is loaded on first use)
# • Close — end the session and close the debugger windows
#
# The debug adapters are the ones Mason installed for Neovim; nothing is downloaded by vimspector.

import autoload 'utils/notify.vim'
import autoload 'modules/runner.vim'
import autoload 'modules/java/run.vim' as java
import autoload 'modules/java/jdtls.vim'

const mason = expand('~/.local/share/nvim/mason')

# debugpy from Mason's package directory, run by the Python on $PATH: Mason's own virtualenv breaks whenever the
# Python it was created with is upgraded away.
def DebugpyAdapter(): dict<any>
    const adapter = glob(mason .. '/packages/debugpy/venv/lib/python*/site-packages/debugpy/adapter', false, true)
    const python = exepath('python3')
    if empty(adapter) || empty(python)
        return {}
    endif
    return {
        name: 'debugpy',
        command: [python, adapter[0]],
        configuration: {python: python},
        custom_handler: 'vimspector.custom.python.Debugpy',
    }
enddef

export def Adapters(): dict<any>
    var adapters: dict<any> = {}
    const debugpy = DebugpyAdapter()
    if !empty(debugpy)
        adapters.debugpy = debugpy
    endif
    # the debug adapter of Java lives inside jdtls: it is reached on the port jdtls hands out per session
    adapters['vscode-java'] = {name: 'vscode-java', port: '${DAPPort}'}
    return adapters
enddef

# Name -> launch configuration; `filetypes` decides which one <leader>rd picks.
export def Configurations(): dict<any>
    return {
        'Python: current file': {
            adapter: 'debugpy',
            filetypes: ['python'],
            configuration: {
                request: 'launch',
                program: '${file}',
                cwd: '${workspaceRoot}',
                stopOnEntry: false,
                console: 'integratedTerminal',
            },
            # answered here, or vimspector asks on every start: stop on exceptions nobody catches
            breakpoints: {exception: {raised: 'N', uncaught: 'Y', userUnhandled: 'N'}},
        },
        'Java: attach': {
            adapter: 'vscode-java',
            filetypes: ['java'],
            configuration: {request: 'attach', hostName: '127.0.0.1', port: '${JdwpPort}'},
            breakpoints: {exception: {caught: 'N', uncaught: 'N'}},
        },
    }
enddef

export def Available(): bool
    return has('python3') && exists('g:plugs') && g:plugs->has_key('vimspector')
enddef

def Load(): bool
    if !Available()
        notify.Warn('The debugger needs a Vim with +python3 (Homebrew vim) and the vimspector plugin')
        return false
    endif
    if !exists('*vimspector#Launch')
        plug#load('vimspector')
    endif
    return true
enddef

# Call vimspector#{name}(...): the functions behind keys that have no <Plug> mapping.
export def Call(name: string, ...args: list<any>)
    if Load()
        call($'vimspector#{name}', args)
    endif
enddef

# The JVM of the output window listens: attach the debugger to it, through jdtls.
def Attach()
    const port = jdtls.DebugPort()
    if port > 0
        vimspector#LaunchWithSettings({configuration: 'Java: attach', DAPPort: port, JdwpPort: java.jdwp_port})
    endif
enddef

# Start {spec} (a java command) with a JVM that waits for the debugger, and attach when it says it listens.
# Only when the command was started: a run that is still going has said so already, and the debugger would be
# attached to it a second time.
def DebugJava(spec: dict<any>)
    if empty(spec)
        return
    endif
    runner.Run(java.WithDebugAgent(spec), (started: bool) => {
        if started
            runner.WhenOutput(java.jdwp_ready, (_) => Attach())
        endif
    })
enddef

# {kind}: 'method', 'file' or 'all', as for the test keys. Java only for now.
export def DebugTest(kind: string)
    if &filetype !=# 'java'
        notify.Warn($'Debugging tests is not set up for file type "{&filetype}"')
        return
    endif
    if Load()
        silent! wall
        DebugJava(java.TestCommand(kind))
    endif
enddef

export def DebugCurrent()
    if !Load()
        return
    endif
    if &filetype ==# 'java'
        silent! update
        DebugJava(java.RunCommand())
        return
    endif
    const names = Configurations()->filter((_, config) => config.filetypes->index(&filetype) >= 0)->keys()
    if empty(names)
        notify.Warn($'No debug configuration for file type "{&filetype}"')
        return
    endif
    silent! update
    vimspector#LaunchWithSettings({configuration: names[0]})
enddef

export def Close()
    if exists('*vimspector#Reset')
        vimspector#Reset()
    endif
enddef