# Донаты для Chatterino

[English version](README.en.md)

Показывает новые донаты как оформленные подсвеченные сообщения в канале
Chatterino. Поддерживаются DonationAlerts, DonateX, DonatePay и Donatty;
другие платформы можно добавить отдельными модулями-провайдерами.

```
Donation (DonationAlerts) | TestDonor | 500 ₽
This is a test donation
```

Название платформы окрашивается в её цвет, разделители — приглушённо-серые,
остальной текст использует обычный стиль чата. Текст доната выводится на новой
строке.

## Установка

Скопируйте содержимое репозитория в каталог плагина
`chatterino-donations-plugin`:

- Windows: `%APPDATA%\Chatterino2\Plugins\chatterino-donations-plugin\`
- Linux: `~/.local/share/chatterino/Plugins/chatterino-donations-plugin/`
- macOS: `~/Library/Application Support/Chatterino2/Plugins/chatterino-donations-plugin/`

Внутри должны лежать `init.lua`, `info.json`, `util.lua` и папка `providers/`.

Если плагин уже был установлен как `donationalerts`, папку можно не
переименовывать — конфиг в её `data/config.json` продолжит работать.

Включите плагин в **Настройки → Плагины**. Chatterino должен быть собран с
`CHATTERINO_PLUGINS` (официальные nightly/release сборки подходят).

## Настройка

Все ключи настраиваются командами в чате — вручную редактировать
`config.json` не нужно. Плагин сам создаёт и обновляет файл
`Plugins/chatterino-donations-plugin/data/config.json`.

### DonationAlerts

Провайдер использует OAuth **implicit** grant, поэтому client secret хранить не
нужно — только ID приложения и токен.

1. Зарегистрируйте приложение на
   <https://www.donationalerts.com/application/clients>. В качестве redirect URI
   укажите любой запоминающийся адрес, например `http://localhost` — принимать
   запросы он не должен, токен вы просто скопируете из адресной строки.
2. В любом канале Chatterino выполните:

   ```
   /da_app <client_id> [redirect_uri]
   ```

   `client_id` — ID приложения с сайта. `redirect_uri` необязателен, по
   умолчанию используется `http://localhost`.
3. Выполните `/da_login` и откройте ссылку авторизации. Разрешите доступ.
   Браузер перейдёт на redirect URI (страница с ошибкой — это нормально).
4. Выполните `/da_token` и передайте **либо** сам токен, **либо** полный URL
   после редиректа
   (`https://example.com/callback#access_token=...&token_type=Bearer&...`).
   Плагин извлечёт токен и раскодирует его.

### DonateX

У DonateX простой внешний токен, без OAuth:

1. Откройте кабинет DonateX → **Настройки → API и доступ**, скопируйте внешний
   токен.
2. Выполните `/dx_token <token>` в любом канале Chatterino.

### DonatePay

1. Откройте кабинет DonatePay → **API**, скопируйте API-ключ.
2. Выполните `/dp_token <key>` в любом канале Chatterino.

### Donatty

1. Откройте <https://streamer.donatty.com/developers> и выпустите **секретный
   ключ** с правом `donations:read`. Скопируйте его сразу — он показывается
   только один раз.
2. Выполните `/dt_token <key>` в любом канале Chatterino.

Ключи Donatty действуют 30, 90 или 365 дней. Когда ключ истечёт, выпустите новый
и снова выполните `/dt_token`.

## Команды

| Команда | Описание |
| --- | --- |
| `/da_app <client_id> [redirect_uri]` | Сохраняет OAuth-приложение DonationAlerts. |
| `/da_login` | Показывает ссылку авторизации DonationAlerts. |
| `/da_token <token или URL>` | Сохраняет токен DonationAlerts и подключается. |
| `/da_status` | Состояние DonationAlerts и целевой канал. |
| `/dx_token <token>` | Сохраняет внешний токен DonateX и подключается. |
| `/dx_status` | Состояние DonateX и целевой канал. |
| `/dp_token <key>` | Сохраняет API-ключ DonatePay и подключается. |
| `/dp_status` | Состояние DonatePay и целевой канал. |
| `/dt_token <key>` | Сохраняет секретный ключ Donatty и подключается. |
| `/dt_status` | Состояние Donatty и целевой канал. |
| `/donations` | Состояние всех включённых провайдеров. |
| `/donations test` | Отправляет один тестовый донат для проверки оформления. |
| `/donations icons` | Включает или выключает логотипы платформ и сохраняет настройку. |
| `/donations channel <name>` | Меняет целевой канал (`me` — текущий аккаунт). |

После успешного рукопожатия каждый провайдер пишет `connected`, поэтому за
`token saved, connecting...` следует реальное подтверждение (или ошибка).

## Только донаты в отдельном сплите

Да, для этого подходят фильтры Chatterino. Фильтры задаются для сплита, и
сообщение должно пройти все применённые фильтры, поэтому одного фильтра
«показывать только это» достаточно.

1. **Настройки → Фильтры → Добавить**, вставьте выражение:

   ```
   author.user_id == "chatterino-donations"
   ```

2. Откройте нужный сплит, вызовите меню сплита (три точки) → **Задать
   фильтры** и выберите этот фильтр.

Каждому сообщению о донате выставляется служебный user id
`chatterino-donations`, который обычный зритель задать не может. **Не**
используйте фильтр `message.content startswith "Donation ("` — такой текст
может написать кто угодно, и фильтр пропустит его сообщение.

