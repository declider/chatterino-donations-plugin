-- Small helpers shared by the core and the providers.

local json = require("chatterino.json")

local M = {}

-- Chatterino has exposed HTTPResponse fields both as methods and as plain
-- fields across versions; accept either.
function M.res_field(res, name)
    local value = res[name]
    if type(value) == "function" then
        return value(res)
    end
    return value
end

function M.urlencode(value)
    return (tostring(value):gsub("([^%w%-%._~])", function(c)
        return string.format("%%%02X", string.byte(c))
    end))
end

function M.urldecode(value)
    return (tostring(value):gsub("%%(%x%x)", function(hex)
        return string.char(tonumber(hex, 16))
    end))
end

function M.is_auth_error(err)
    local text = tostring(err)
    return text == "401" or text == "403" or text:find("401", 1, true) ~= nil or text:find("403", 1, true) ~= nil
end

-- Show a system message in the target channel, if it is open.
function M.system_message(core, text)
    local channel = core.channel()
    if channel then
        channel:add_system_message(text)
    end
end

-- Register a provider subcommand under /donations: save the token, reconnect.
function M.token_command(core, config, command, name, usage, connect, transform)
    core.command(command, function(ctx)
        local token = M.token(ctx.words)
        if transform then
            token = transform(token)
        end
        if token == "" then
            ctx.channel:add_system_message(usage)
            return
        end

        config.access_token = token
        if core.save() then
            ctx.channel:add_system_message(name .. ": token saved, connecting...")
        else
            ctx.channel:add_system_message(name .. ": could not save config, check the Chatterino log.")
        end
        connect()
    end)
end

-- Register a provider status subcommand under /donations.
function M.status_command(core, name, command, status)
    core.command(command, function(ctx)
        local target = core.target_name() or "(no channel)"
        ctx.channel:add_system_message(name .. ": " .. status() .. ", target: " .. target)
    end)
end

-- Connect after startup when a token is already stored.
function M.connect_later(core, config, name, command, connect)
    if config.access_token and config.access_token ~= "" then
        core.later(connect, 2000)
    else
        core.log(c2.LogLevel.Info, "no " .. name .. " token configured, run " .. command)
    end
end

-- Bump the connection generation and close the previous socket. Stale
-- callbacks compare against state.generation and become no-ops.
function M.new_generation(state)
    state.generation = state.generation + 1
    if state.ws then
        pcall(function()
            state.ws:close()
        end)
        state.ws = nil
    end
    state.connected = false
    return state.generation
end

-- Answer Centrifugo's `{}` keepalive. Returns true when handled.
function M.centrifugo_ping(ws, text)
    if text ~= "{}" then
        return false
    end
    ws:send_text("{}")
    return true
end

-- Pull a token out of command arguments: drop surrounding spaces, an optional
-- "Bearer " prefix and wrapping quotes. `from` is the first argument word.
function M.token(words, from)
    local token = table.concat(words or {}, " ", from or 2)
    token = token:gsub("^%s+", "")
    token = token:gsub("%s+$", "")
    token = token:gsub("^[Bb]earer%s+", "")
    token = token:gsub('^"', "")
    return (token:gsub('"$', ""))
end

-- One-line provider state shared by /<provider>_status and /donations.
-- `failure` overrides the generic "connecting..." when a provider knows the
-- connection is not going to recover on its own.
function M.status(config, connected, command, failure)
    if config == nil then
        return "disabled"
    end
    if config.access_token == nil or config.access_token == "" then
        return "not authorized (run " .. command .. ")"
    end
    if failure then
        return failure
    end
    return connected and "connected" or "connecting..."
end

-- Debounce reconnect attempts: while a timer is pending, further calls are
-- ignored, so a burst of socket errors cannot open several sockets. `cancel`
-- invalidates a pending timer when a manual connect takes over.
function M.reconnecter(connect)
    local scheduled = false
    local generation = 0

    local function schedule(delay)
        if scheduled then
            return
        end
        scheduled = true
        generation = generation + 1
        local gen = generation
        c2.later(function()
            if gen ~= generation then
                return
            end
            scheduled = false
            connect()
        end, delay or 15000)
    end

    local function cancel()
        scheduled = false
        generation = generation + 1
    end

    return schedule, cancel
end

function M.html_escape(value)
    return (tostring(value):gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"):gsub('"', "&quot;"))
end

-- Send a JSON HTTP request. on_ok receives the parsed response body.
function M.request(method, url, token, body, on_ok, on_err)
    local req = c2.HTTPRequest.create(method, url)
    req:set_timeout(15000)
    if token ~= nil and token ~= "" then
        req:set_header("Authorization", "Bearer " .. token)
    end
    req:set_header("Accept", "application/json")
    if body ~= nil then
        req:set_payload(json.stringify(body))
        req:set_header("Content-Type", "application/json")
    end
    req:on_success(function(res)
        local ok, parsed = pcall(json.parse, M.res_field(res, "data") or "")
        if not ok then
            if on_err then
                on_err("invalid JSON from API")
            end
            return
        end
        on_ok(parsed)
    end)
    req:on_error(function(res)
        local err = M.res_field(res, "error")
        if err == nil or err == "" then
            err = "HTTP " .. tostring(M.res_field(res, "status"))
        end
        if on_err then
            on_err(tostring(err))
        end
    end)
    req:execute()
end

-- Replace control characters (newlines, tabs, ...) so a message stays on one line.
function M.clean(value)
    return (tostring(value):gsub("%c+", " "))
end

-- Find a donation object inside an arbitrarily nested event payload.
-- A donation is recognized by having both `amount` and `username`.
function M.find_donation(value, depth)
    if type(value) ~= "table" or depth > 6 then
        return nil
    end
    if value.amount ~= nil and value.username ~= nil then
        return value
    end
    for _, child in pairs(value) do
        local found = M.find_donation(child, depth + 1)
        if found then
            return found
        end
    end
    return nil
end

return M
