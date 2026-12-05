-- Donations for Chatterino.
--
-- Displays new donations from one or more platforms as styled messages.
-- Each platform is a provider module in providers/<id>.lua returning:
--
--   id          unique provider id, also the config key
--   name        display name shown in chat
--   icon        optional chat badge: { url, scale, color }. `url` is used when
--               the Chatterino build supports c2.Image; older builds show no
--               badge. `color` tints the platform name in the message.
--   defaults    table of per-provider config defaults
--   start(api)  called once when the provider is enabled
--   status()    optional one-line status for the /donations command
--
-- The api passed to start():
--   config          provider config table (persist changes with save())
--   save()          write config.json
--   log(level, ...) write to the Chatterino log
--   later(fn, ms)   one-shot timer
--   channel()       target c2.Channel or nil
--   target_name()   target channel name or nil
--   post(donation)  normalize, dedupe and render a donation:
--                   { id, username, amount, currency, message, created_at }

local json = require("chatterino.json")
local util = require("util")

local CONFIG_FILE = "config.json"

local PROVIDERS = {
    -- Parentheses: Lua 5.4 require() returns (module, loaderdata).
    (require("providers.donationalerts")),
    (require("providers.donatex")),
    (require("providers.donatepay")),
    (require("providers.donatty")),
}

local DEFAULTS = { channel = "", show_icons = true, providers = {} }
for _, provider in ipairs(PROVIDERS) do
    local defaults = {}
    for key, value in pairs(provider.defaults or {}) do
        defaults[key] = value
    end
    DEFAULTS.providers[provider.id] = defaults
end

local config = {}
local seen = {}
local seen_count = 0
local test_seq = 0
local local_seq = 0

-- Provider subcommands, all reached through /donations <name>.
local subcommands = {}

local TEST_PROVIDER = { id = "test", name = "Test" }

local HIGHLIGHTED = c2.MessageFlag and c2.MessageFlag.Highlighted
local DONATION_USER_ID = "chatterino-donations"
local SEPARATOR_COLOR = "#8a8f98"
-- Elements with no render flags are skipped by Chatterino, so non-text
-- elements (images, linebreaks) must carry at least one.
local RENDER_FLAG = (c2.MessageElementFlag and (c2.MessageElementFlag.AlwaysShow or c2.MessageElementFlag.Misc)) or 1

local function log(level, ...)
    c2.log(level, ...)
end

local function copy_table(source)
    local out = {}
    for key, value in pairs(source) do
        if type(value) == "table" then
            out[key] = copy_table(value)
        else
            out[key] = value
        end
    end
    return out
end

-- config ---------------------------------------------------------------------

local function read_config()
    local file = io.open(CONFIG_FILE, "r")
    if not file then
        return nil
    end
    local raw = file:read("a")
    file:close()

    local ok, parsed = pcall(json.parse, raw)
    if not ok or type(parsed) ~= "table" then
        log(c2.LogLevel.Critical, "could not parse " .. CONFIG_FILE .. ": " .. tostring(parsed))
        return false
    end
    return parsed
end

local function save_config()
    local data = json.stringify(config, { pretty = true })
    local tmp = CONFIG_FILE .. ".tmp"
    local file = io.open(tmp, "w")
    if not file then
        log(c2.LogLevel.Critical, "could not open " .. tmp .. " for writing")
        return false
    end
    local ok, err = file:write(data)
    file:close()
    if not ok then
        os.remove(tmp)
        log(c2.LogLevel.Critical, "could not write " .. CONFIG_FILE .. ": " .. tostring(err))
        return false
    end

    -- Replace through a temp file so an interrupted write cannot truncate the
    -- real config and lose the tokens.
    os.remove(CONFIG_FILE)
    if os.rename(tmp, CONFIG_FILE) then
        return true
    end

    -- Some file locks block rename; fall back to writing in place. The temp
    -- file is kept if this also fails so the data is still recoverable.
    file = io.open(CONFIG_FILE, "w")
    if file then
        ok = file:write(data)
        file:close()
        if ok then
            os.remove(tmp)
            return true
        end
    end
    log(c2.LogLevel.Critical, "could not replace " .. CONFIG_FILE .. ", data kept in " .. tmp)
    return false
end

