#!/bin/sh
# Writes two files next to this script, so that Vim and Neovim configure jdtls the same way from one source.
# Run it again after changing the settings or the formatter of the Neovim config.
#
#   jdtls-settings.json         the `java.*` settings table (nvim/.config/nvim/lua/utils/java/jdtls-config-util.lua)
#   jdtls-format-options.json   the Eclipse formatter options that the formatter module of the Neovim config
#                               (lua/utils/java/jdtls-adaptive-formatter.lua) sends with every request; Vim uses
#                               them when jdtls has to format alone (autoload/modules/java/format.vim)
#
# The home directory inside paths is written as "~": autoload/modules/java/jdtls.vim expands it again, and the
# files stay valid on every machine. Needs nvim and jq.
set -eu

script_dir=$(cd "$(dirname "$0")" && pwd)
nvim_config=${NVIM_CONFIG:-$HOME/.config/nvim}

lua_file=$(mktemp "${TMPDIR:-/tmp}/jdtls-settings.XXXXXX")
trap 'rm -f "$lua_file"' EXIT

# Runs the Lua code on stdin in a Neovim that knows the modules of the config, and writes what it prints to
# the file $1 as sorted JSON without a final newline.
export_json() {
    output=$script_dir/$1
    cat >"$lua_file"
    nvim --headless -u NONE --cmd "set rtp+=$nvim_config" -c "luafile $lua_file" -c 'qa!' 2>/dev/null \
        | jq --sort-keys --indent 2 --arg home "$HOME" \
            'walk(if type == "string" and startswith($home) then "~" + ltrimstr($home) else . end)' \
        | awk 'NR > 1 { printf "\n" } { printf "%s", $0 }' >"$output"
    echo "wrote $output ($(wc -c <"$output" | tr -d ' ') bytes)"
}

export_json jdtls-settings.json <<'LUA'
-- the settings module reads _G.global, which utils.global-util defines
pcall(require, "utils.global-util")
local settings = require("utils.java.jdtls-config-util").jdtls_settings
io.write(vim.json.encode(settings))
LUA

export_json jdtls-format-options.json <<'LUA'
-- The options are local to the module: it formats an empty buffer here, and the request it makes shows them.
local formatter = require("utils.java.jdtls-adaptive-formatter")
local options
local client = {
    name = "jdtls",
    offset_encoding = "utf-16",
    supports_method = function()
        return true
    end,
    request_sync = function(_, _, params)
        options = options or params.options
        return { result = {} }
    end,
}
local get_clients = vim.lsp.get_clients
vim.lsp.get_clients = function()
    return { client }
end
formatter.format(vim.api.nvim_get_current_buf())
vim.lsp.get_clients = get_clients
-- these two are the indentation of the buffer that is formatted
options.tabSize, options.insertSpaces = nil, nil
io.write(vim.json.encode(options))
LUA