# Donations for Chatterino

[Русская версия](README.md)

Shows new donations as styled, highlighted messages in a Chatterino channel.
Ships with DonationAlerts, DonateX, DonatePay and Donatty providers; more
platforms can be added as provider modules.

```
Donation (DonationAlerts) | TestDonor | 500 ₽
This is a test donation
```

The platform name is tinted with that platform's color, separators are muted
grey, and the rest of the message uses the normal chat style. Donation text is
shown on a new line.

## Install

1. Download the archive from the releases page:
   <https://github.com/declider/chatterino-donations-plugin/releases/latest>
   (the file is `chatterino-donations-plugin.zip`).
2. Unpack it and move the `chatterino-donations-plugin` folder into the
   Chatterino plugins folder:
   - Windows: `%APPDATA%\Chatterino2\Plugins\`
   - Linux: `~/.local/share/chatterino/Plugins/`
   - macOS: `~/Library/Application Support/Chatterino2/Plugins/`
3. The folder must contain `init.lua`, `info.json`, `util.lua` and `providers/`.
4. Enable the plugin in **Settings → Plugins**. Chatterino must be built with
   `CHATTERINO_PLUGINS` (official nightly/release builds are).

When updating, replace the plugin files but keep `data/config.json` — it holds
your tokens.

If the plugin was already installed as `donationalerts`, you can keep that
folder name — the config in its `data/config.json` will keep working.

## Setup

All credentials are configured with chat commands — you never need to edit
`config.json`. The plugin creates and updates it for you in
`Plugins/chatterino-donations-plugin/data/config.json`.

### DonationAlerts

The provider uses DonationAlerts' OAuth **implicit** grant, so there is no client
secret to store — only an app ID and a token.

1. Register an application at
   <https://www.donationalerts.com/application/clients>. Use any redirect URI
   you can remember, e.g. `http://localhost` — it does not need to host
   anything, you only copy the token out of the address bar.
2. In any Chatterino channel run:

   ```
   /donations da_app <client_id> [redirect_uri]
   ```

   `client_id` is the app ID from the site. `redirect_uri` is optional and
   defaults to `http://localhost`.
3. Run `/donations da_login` and click the authorization link. Approve access. The
   browser lands on your redirect URI (an error page is fine).
4. Run `/donations da_token` with **either** the bare token or the whole redirect URL
   (`https://example.com/callback#access_token=...&token_type=Bearer&...`).
   The plugin extracts and URL-decodes the token.

### DonateX

DonateX has a simple external token, no OAuth dance:

1. Open the DonateX cabinet → **Settings → API and access**, copy the external
   token.
2. Run `/donations dx_token <token>` in any Chatterino channel.

### DonatePay

1. Open the DonatePay cabinet → **API**, copy your API key.
2. Run `/donations dp_token <key>` in any Chatterino channel.

### Donatty

1. Open <https://streamer.donatty.com/developers> and issue a **secret key**
   with the `donations:read` scope. Copy it immediately — it is shown once.
2. Run `/donations dt_token <key>` in any Chatterino channel.

Donatty keys expire after 30, 90 or 365 days. When one expires, issue a new key
and run `/donations dt_token` again.

## Commands

Every plugin command starts with `/donations`, so it stays out of the way of
normal Chatterino commands.

| Command | Description |
| --- | --- |
| `/donations da_app <client_id> [redirect_uri]` | Saves the DonationAlerts OAuth app. |
| `/donations da_login` | Prints the DonationAlerts authorization link. |
| `/donations da_token <token or URL>` | Saves a DonationAlerts token and connects. |
| `/donations da_status` | DonationAlerts connection state and target channel. |
| `/donations dx_token <token>` | Saves a DonateX external token and connects. |
| `/donations dx_status` | DonateX connection state and target channel. |
| `/donations dp_token <key>` | Saves a DonatePay API key and connects. |
| `/donations dp_status` | DonatePay connection state and target channel. |
| `/donations dt_token <key>` | Saves a Donatty secret key and connects. |
| `/donations dt_status` | Donatty connection state and target channel. |
| `/donations` | Status of every enabled provider. |
| `/donations test` | Posts one fake donation to check the layout. |
| `/donations icons` | Toggle platform logos on/off and save the setting. |
| `/donations channel <name>` | Post to a specific channel (`me` = current account). |

If you used an older version, the short `/da_*`, `/dx_*`, `/dp_*`, `/dt_*`
commands no longer exist — use the forms in the table above.

Each provider prints a `connected` message after the handshake succeeds, so
`token saved, connecting...` is followed by a real confirmation (or an error).

## Showing only donations in a split

Yes — Chatterino filters do exactly this. Filters are per split and a message
must pass all applied filters, so a single "show only" filter is enough.

1. **Settings → Filters → Add**, paste this expression:

   ```
   author.user_id == "chatterino-donations"
   ```

2. Open the split you want to use for donations, open the split menu (three
   dots) → **Set filters**, and select that filter.

Every donation message is stamped with the plugin-only user id
`chatterino-donations`, which a normal chatter cannot set. Do **not** filter on
`message.content startswith "Donation ("` — anyone can type that text in chat,
and the filter would let their message through too.

