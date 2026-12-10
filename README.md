# My Vim config

The plain-Vim counterpart of my [Neovim config](https://github.com/sergii-dudar/dotfiles/tree/master/nvim/.config/nvim):
the same keys and the same theme on Vim 9, without Lua. Smaller on purpose, and it starts in about 80 ms.

## Stack

- **Base:** Vim ≥ 9.1.1590, Vim9 script, [vim-plug](https://github.com/junegunn/vim-plug) · leader = `Space`
- **UI:** islands-dark, lightline, vim-which-key
- **Navigation:** fzf.vim pickers, fern file tree, harpoon (own), vim-tmux-navigator, yazi and lazygit in popups
- **Editing:** vim-sandwich, targets.vim, lexima, vim-visual-multi, vim-sneak, quick-scope, splitjoin
- **Git:** vim-fugitive, vim-gitgutter
- **LSP:** [yegappan/lsp](https://github.com/yegappan/lsp) with the servers Mason installed for Neovim, vim-vsnip
  snippets, format on save (stylua, ruff, prettier, ... or the language server)
- **Completion:** Vim's own autocompletion (`'autocomplete'`) with sources: language server, snippets, files,
  words of the buffers, MapStruct paths; one table with an icon for the kind, the type and the name of the source;
  in code the first item is in focus and `Enter` takes it
- **Java:** jdtls with the settings of the Neovim config (`java/jdtls-settings.json`) and own modules around it
  (`autoload/modules/java/`): library classes with goto, hover and references · extract variable / constant /
  method · rename and move of classes and packages · templates and snippets with their imports · search in the
  sources of dependencies · static imports · MapStruct (completion and `gd` in the paths of `@Mapping`, `gr` on a
  field lists the `@Mapping` lines that use it) · Spring Boot language server · JUnit runner with results as signs
  and a quickfix list · stack traces as a quickfix list · formatting exactly as in Neovim (its formatter module
  runs in a headless `nvim` for each format; without `nvim`, jdtls alone) · missing classes and MapStruct
  implementations are rebuilt after the start
- **Run / test:** `<leader>r…` / `<leader>t…` in a terminal at the bottom; vim-test for the other languages
- **Markdown preview:** `<leader>rr` in a Markdown buffer opens it as a page in the browser that follows the
  editing ([previm](https://github.com/previm/previm))
- **Debug:** vimspector on `F1`–`F12` with Mason's debug adapters (Python, Java through jdtls); needs `+python3`
- **Built into Vim:** `gc` comments, yank highlight, editorconfig, insert and command-line completion

## Install

```sh
git clone https://github.com/sergii-dudar/vim-config.git
cd vim-config
./install.sh  # links it as ~/.config/vim, wherever it was cloned to
vim           # the first start installs vim-plug and the plugins
```

The language servers, the Java settings and the Java formatter are the ones of the Neovim config: for them the
[dotfiles](https://github.com/sergii-dudar/dotfiles) must be installed too (`~/dotfiles`, `stow nvim`).

On macOS use Homebrew's Vim (`brew install vim`): the one that ships with the system has no `+keymap` (Ukrainian
layout) and no `+python3`. There must be no `~/.vimrc` and no `~/.vim/vimrc`, or Vim ignores `~/.config/vim`.

External tools: `git`, `fzf`, `rg`, `fd`, `bat`, a Nerd Font; optional `lazygit`, `yazi`, `delta`, `jq`, `zoxide`,
`nvim` (Java formatting).

## Layout

```
vimrc        entry point
install.sh   links this directory as ~/.config/vim
config/      options, plugins (vim-plug), keymaps, autocmds
plugins/     one file per area: plugin list, settings, keys
autoload/    own modules, loaded on first use (utils/, modules/)
bin/         small scripts the pickers run
snippets/    own snippets (java.json)
java/        jdtls settings and formatter options exported from the Neovim config
             (java/export-jdtls-settings.sh), the script that runs its Java formatter
ftplugin/ syntax/   Spring configuration file types
tests/       headless tests: tests/run.sh
```

`plug-snapshot.vim` pins the plugin commits: `:PlugSnapshot! ~/.config/vim/plug-snapshot.vim` writes it,
`vim -S ~/.config/vim/plug-snapshot.vim` restores them.