local function load_config()
    local loaded = read_config()

    if loaded == false then
        -- Broken config: keep it for inspection and start from defaults in
        -- memory without overwriting the unreadable file yet.
        local backup = CONFIG_FILE .. ".broken"
        os.remove(backup)
        if os.rename(CONFIG_FILE, backup) then
            log(c2.LogLevel.Warning, "unreadable " .. CONFIG_FILE .. " moved to " .. backup)
        end
        config = copy_table(DEFAULTS)
        return
    end

    if loaded == nil then
        config = copy_table(DEFAULTS)
        save_config()
        log(c2.LogLevel.Info, "created default config; use the /donations and provider commands to configure it")
        return
    end

    -- Migrate the old flat DonationAlerts config (pre-provider layout).
    local migrated = false
    if type(loaded.providers) ~= "table" then
        loaded.providers = {}
        if loaded.client_id ~= nil or loaded.access_token ~= nil or loaded.redirect_uri ~= nil then
            loaded.providers.donationalerts = {
                enabled = true,
                client_id = loaded.client_id or "",
                redirect_uri = loaded.redirect_uri or "http://localhost",
                access_token = loaded.access_token or "",
            }
            loaded.client_id = nil
            loaded.redirect_uri = nil
            loaded.access_token = nil
            migrated = true
            log(c2.LogLevel.Info, "migrated old config to the provider layout")
        end
    end

    config = loaded
    for key, value in pairs(DEFAULTS) do
        if key ~= "providers" and config[key] == nil then
            config[key] = value
        end
    end

    for id, defaults in pairs(DEFAULTS.providers) do
        local provider_config = config.providers[id]
        if type(provider_config) ~= "table" then
            provider_config = {}
            config.providers[id] = provider_config
        end
        for key, value in pairs(defaults) do
            if provider_config[key] == nil then
                provider_config[key] = value
            end
        end
    end

    if migrated then
        save_config()
    end
end

-- channel --------------------------------------------------------------------

local function target_name()
    local name = config.channel
    if name == nil or name == "" then
        local ok, account = pcall(c2.current_account)
        if ok and account and account:is_valid() then
            name = account:login()
        end
    end
    if name == nil or name == "" then
        return nil
    end
    return (name:gsub("^#", ""))
end

local function target_channel()
    local name = target_name()
    if not name then
        return nil
    end
    return c2.Channel.by_name(name)
end

-- rendering ------------------------------------------------------------------

local CURRENCY = {
    RUB = "₽",
    USD = "$",
    EUR = "€",
    BYN = "Br",
    KZT = "₸",
    UAH = "₴",
    BRL = "R$",
    TRY = "₺",
}

local function format_amount(amount, currency)
    local number = tonumber(amount)
    local text
    if number then
        text = string.format("%.2f", number):gsub("%.?0+$", "")
    else
        text = tostring(amount)
    end
    local symbol = CURRENCY[currency or ""]
    if symbol then
        return text .. " " .. symbol
    end
    return text .. (currency and (" " .. currency) or "")
end

local icon_cache = {}

-- Explicit spacing: Chatterino splits each text element on spaces and appends
-- one trailing space per word. Keep element texts free of padding spaces so the
-- words do not run together.
local function text(value, color)
    return {
        type = "text",
        text = value,
        color = color,
        trailing_space = true,
    }
end

local function icon_element(provider)
    if not config.show_icons or provider.icon == nil then
        return nil
    end

    -- Chatterino 2.5.x does not expose c2.Image; skip the badge entirely there
    -- instead of showing a text placeholder.
    if c2.Image == nil or c2.Image.from_url == nil then
        return nil
    end

    local cached = icon_cache[provider.id]
    if cached == nil then
        local ok, image = pcall(c2.Image.from_url, provider.icon.url, provider.icon.scale)
        if not ok then
            log(c2.LogLevel.Warning, "could not load icon for " .. provider.id .. ": " .. tostring(image))
            cached = false
        else
            cached = image
        end
        icon_cache[provider.id] = cached
    end

    if cached == false then
        return nil
    end

    return {
        type = "image",
        image = cached,
        flags = RENDER_FLAG,
        tooltip = util.html_escape(provider.name),
    }
end