Фильтр работает в Chatterino 2.5.x и новее.

## Иконки

Каждый провайдер объявляет необязательный логотип:

- DonationAlerts: favicon.
- DonateX: логотип.
- DonatePay: favicon.
- Donatty: favicon.

Chatterino 2.5.x не даёт плагинам доступ к изображениям, поэтому там значок не
показывается — даже в виде текстовой заглушки. Команда `/donations icons` в
такой сборке честно сообщает, что логотипы недоступны. В более новых сборках с
`c2.Image` появляется настоящий логотип. Переключать логотипы можно командой
`/donations icons`; если изображение не загрузилось, оно просто пропускается.
Название платформы всегда окрашено в цвет провайдера, так что сообщения
различаются и без иконок.

## Конфиг

Файл создаётся и обслуживается плагином:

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

- `channel` — Twitch-канал, куда отправлять донаты. Пустое значение — свой канал
  (текущий авторизованный аккаунт). Канал должен быть открыт в Chatterino.
  Меняется командой `/donations channel <name>`.
- `show_icons` — показывать логотип платформы. Переключается командой
  `/donations icons`.
- `enabled` — поставьте `false`, только если хотите полностью отключить
  платформу.

Конфиги старого плоского формата (`client_id`/`access_token` на верхнем уровне)
переносятся автоматически, токены сохраняются.

## Как это работает

Ядро (`init.lua`):

- загружает `config.json`, переносит старые форматы, сохраняет изменения;
- определяет целевой канал;
- рисует донаты через `c2.Message`: цветное название платформы, приглушённые
  разделители, текст доната с новой строки, необязательный логотип (только в
  новых сборках) и подсветка;
- убирает дубликаты по `provider:id`;
- запускает всех включённых провайдеров и обрабатывает `/donations`.

DonationAlerts (`providers/donationalerts.lua`): OAuth implicit token, затем
`GET /api/v1/user/oauth` → подписка через Centrifugo WebSocket на
`$alerts:donation_<user_id>`.

DonateX (`providers/donatex.lua`): внешний токен, `POST
/api/public-donations-hub/negotiate`, затем обычная SignalR JSON-сессия через
WebSocket (события `DonationCreated` / `DonationRerun`, ответы на ping,
автопереподключение).

DonatePay (`providers/donatepay.lua`): API-ключ, `GET /api/v1/user` для ID
пользователя, `POST /api/v2/socket/token` для токенов соединения и канала,
затем подписка Centrifugo v3.2 через WebSocket на `$public:<user_id>`.

Donatty (`providers/donatty.lua`): секретный ключ в заголовке
`Authorization`, проверка через `GET /v1/donations?limit=1`, затем Centrifugo
v6 через WebSocket. Сервер сам назначает канал `donations:str_<id>`, поэтому
отдельная команда подписки не отправляется. Обрабатываются `donation.created`,
`donation.replayed` и `donation.moderated`; донаты в статусе `PENDING`
показываются только после успешной модерации.

## Как добавить платформу

Создайте `providers/<id>.lua`, возвращающий:

```lua
return {
    id = "myplatform",
    name = "My Platform",
    icon = { url = "https://example.com/logo.png", scale = 0.25,
             color = "#3ddc84" }, -- необязательно; цвет названия платформы
    defaults = { enabled = true }, -- ключи конфига провайдера
    start = function(api)
        -- api.config, api.save, api.log, api.later,
        -- api.channel, api.target_name, api.post
        api.post({ id = "1", username = "Ivan", amount = 5, currency = "USD",
                   message = "hi", created_at = "..." })
    end,
    status = function() return "connected" end, -- необязательно
}
```

Затем добавьте модуль в список `PROVIDERS` в начале `init.lua`. Ядро берёт на
себя слияние конфига, отрисовку, логотипы, дедупликацию, поиск канала и
`/donations`. Для стандартных команд используйте `util.token_command`
(токен + переподключение), `util.status_command` (статус) и
`util.connect_later` (отложенный старт).

## Тесты

Самопроверка не требует Chatterino — нужен только Lua 5.4:

```sh
lua tests/test_init.lua init.lua
```

Тест подменяет API Chatterino, прогоняет все четыре провайдера и проверяет
команды, разметку сообщения и общие хелперы. Файл `config.json`, который он
создаёт, исключён из репозитория.

## Ограничения

- В API плагинов Chatterino нет способа создать канал или сплит. Канал
  существует, только если пользователь его открыл, поэтому донаты приходят в
  обычный канал, который должен оставаться открытым. Для отдельного сплита
  используйте фильтр выше.
- Донаты доставляются только в реальном времени. То, что пришло при закрытом
  Chatterino, не воспроизводится.
- Дубликаты отсекаются по ID доната. Поэтому события `DonationRerun` от DonateX
  для того же доната повторно не показываются. Событие `donation.replayed` от
  Donatty намеренно показывается снова.
- Токены DonationAlerts, полученные через implicit grant, нельзя обновить; если
  токен истёк, выполните `/da_login` и `/da_token` заново. Токены DonateX и
  DonatePay долгоживущие. Ключи Donatty действуют 30, 90 или 365 дней; выпустите
  новый и снова выполните `/dt_token`.
- Токены хранятся в открытом виде в каталоге данных плагина.
