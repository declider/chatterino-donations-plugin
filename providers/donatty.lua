-- Donatty provider for the Donations plugin.
-- Provider interface is documented in init.lua.
--
-- Uses a secret key with the donations:read scope. The key goes into the
-- Authorization header: Donatty's Centrifugo server assigns the
-- `donations:str_<id>` channel itself, so no subscribe command is needed.

local json = require("chatterino.json")
local util = require("util")

local API = "https://api.donatty.com"
local WS_URL = "wss://api.donatty.com/v1/realtime/websocket"

local M = {
    id = "donatty",
    name = "Donatty",
    icon = {
        url = "https://donatty.com/favicon.ico",
        scale = 0.28,
        color = "#ff5c8a",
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
    warned = false,
    fatal = false,
}

local seen_events = {}
local seen_count = 0
local pending = {}

local connect
local schedule_reconnect, cancel_reconnect = util.reconnecter(function()
    connect()
end)

local function log(level, ...)
    core.log(level, ...)
end

local function system_message(text)
    util.system_message(core, text)
end

-- events ---------------------------------------------------------------------

local function new_event(id)
    if id == nil then
        return true
    end
    local key = tostring(id)
    if seen_events[key] then
        return false
    end
    seen_events[key] = true
    seen_count = seen_count + 1
    if seen_count > 500 then
        seen_events = { [key] = true }
        seen_count = 1
    end
    return true
end

local function normalize(donation)
    if type(donation) ~= "table" or type(donation.amount) ~= "table" then
        return nil
    end
    local amount = donation.amount.value
    if amount == nil then
        return nil
    end
    return {
        id = donation.id,
        username = donation.donorName,
        amount = amount,
        currency = donation.amount.currency,
        message = donation.message,
        created_at = donation.createdAt,
    }
end

local function show(donation, event_id)
    if donation == nil then
        return
    end
    if event_id ~= nil then
        -- A replay must not be swallowed by the core's donation-id dedupe.
        donation.id = tostring(donation.id) .. "#replay-" .. tostring(event_id)
    end
    core.post(donation)
end

local function handle_donation(donation, replay, event_id)
    local normalized = normalize(donation)
    if normalized == nil then
        return
    end

    local status = type(donation.moderation) == "table" and donation.moderation.status or "NONE"
    if status == "PENDING" then
        if normalized.id ~= nil then
            pending[tostring(normalized.id)] = normalized
        end
    elseif status == "NONE" or status == "PASSED" then
        show(normalized, replay and event_id or nil)
    end
    -- BLOCKED and unknown statuses are not shown.
end

local function handle_moderated(data)
    if type(data) ~= "table" or data.id == nil then
        return
    end
    local key = tostring(data.id)
    local waiting = pending[key]
    pending[key] = nil
    local status = type(data.moderation) == "table" and data.moderation.status
    if waiting and status == "PASSED" then
        core.post(waiting)
    end
end

local function handle_event(event)
    if type(event) ~= "table" or event.type == nil then
        return
    end
    if not new_event(event.id) then
        return
    end

    if event.type == "donation.created" then
        handle_donation(event.data, false, event.id)
    elseif event.type == "donation.replayed" then
        handle_donation(event.data, true, event.id)
    elseif event.type == "donation.moderated" then
        handle_moderated(event.data)
    end
end

local function handle_push(push)
    if type(push) ~= "table" or type(push.channel) ~= "string" then
        return
    end
    if push.channel:sub(1, 10) ~= "donations:" then
        return
    end
    local pub = push.pub
    if type(pub) ~= "table" or type(pub.data) ~= "table" then
        return
    end
    handle_event(pub.data)
end

-- WebSocket / Centrifugo -----------------------------------------------------

local function final_disconnect(code, reason)
    state.fatal = true
    local hint = "run /donations dt_token again with a fresh key"
    if code == 4504 then
        hint = "the key needs the donations:read scope"
    elseif code == 3504 then
        hint = "the channel already has 5 open connections"
    end
    log(c2.LogLevel.Warning, "donatty: disconnected " .. tostring(code) .. " " .. tostring(reason))
    system_message("Donatty: disconnected (" .. tostring(code) .. " " .. tostring(reason) .. "). " .. hint .. ".")
end

local function open_socket(gen)
    local ws
    ws = c2.WebSocket.new(WS_URL, {
        headers = {
            Authorization = "Bearer " .. config.access_token,
        },
        on_open = function()
            if gen ~= state.generation then
                ws:close()
                return
            end
            ws:send_text(json.stringify({
                id = 1,
                connect = {
                    -- Ask for the donations channel only.
                    data = { channels = { "donations" } },
                },
            }))
        end,
        on_text = function(text)
            if gen ~= state.generation then
                return
            end

            -- Centrifugo ping.
            if util.centrifugo_ping(ws, text) then
                return
            end

            local ok, msg = pcall(json.parse, text)
            if not ok or type(msg) ~= "table" then
                return
            end

            if msg.id == 1 then
                if msg.error then
                    local err = msg.error
                    state.fatal = true
                    log(c2.LogLevel.Warning, "donatty: connect error " .. json.stringify(err))
                    system_message(
                        "Donatty: connection rejected ("
                            .. tostring(err.code)
                            .. " "
                            .. tostring(err.message)
                            .. "). Run /donations dt_token with a key that has donations:read."
                    )
                    return
                end
                if msg.connect then
                    local subs = msg.connect.subs
                    local channel = nil
                    if type(subs) == "table" then
                        for name in pairs(subs) do
                            if type(name) == "string" and name:sub(1, 10) == "donations:" then
                                channel = name
                                break
                            end
                        end
                    end
                    if channel == nil then
                        state.fatal = true
                        log(c2.LogLevel.Warning, "donatty: key has no donations channel")
                        system_message(
                            "Donatty: key has no donations access. Add the donations:read scope and run /donations dt_token again."
                        )
                    elseif not state.connected then
                        state.connected = true
                        log(c2.LogLevel.Info, "subscribed to Donatty notifications")
                        system_message("Donatty: connected")
                    end
                end
                return
            end

            if msg.push then
                handle_push(msg.push)
                return
            end

            if msg.disconnect then
                local code = msg.disconnect.code
                -- 3500-3999 and 4500-4999 are final refusals.
                if (code >= 3500 and code < 4000) or (code >= 4500 and code < 5000) then
                    final_disconnect(code, msg.disconnect.reason)
                end
                return
            end
        end,
        on_close = function()
            if gen ~= state.generation then
                return
            end
            state.connected = false
            state.ws = nil

            if state.fatal then
                return
            end

            if not state.warned then
                state.warned = true
                system_message("Donatty: connection closed. Reconnecting...")
            end

            log(c2.LogLevel.Warning, "donatty websocket closed, reconnecting")
            schedule_reconnect(15000)
        end,
    })
    state.ws = ws
end

connect = function()
    cancel_reconnect()
    if config.access_token == nil or config.access_token == "" then
        log(c2.LogLevel.Info, "no Donatty token configured, run /donations dt_token")
        return
    end

    local gen = util.new_generation(state)
    state.warned = false
    state.fatal = false

    -- Check the key once before opening the socket so a bad key produces a
    -- clear message instead of a silent reconnect loop.
    local url = API .. "/v1/donations?limit=1"
    util.request(c2.HTTPMethod.Get, url, config.access_token, nil, function(res)
        if gen ~= state.generation then
            return
        end
        if type(res) ~= "table" then
            log(c2.LogLevel.Warning, "unexpected Donatty /v1/donations response")
            schedule_reconnect(30000)
            return
        end
        open_socket(gen)
    end, function(err)
        if gen ~= state.generation then
            return
        end
        log(c2.LogLevel.Warning, "could not check Donatty key: " .. err)
        if util.is_auth_error(err) then
            system_message("Donatty: authorization failed. Create a key with donations:read and run /donations dt_token.")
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
        "dt_token",
        "Donatty",
        "Usage: /donations dt_token <secret key with donations:read>",
        connect
    )
    util.status_command(core, "Donatty", "dt_status", M.status)
    util.connect_later(core, config, "Donatty", "dt_token", connect)
end

function M.status()
    return util.status(
        config,
        state.connected,
        "dt_token",
        state.fatal and "connection failed (run /donations dt_token)"
    )
end

return M
