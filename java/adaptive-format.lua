-- Formats one Java buffer for Vim with the formatter of the Neovim config
-- (lua/utils/java/jdtls-adaptive-formatter.lua): jdtls with the options of that module, then the line breaks
-- and the indentation IntelliJ keeps. Those rules read the syntax tree of the file (Tree-sitter), which Vim does
-- not have, so the module itself runs here, in a Neovim without user interface, for one formatting:
--
--   nvim --headless -u NONE -i NONE -n -l adaptive-format.lua
--
-- The module is used as it is. In place of a language client it gets one that hands every request to Vim,
-- which asks its own jdtls and gives the answer back (autoload/modules/java/format.vim).
--
-- The conversation, one JSON value per line:
--   in    {module, parser, uri, encoding, lines, shiftwidth, tabstop, expandtab, selection}
--         selection: nothing, or {mode = "v" | "V", from = {line, column}, to = {line, column}, inclusive}
--         (the two ends of the Visual area as getpos() gives them)
--   out   {request = {method, params, timeout}}   in   {result = edits} or {error = message}   (as often as needed)
--         timeout: how long the module waits for jdtls, in milliseconds
--   out   {lines = the formatted lines} or {error = message}

--- Read the next message of Vim; without one there is nobody to work for.
---@return table
local function receive()
    local line = io.stdin:read("*l")
    if not line then
        os.exit(1)
    end
    return vim.json.decode(line, { luanil = { object = true, array = true } })
end

--- Send a message to Vim.
---@param message table
local function send(message)
    io.stdout:write(vim.json.encode(message), "\n")
    io.stdout:flush()
end

--- A language client for the formatter module: its requests are answered by the jdtls of Vim.
---@param uri string the file Vim formats
---@param encoding string the position encoding Vim and its jdtls agreed on
---@return table
local function vim_client(uri, encoding)
    return {
        name = "jdtls",
        offset_encoding = encoding,
        supports_method = function()
            return true
        end,
        request_sync = function(_, method, params, timeout_ms)
            -- the buffer here has no name: the request is about the file of Vim
            params.textDocument = { uri = uri }
            send({ request = { method = method, params = params, timeout = timeout_ms } })
            local answer = receive()
            if answer.error then
                return { err = { message = answer.error } }
            end
            return { result = answer.result or {} }
        end,
    }
end

--- Make the module see the selection of Vim: it asks for the mode and the two ends of the Visual area.
---@param selection { mode: string, from: integer[], to: integer[], inclusive: boolean }
---@return fun() undo
local function select(selection)
    local get_mode, getpos = vim.api.nvim_get_mode, vim.fn.getpos
    vim.o.selection = selection.inclusive and "inclusive" or "exclusive"
    vim.api.nvim_get_mode = function()
        return { mode = selection.mode, blocking = false }
    end
    vim.fn.getpos = function(what)
        if what == "v" then
            return { 0, selection.from[1], selection.from[2], 0 }
        elseif what == "." then
            return { 0, selection.to[1], selection.to[2], 0 }
        end
        return getpos(what)
    end
    return function()
        vim.api.nvim_get_mode, vim.fn.getpos = get_mode, getpos
    end
end

local job = receive()
local done, result = pcall(function()
    vim.o.swapfile = false
    vim.treesitter.language.add("java", { path = job.parser })
    local formatter = dofile(job.module)

    local buffer = vim.api.nvim_get_current_buf()
    vim.api.nvim_buf_set_lines(buffer, 0, -1, true, job.lines)
    vim.bo[buffer].expandtab = job.expandtab
    vim.bo[buffer].shiftwidth = job.shiftwidth
    vim.bo[buffer].tabstop = job.tabstop

    local client = vim_client(job.uri, job.encoding)
    local get_clients = vim.lsp.get_clients
    vim.lsp.get_clients = function()
        return { client }
    end
    local deselect = job.selection and select(job.selection)
    local formatted, problem = pcall(formatter.format, buffer)
    -- Neovim looks at its language clients again when it ends: it has none
    vim.lsp.get_clients = get_clients
    if deselect then
        deselect()
    end
    if not formatted then
        error(problem, 0)
    end
    return vim.api.nvim_buf_get_lines(buffer, 0, -1, true)
end)
send(done and { lines = result } or { error = tostring(result) })