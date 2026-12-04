-- DonateX provider for the Donations plugin.
-- Provider interface is documented in init.lua.
--
-- Uses an external token (cabinet -> Settings -> API) and the public
-- SignalR hub for realtime events.

local json = require("chatterino.json")
local util = require("util")

local API = "https://donatex.gg/api"
local HUB = API .. "/public-donations-hub"
local WS = "wss://donatex.gg/api/public-donations-hub"
local RS = string.char(30) -- SignalR record separator

local M = {
    id = "donatex",
    name = "DonateX",
    icon = {
        url = "https://donatex.gg/logo.png",
        scale = 0.18,
        color = "#8b7dff",
    },
    defaults = {
        enabled = true,
        access_token = "",
    },
}

local core
local config

local state = {
    ws = nil,
    generation = 0,
    connected = false,
    handshake_done = false,
    buffer = "",
    warned = false,
}

local function log(level, ...)
    core.log(level, ...)
end

local function system_message(text)
    util.system_message(core, text)
end

-- SignalR --------------------------------------------------------------------

local function send_record(record)
    if state.ws then
        state.ws:send_text(json.stringify(record) .. RS)
    end
end

local function handle_record(record)
    local ok, msg = pcall(json.parse, record)
    if not ok or type(msg) ~= "table" then
        log(c2.LogLevel.Debug, "donatex: unparsed signalr record")
        return
    end

    if not state.handshake_done then
        state.handshake_done = true
        if msg.error then
            log(c2.LogLevel.Warning, "donatex: handshake error: " .. tostring(msg.error))
            system_message("DonateX: connection rejected (" .. tostring(msg.error) .. ")")
        else
            state.connected = true
            state.warned = false
            log(c2.LogLevel.Info, "connected to the DonateX hub")
            system_message("DonateX: connected")
        end
        return
    end

    if msg.type == 6 then -- ping
        send_record({ type = 6 })
        return
    end

    if msg.type == 7 then -- close
        if state.ws then
            state.ws:close()
        end
        return
    end

    if msg.type == 1 and msg.target then
        if msg.invocationId then
            send_record({ type = 3, invocationId = msg.invocationId })
        end
        if msg.target == "DonationCreated" or msg.target == "DonationRerun" then
            local donation = msg.arguments and msg.arguments[1]
            if type(donation) == "table" then
                core.post(donation)
            end
        end
    end
end

local function handle_frame(text)
    state.buffer = state.buffer .. text
    while true do
        local index = state.buffer:find(RS, 1, true)
        if not index then
            return
        end
        local record = state.buffer:sub(1, index - 1)
        state.buffer = state.buffer:sub(index + 1)
        if record ~= "" then
            handle_record(record)
        end
    end
end

local connect
local schedule_reconnect, cancel_reconnect = util.reconnecter(function()
    connect()
end)

local function open_socket(url, gen)
    local ws
    ws = c2.WebSocket.new(url, {
        on_open = function()
            if gen ~= state.generation then
                ws:close()
                return
            end
            ws:send_text('{"protocol":"json","version":1}' .. RS)
        end,
        on_text = function(text)
            if gen ~= state.generation then
                return
            end
            handle_frame(text)
        end,
        on_close = function()
            if gen ~= state.generation then
                return
            end
            state.connected = false
            state.ws = nil

            if not state.handshake_done and not state.warned then
                state.warned = true
                system_message("DonateX: connection closed before the handshake. Check the token and run /donations dx_token again.")
            end

            log(c2.LogLevel.Warning, "donatex websocket closed, reconnecting")
            schedule_reconnect(state.handshake_done and 15000 or 60000)
        end,
    })
    state.ws = ws
end

connect = function()
    cancel_reconnect()
    if config.access_token == nil or config.access_token == "" then
        log(c2.LogLevel.Info, "no DonateX token configured, run /donations dx_token")
        return
    end

    local gen = util.new_generation(state)
    state.handshake_done = false
    state.buffer = ""

    util.request(c2.HTTPMethod.Post, HUB .. "/negotiate?negotiateVersion=1", config.access_token, {}, function(res)
        if gen ~= state.generation then
            return
        end
        local token = res.connectionToken
        if token == nil then
            log(c2.LogLevel.Warning, "donatex: negotiate response has no connectionToken")
            schedule_reconnect(30000)
            return
        end

        local url = string.format(
            "%s?id=%s&access_token=%s",
            WS,
            util.urlencode(token),
            util.urlencode(config.access_token)
        )
        open_socket(url, gen)
    end, function(err)
        if gen ~= state.generation then
            return
        end
        log(c2.LogLevel.Warning, "donatex: negotiate failed: " .. err)
        if util.is_auth_error(err) then
            system_message("DonateX: token rejected. Copy the external token from Settings -> API and run /donations dx_token.")
        else
            schedule_reconnect(30000)
        end
    end)
end

-- provider interface ---------------------------------------------------------

function M.start(c)
    core = c
    config = c.config

    util.token_command(
        core,
        config,
        "dx_token",
        "DonateX",
        "Usage: /donations dx_token <external token from DonateX Settings -> API>",
        connect
    )
    util.status_command(core, "DonateX", "dx_status", M.status)
    util.connect_later(core, config, "DonateX", "dx_token", connect)
end

function M.status()
    return util.status(config, state.connected, "dx_token")
end

return M
