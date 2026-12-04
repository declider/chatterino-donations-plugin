-- DonationAlerts provider for the Donations plugin.
-- Provider interface is documented in init.lua.

local json = require("chatterino.json")
local util = require("util")

local API = "https://www.donationalerts.com/api/v1"
local OAUTH = "https://www.donationalerts.com/oauth"
local WS_URL = "wss://centrifugo.donationalerts.com/connection/websocket"

local M = {
    id = "donationalerts",
    name = "DonationAlerts",
    icon = {
        url = "https://www.google.com/s2/favicons?domain=donationalerts.com&sz=64",
        scale = 0.28,
        color = "#ff8a00",
    },
    defaults = {
        enabled = true,
        client_id = "",
        redirect_uri = "http://localhost",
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
    socket_token = nil,
    connected = false,
}

local function log(level, ...)
    core.log(level, ...)
end

local function system_message(text)
    util.system_message(core, text)
end

-- HTTP -----------------------------------------------------------------------

local function request(method, path, body, on_ok, on_err)
    util.request(method, API .. path, config.access_token, body, on_ok, on_err)
end

-- WebSocket / Centrifugo -----------------------------------------------------

local connect
local schedule_reconnect, cancel_reconnect = util.reconnecter(function()
    connect()
end)

local function open_socket(gen)
    local ws
    ws = c2.WebSocket.new(WS_URL, {
        on_open = function()
            if gen ~= state.generation then
                ws:close()
                return
            end
            ws:send_text(json.stringify({
                id = 1,
                params = { token = state.socket_token },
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
                    log(c2.LogLevel.Warning, "centrifugo connect error: " .. json.stringify(msg.error))
                    system_message("DonationAlerts: connection rejected. Run /donations da_login again.")
                    return
                end
                if msg.result and msg.result.client then
                    state.client = msg.result.client
                    log(c2.LogLevel.Debug, "centrifugo client id " .. tostring(state.client))

                    request(c2.HTTPMethod.Post, "/centrifuge/subscribe", {
                        channels = { "$alerts:donation_" .. tostring(state.user_id) },
                        client = state.client,
                    }, function(res)
                        if gen ~= state.generation then
                            return
                        end
                        local sub = res.channels and res.channels[1]
                        if not sub then
                            log(c2.LogLevel.Warning, "subscribe response had no channels")
                            schedule_reconnect(30000)
                            return
                        end
                        ws:send_text(json.stringify({
                            params = { channel = sub.channel, token = sub.token },
                            method = 1,
                            id = 2,
                        }))
                    end, function(err)
                        log(c2.LogLevel.Warning, "subscribe failed: " .. err)
                        if util.is_auth_error(err) then
                            system_message(
                                "DonationAlerts: subscription rejected. Make sure the app has the "
                                    .. "oauth-user-show and oauth-donation-subscribe scopes, then run /donations da_login again."
                            )
                        else
                            schedule_reconnect(30000)
                        end
                    end)
                end
                return
            end

            if msg.id == 2 then
                if msg.error then
                    log(c2.LogLevel.Warning, "channel subscription error: " .. json.stringify(msg.error))
                    system_message("DonationAlerts: subscription rejected (" .. tostring(msg.error) .. "). Run /donations da_login again.")
                elseif not state.connected then
                    state.connected = true
                    log(c2.LogLevel.Info, "subscribed to donation alerts")
                    system_message("DonationAlerts: connected")
                end
                return
            end

            if msg.result and msg.result.channel then
                local donation = util.find_donation(msg.result.data, 0)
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
            log(c2.LogLevel.Warning, "websocket closed, reconnecting in 15s")
            schedule_reconnect(15000)
        end,
    })
    state.ws = ws
end

connect = function()
    cancel_reconnect()
    if config.access_token == nil or config.access_token == "" then
        log(c2.LogLevel.Info, "no access token configured, run /donations da_login")
        return
    end

    local gen = util.new_generation(state)

    request(c2.HTTPMethod.Get, "/user/oauth", nil, function(res)
        if gen ~= state.generation then
            return
        end
        local data = res.data
        if type(data) ~= "table" or data.id == nil or data.socket_connection_token == nil then
            log(c2.LogLevel.Warning, "unexpected /user/oauth response")
            schedule_reconnect(30000)
            return
        end
        state.user_id = tostring(data.id)
        state.socket_token = data.socket_connection_token
        open_socket(gen)
    end, function(err)
        if gen ~= state.generation then
            return
        end
        log(c2.LogLevel.Warning, "could not load user profile: " .. err)
        if util.is_auth_error(err) then
            system_message("DonationAlerts: authorization failed (bad token or missing scopes). Run /donations da_login again.")
        else
            schedule_reconnect(30000)
        end
    end)
end

-- commands -------------------------------------------------------------------

local function extract_token(input)
    local token = input:match("access_token=([^&%s#]+)") or input:match("[?&#]token=([^&%s#]+)")
    if token then
        return util.urldecode(token)
    end
    return input
end

local function register_commands()
    core.command("da_app", function(ctx)
        local client_id = ctx.words and ctx.words[2]
        if client_id == nil or client_id == "" then
            ctx.channel:add_system_message(
                "Usage: /donations da_app <client_id> [redirect_uri] — copy the app ID from donationalerts.com/application/clients."
            )
            return
        end

        config.client_id = client_id
        config.redirect_uri = (ctx.words[3] and ctx.words[3] ~= "" and ctx.words[3]) or config.redirect_uri
        if core.save() then
            ctx.channel:add_system_message(
                "DonationAlerts: app saved. Run /donations da_login to open the authorization page."
            )
        else
            ctx.channel:add_system_message("DonationAlerts: could not save config, check the Chatterino log.")
        end
    end)

    core.command("da_login", function(ctx)
        if config.client_id == nil or tostring(config.client_id) == "" then
            ctx.channel:add_system_message(
                "DonationAlerts: register an app first, then run /donations da_app <client_id> [redirect_uri]."
            )
            return
        end

        local url = string.format(
            "%s/authorize?client_id=%s&redirect_uri=%s&response_type=token&scope=%s",
            OAUTH,
            util.urlencode(config.client_id),
            util.urlencode(config.redirect_uri),
            util.urlencode("oauth-user-show oauth-donation-subscribe")
        )

        ctx.channel:add_message(c2.Message.new({
            elements = {
                { type = "text", text = "DonationAlerts: ", trailing_space = false },
                {
                    type = "text",
                    text = "open the authorization page",
                    color = "link",
                    link = { type = c2.LinkType.Url, value = url },
                    tooltip = util.html_escape(url),
                    trailing_space = false,
                },
                {
                    type = "text",
                    text = ", approve access, then run /donations da_token with the access_token from the redirect URL.",
                    trailing_space = false,
                },
            },
        }))
    end)

    util.token_command(
        core,
        config,
        "da_token",
        "DonationAlerts",
        "Usage: /donations da_token <access_token> — a bare token or the whole redirect URL both work.",
        connect,
        extract_token
    )

    util.status_command(core, "DonationAlerts", "da_status", M.status)
end

-- provider interface ---------------------------------------------------------

function M.start(c)
    core = c
    config = c.config
    register_commands()
    util.connect_later(core, config, "DonationAlerts", "da_login", connect)
end

function M.status()
    return util.status(config, state.connected, "da_login")
end

return M
