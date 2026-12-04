-- DonatePay provider for the Donations plugin.
-- Provider interface is documented in init.lua.
--
-- Uses the external API token from the DonatePay cabinet and the public
-- Centrifugo (v3.2) channel `$public:<user_id>` for realtime notifications.

local json = require("chatterino.json")
local util = require("util")

local API = "https://donatepay.ru/api/v1"
local SOCKET_TOKEN = "https://donatepay.ru/api/v2/socket/token"
local WS_URL = "wss://centrifugo.donatepay.ru:443/connection/websocket"

local M = {
    id = "donatepay",
    name = "DonatePay",
    icon = {
        url = "https://donatepay.ru/favicon.ico",
        scale = 0.28,
        color = "#3ddc84",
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
    client = nil,
    user_id = nil,
    connected = false,
    warned = false,
}

local function log(level, ...)
    core.log(level, ...)
end

local function system_message(text)
    util.system_message(core, text)
end

local find_notification, normalize

local connect
local schedule_reconnect, cancel_reconnect = util.reconnecter(function()
    connect()
end)

-- HTTP -----------------------------------------------------------------------

local function request_error(gen, err)
    if gen ~= state.generation then
        return
    end
    log(c2.LogLevel.Warning, "donatepay: could not get socket token: " .. err)
    if util.is_auth_error(err) then
        system_message("DonatePay: token rejected. Copy the API key from the cabinet and run /donations dp_token.")
    else
        schedule_reconnect(30000)
    end
end

local function fetch_connection_token(gen, on_token)
    util.request(c2.HTTPMethod.Post, SOCKET_TOKEN, nil, {
        access_token = config.access_token,
    }, function(res)
        if gen ~= state.generation then
            return
        end
        if type(res) ~= "table" or res.token == nil then
            log(c2.LogLevel.Warning, "donatepay: token response has no token")
            schedule_reconnect(30000)
            return
        end
        on_token(res.token)
    end, function(err)
        request_error(gen, err)
    end)
end

-- Private channels need a separate token: the endpoint takes the API key as a
-- query parameter and the connected client + channels in the JSON body.
local function fetch_subscription_token(gen, client, channel, on_token)
    local url = SOCKET_TOKEN .. "?access_token=" .. util.urlencode(config.access_token)
    util.request(c2.HTTPMethod.Post, url, nil, {
        client = client,
        channels = { channel },
    }, function(res)
        if gen ~= state.generation then
            return
        end
        local item = type(res) == "table" and res.channels and res.channels[1]
        if item == nil or item.token == nil then
            log(c2.LogLevel.Warning, "donatepay: subscribe response has no channel token")
            schedule_reconnect(30000)
            return
        end
        on_token(item)
    end, function(err)
        request_error(gen, err)
    end)
end

-- WebSocket / Centrifugo -----------------------------------------------------

local function open_socket(token, gen)
    local ws
    ws = c2.WebSocket.new(WS_URL, {
        on_open = function()
            if gen ~= state.generation then
                ws:close()
                return
            end
            ws:send_text(json.stringify({
                id = 1,
                params = { token = token },
            }))
        end,
        on_text = function(text)
            if gen ~= state.generation then
                return
            end
            -- Centrifugo ping
            if util.centrifugo_ping(ws, text) then
                return
            end

            local ok, msg = pcall(json.parse, text)
            if not ok or type(msg) ~= "table" then
                return
            end

            if msg.id == 1 then
                if msg.error then
                    log(c2.LogLevel.Warning, "donatepay: connect error: " .. json.stringify(msg.error))
                    system_message("DonatePay: connection rejected. Check the API key with /donations dp_token.")
                    return
                end
                if msg.result and msg.result.client then
                    state.client = msg.result.client
                    local channel = "$public:" .. tostring(state.user_id)
                    fetch_subscription_token(gen, state.client, channel, function(sub)
                        ws:send_text(json.stringify({
                            method = 1,
                            params = { channel = sub.channel, token = sub.token },
                            id = 2,
                        }))
                    end)
                end
                return
            end

            if msg.id == 2 then
                if msg.error then
                    log(c2.LogLevel.Warning, "donatepay: subscribe error: " .. json.stringify(msg.error))
                    system_message("DonatePay: subscription rejected. Run /donations dp_token again.")
                elseif not state.connected then
                    state.connected = true
                    log(c2.LogLevel.Info, "subscribed to DonatePay notifications")
                    system_message("DonatePay: connected")
                end
                return
            end

            if msg.result and msg.result.channel then
                local donation = normalize(msg.result.data)
                if donation then
                    core.post(donation)
                end
            end
        end,
        on_close = function()
            if gen ~= state.generation then
                return
            end
            state.connected = false
            state.ws = nil

            if not state.warned then
                state.warned = true
                system_message("DonatePay: connection closed. Reconnecting...")
            end

            log(c2.LogLevel.Warning, "donatepay websocket closed, reconnecting")
            schedule_reconnect(15000)
        end,
    })
    state.ws = ws
end

connect = function()
    cancel_reconnect()
    if config.access_token == nil or config.access_token == "" then
        log(c2.LogLevel.Info, "no DonatePay token configured, run /donations dp_token")
        return
    end

    local gen = util.new_generation(state)
    state.warned = false

    local url = API .. "/user?access_token=" .. util.urlencode(config.access_token)
    util.request(c2.HTTPMethod.Get, url, nil, nil, function(res)
        if gen ~= state.generation then
            return
        end
        local data = res.data
        if type(data) ~= "table" or data.id == nil then
            log(c2.LogLevel.Warning, "unexpected DonatePay /user response")
            schedule_reconnect(30000)
            return
        end
        state.user_id = tostring(data.id)
        fetch_connection_token(gen, function(token)
            open_socket(token, gen)
        end)
    end, function(err)
        if gen ~= state.generation then
            return
        end
        log(c2.LogLevel.Warning, "could not load DonatePay profile: " .. err)
        if util.is_auth_error(err) then
            system_message("DonatePay: authorization failed (bad token). Run /donations dp_token again.")
        else
            schedule_reconnect(30000)
        end
    end)
end

-- events ---------------------------------------------------------------------

find_notification = function(value, depth)
    if type(value) ~= "table" or depth > 6 then
        return nil
    end
    if type(value.vars) == "table" and (value.vars.sum ~= nil or value.vars.amount ~= nil) then
        return value
    end
    if (value.sum ~= nil or value.amount ~= nil) and (value.name ~= nil or value.username ~= nil) then
        return value
    end
    for _, child in pairs(value) do
        local found = find_notification(child, depth + 1)
        if found then
            return found
        end
    end
    return nil
end

normalize = function(event)
    local notification = find_notification(event, 0)
    if notification == nil then
        return nil
    end
    if notification.type ~= nil and notification.type ~= "donation" then
        return nil
    end

    local vars = type(notification.vars) == "table" and notification.vars or notification
    local amount = vars.sum or vars.amount
    local username = vars.name or vars.username
    if amount == nil and username == nil then
        return nil
    end

    local number = tonumber((tostring(amount):gsub(",", ".")))
    return {
        id = notification.id or vars.id,
        username = username,
        amount = number or amount,
        currency = "RUB",
        message = vars.comment or vars.message,
        created_at = notification.created_at or vars.date,
    }
end

-- provider interface ---------------------------------------------------------

function M.start(c)
    core = c
    config = c.config

    util.token_command(
        core,
        config,
        "dp_token",
        "DonatePay",
        "Usage: /donations dp_token <API key from the DonatePay cabinet>",
        connect
    )
    util.status_command(core, "DonatePay", "dp_status", M.status)
    util.connect_later(core, config, "DonatePay", "dp_token", connect)
end

function M.status()
    return util.status(config, state.connected, "dp_token")
end

return M