local function donation_message(donation)
    local amount = format_amount(donation.amount, donation.currency)
    local username = donation.username
    if username == nil or username == "" then
        username = "anonymous"
    end
    username = util.clean(username)

    local plain = string.format(
        "Donation (%s) | %s | %s",
        donation.platform,
        username,
        amount
    )

    local elements = {
        text("Donation", "#ffcf6a"),
        text("(" .. donation.platform .. ")", donation.platform_color or "text"),
        text("|", SEPARATOR_COLOR),
        text(username, "#ff7ab2"),
        text("|", SEPARATOR_COLOR),
        text(amount, "text"),
    }

    if donation.icon then
        table.insert(elements, 1, donation.icon)
    end

    if donation.message ~= nil and donation.message ~= "" then
        local message = util.clean(donation.message)
        plain = plain .. "\n" .. message
        -- Linebreak elements need at least one render flag; with no flags
        -- Chatterino's hasAny(None) check skips them and the message stays on
        -- one line.
        elements[#elements + 1] = {
            type = "linebreak",
            flags = RENDER_FLAG,
            trailing_space = false,
        }
        elements[#elements + 1] = text(message, "text")
    end

    return c2.Message.new({
        id = "donation-" .. donation.provider_id .. "-" .. tostring(donation.id or "unknown"),
        -- A unique user id lets splits filter plugin donations safely:
        --   author.user_id == "chatterino-donations"
        login_name = "donation",
        display_name = "Donation",
        user_id = DONATION_USER_ID,
        message_text = plain,
        search_text = plain,
        channel_name = donation.channel_name or "",
        highlight_color = "#30ffd166",
        flags = HIGHLIGHTED,
        elements = elements,
    })
end

local function post_donation(provider, donation)
    donation = donation or {}
    donation.platform = donation.platform or provider.name
    donation.provider_id = provider.id
    donation.platform_color = donation.platform_color or (provider.icon and provider.icon.color)

    local name = target_name()
    local channel = name and c2.Channel.by_name(name)
    if not channel then
        log(c2.LogLevel.Warning, "target channel is not open, dropping " .. provider.id .. " donation")
        return false
    end

    donation.icon = icon_element(provider)
    donation.channel_name = donation.channel_name or name

    if donation.id == nil then
        -- Give ids to providers that omit them so messages never share an id.
        local_seq = local_seq + 1
        donation.id = "local-" .. local_seq
    end

    local key = provider.id .. ":" .. tostring(donation.id)
    if seen[key] then
        return false
    end
    seen[key] = true
    seen_count = seen_count + 1
    if seen_count > 200 then
        seen = { [key] = true }
        seen_count = 1
    end

    log(c2.LogLevel.Info, "new " .. provider.id .. " donation " .. tostring(donation.id) .. " from " .. tostring(donation.username))
    channel:add_message(donation_message(donation))
    return true
end

-- provider startup -----------------------------------------------------------

local function make_api(provider, provider_config)
    return {
        config = provider_config,
        save = save_config,
        log = log,
        later = function(callback, delay)
            c2.later(callback, delay)
        end,
        channel = target_channel,
        target_name = target_name,
        post = function(donation)
            return post_donation(provider, donation)
        end,
        command = function(name, handler)
            subcommands[name] = handler
        end,
    }
end

c2.register_command("/donations", function(ctx)
    local sub = ctx.words and ctx.words[2]
    local handler = sub and subcommands[sub]
    if handler then
        -- Give the handler the usual words layout with the command at [1], so
        -- existing token/argument helpers keep working.
        local words = { ctx.words[1] }
        for i = 3, #ctx.words do
            words[#words + 1] = ctx.words[i]
        end
        handler({ words = words, channel = ctx.channel })
        return
    end

    if sub == "icons" then
        if c2.Image == nil or c2.Image.from_url == nil then
            ctx.channel:add_system_message(
                "Donations: this Chatterino build cannot render images, so platform logos are unavailable."
            )
            return
        end
        config.show_icons = not config.show_icons
        save_config()
        ctx.channel:add_system_message(
            "Donations: platform icons " .. (config.show_icons and "enabled" or "disabled")
        )
        return
    end

    if ctx.words and ctx.words[2] == "channel" then
        local name = table.concat(ctx.words, " ", 3):gsub("^%s+", ""):gsub("%s+$", "")
        if name == "" or name == "me" or name == "default" then
            config.channel = ""
        else
            config.channel = name:gsub("^#", "")
        end
        save_config()
        ctx.channel:add_system_message(
            "Donations: target channel " .. (target_name() or "(current account)")
        )
        return
    end

    if ctx.words and ctx.words[2] == "test" then
        test_seq = test_seq + 1
        local posted = post_donation(TEST_PROVIDER, {
            id = "test-" .. test_seq,
            platform = "Test",
            platform_color = SEPARATOR_COLOR,
            username = "TestDonor",
            amount = 500,
            currency = "RUB",
            message = "This is a test donation",
        })
        if not posted then
            ctx.channel:add_system_message("Donations: target channel is not open.")
        end
        return
    end

    local parts = {}
    for _, provider in ipairs(PROVIDERS) do
        local provider_config = config.providers[provider.id]
        if provider_config and provider_config.enabled then
            local ok, status = true, "enabled"
            if provider.status then
                ok, status = pcall(provider.status)
            end
            parts[#parts + 1] = provider.name .. ": " .. (ok and tostring(status) or "error")
        end
    end
    if #parts == 0 then
        parts[1] = "no providers enabled"
    end
    ctx.channel:add_system_message("Donations | " .. table.concat(parts, " | "))
end)

load_config()

for _, provider in ipairs(PROVIDERS) do
    local provider_config = config.providers[provider.id]
    if provider_config and provider_config.enabled then
        local ok, err = pcall(provider.start, make_api(provider, provider_config))
        if not ok then
            log(c2.LogLevel.Critical, "failed to start provider " .. provider.id .. ": " .. tostring(err))
        end
    else
        log(c2.LogLevel.Info, "provider " .. provider.id .. " is disabled")
    end
end