The filter works on Chatterino 2.5.x and newer.

## Icons / badges

Each provider declares an optional logo:

- DonationAlerts: favicon.
- DonateX: logo.
- DonatePay: favicon.
- Donatty: favicon.

Chatterino 2.5.x does not expose images to plugins, so no badge is shown there
— not even a text placeholder. `/donations icons` reports that logos are
unavailable on such a build. On a newer build with `c2.Image` the real logo
appears. Toggle logos with `/donations icons`; if an image fails to load it is
simply skipped. The platform name is always tinted with the provider color, so
messages stay distinguishable without icons.

## Config

The file is created and maintained by the plugin:

```json
{
  "channel": "",
  "show_icons": true,
  "providers": {
    "donationalerts": {
      "enabled": true,
      "client_id": "",
      "redirect_uri": "http://localhost",
      "access_token": ""
    },
    "donatex": {
      "enabled": true,
      "access_token": ""
    },
    "donatepay": {
      "enabled": true,
      "access_token": ""
    },
    "donatty": {
      "enabled": true,
      "access_token": ""
    }
  }
}
```

- `channel` — Twitch channel to post donations to. Empty = your own channel
  (the currently logged-in account). The channel must be open in Chatterino.
  Change it with `/donations channel <name>`.
- `show_icons` — show the platform logo. Toggle with `/donations icons`.
- `enabled` — set to `false` only if you want to turn a platform off completely.

Configs from the old flat layout (`client_id`/`access_token` at the top level)
are migrated automatically; tokens are kept.

## How it works

Core (`init.lua`):

- loads `config.json`, migrates old layouts, saves changes;
- resolves the target channel;
- renders donations as `c2.Message` with a tinted platform name, muted
  separators, the donation text on a new line, an optional logo (newer builds
  only) and a highlight;
- deduplicates by `provider:id`;
- starts every enabled provider and exposes `/donations`.

DonationAlerts (`providers/donationalerts.lua`): OAuth implicit token, then
`GET /api/v1/user/oauth` → Centrifugo WebSocket subscription to
`$alerts:donation_<user_id>`.

DonateX (`providers/donatex.lua`): external token, `POST
/api/public-donations-hub/negotiate`, then a raw SignalR JSON WebSocket session
(`DonationCreated` / `DonationRerun` events, ping replies, auto-reconnect).

DonatePay (`providers/donatepay.lua`): API key, `GET /api/v1/user` for the user
ID, `POST /api/v2/socket/token` for the connection and channel tokens, then a
Centrifugo v3.2 WebSocket subscription to `$public:<user_id>`.

Donatty (`providers/donatty.lua`): secret key in the connection
`Authorization` header, `GET /v1/donations?limit=1` to validate it, then a
Centrifugo v6 WebSocket. The server assigns the `donations:str_<id>` channel,
so no subscribe command is sent. It handles `donation.created`,
`donation.replayed` and `donation.moderated`; `PENDING` donations are shown only
after moderation passes.

## Adding another platform

Create `providers/<id>.lua` returning:

```lua
return {
    id = "myplatform",
    name = "My Platform",
    icon = { url = "https://example.com/logo.png", scale = 0.25,
             color = "#3ddc84" }, -- optional; color tints the platform name
    defaults = { enabled = true }, -- per-provider config keys
    start = function(api)
        -- api.config, api.save, api.log, api.later,
        -- api.channel, api.target_name, api.post, api.command
        api.command("my_status", function(ctx)
            ctx.channel:add_system_message("My Platform: status")
        end)
        api.post({ id = "1", username = "Ivan", amount = 5, currency = "USD",
                   message = "hi", created_at = "..." })
    end,
    status = function() return "connected" end, -- optional
}
```

Then add it to the `PROVIDERS` list at the top of `init.lua`. The core handles
config merging, rendering, logos, dedupe, channel lookup and `/donations`.
Provider subcommands are registered with `api.command` and run as
`/donations <name>`. For standard commands use `util.token_command` (token +
reconnect), `util.status_command` (status) and `util.connect_later` (delayed
startup).

## Tests

The self-check needs only Lua 5.4, not Chatterino:

```sh
lua tests/test_init.lua init.lua
```

It stubs the Chatterino API, drives all four providers, and checks commands,
message layout, and the shared helpers. The `config.json` it creates is
gitignored.

## Notes and limitations

- Chatterino's plugin API has no way to create a channel or a split. A channel
  only exists if the user opened it, so donations appear in a normal channel
  that must stay open. Use the filter above to make a donations-only split.
- Donations are delivered live only. Nothing that arrived while Chatterino was
  closed is replayed.
- Duplicate events are deduplicated by donation ID. DonateX `DonationRerun`
  events for the same donation are therefore not shown again. Donatty's
  `donation.replayed` event is deliberately shown again.
- DonationAlerts implicit-grant tokens cannot be refreshed; if one expires, run
  `/donations da_login` + `/donations da_token` again. DonateX and DonatePay tokens are long-lived.
  Donatty keys expire after 30, 90 or 365 days; issue a new one and run
  `/donations dt_token` again.
- Tokens are stored in plain text in the plugin data directory.
