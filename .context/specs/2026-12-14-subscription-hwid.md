# Спека: HWID при загрузке подписки

Статус: утверждена 2026-12-14 · сессии: S1 спека, S2 backend + тесты, S3 UI + ревью + живая проверка · ветка `feat/subscription-hwid` (от `dev`) · 2026-12-14

## Проблема

С 15.12.2026 панель xConnect (Remnawave с HWID Device Limit) отдаёт настоящие узлы только
клиентам, которые присылают `x-hwid`. Наш `runtime/net.uc → fetchSubscription` ходит голым curl
(UA `curl/8.x`, без заголовков устройства). Панель отвечает `200` со списком-заглушкой:

- 4 × `vless://00000000-0000-0000-0000-00000000000N@<хост подписки>:443?security=none&type=tcp`;
- remarks: «Включите в приложении отправку HWID…», «Или используйте Happ / Incy», «Бот: …»,
  «Поддержка: …».

Парсер принимает заглушки за валидные VLESS. `subscriptionUpdate` заменяет ими рабочий список, и
настоящие серверы xConnect на роутере уже затёрты (проверено на R2S 2026-12-14).

Стоковый Remnawave на запрос без HWID отвечает `404`. Ответ может нести заголовки
`x-hwid-active`, `x-hwid-not-supported`, `x-hwid-max-devices-reached`, `x-hwid-limit`
(docs.rw/docs/features/hwid-device-limit). xConnect вместо `404` отдаёт заглушки и этих
заголовков не шлёт.

## Решения (интервью 2026-12-14)

| # | Решение |
|---|---------|
| D1 | HWID берётся из реального железа, на котором запущено приложение. Ничего не генерируется и не хранится |
| D2 | dev-VM помечается `monkey-business.global.dev='1'` (выставляет `make dev` при provision). При dev HWID не отправляется вообще |
| D3 | Заголовки: `x-hwid`, `x-device-os`, `x-ver-os`, `x-device-model`, `User-Agent: monkey-business/<версия>` |
| D4 | Тумблер `send_hwid` на каждой подписке, три состояния: нет опции = авто (не шлём, но можно автовключить), `1` = шлём, `0` = выключен вручную (автовключения нет). Автовключение — только из «авто» и только когда панель явно требует HWID |
| D5 | Заглушки и отказ по лимиту детектируются. Список серверов не трогаем, возвращаем внятную ошибку |
| D6 | Проверка: регрессионные тесты + один живой запрос с R2S с его настоящим HWID |
| D7 | Хостнеймы серверов VPNON в `specs/2026-06-30-…` и `test/unit/generator_test.uc` заменить на `example.net`. Историю не переписывать: URL, токенов и учёток подписок в ней нет (проверены все 179 коммитов) |

## Источники HWID (исследование)

Целевые платформы: OpenWrt/ImmortalWrt. Цепочка по приоритету, берётся первый валидный источник:

| # | Источник | Где встречается | R2S Plus |
|---|----------|-----------------|----------|
| 1 | `/sys/firmware/devicetree/base/serial-number` | ARM/DT: Rockchip, Allwinner, BCM27xx (RPi), часть MediaTek | `7b4e…9686` |
| 2 | `/proc/cpuinfo`, строка `Serial` | arm/arm64; дублирует №1, нужен для старых ядер без DT-узла | `7b4e…9686` |
| 3 | `/sys/class/dmi/id/product_uuid`, затем `board_serial` | x86 (DMI/SMBIOS) | нет |
| 4 | `/etc/board.json` → `system.label_macaddr` | MIPS/MediaTek/QCA-роутеры: заводской MAC из factory/ART по DTS `label-mac-device` | нет |
| 5 | MAC физического NIC с `addr_assign_type=0`, сначала WAN-устройство из board.json, потом остальные `eth*` по имени; затем `/sys/class/ieee80211/phy*/macaddress` | универсальный фолбэк | `c6:98:5f:51:7b:2f` (u-boot выводит MAC из серийника) |

Значение мусорное — источник пропускается. Мусор: пусто, только нули или только `F`; DMI-заглушки
`03000200-0400-0500-0006-000700080009`, `To be filled by O.E.M.`, `Default string`, `0123456789`,
`Not Specified`; MAC multicast, нулевой или broadcast.

Отвергнуты:

- CID SD/eMMC — меняется вместе с картой;
- `/etc/machine-id` — в OpenWrt нет;
- `fw_printenv` (`serial#`/`ethaddr`) — есть не везде, переменные перезаписываемые;
- сырой `nvmem` (efuse/OTP) — бинарный, формат зависит от SoC, на ARM дублирует №1;
- hostname и IP — не железо.

Значение хэшируется: `x-hwid = первые 32 hex от sha256("monkey-business:" + значение)`. Сырой
серийник наружу не уходит. В ucode нет digest-модуля, поэтому хэш считается через `sha256sum`
(busybox) с передачей значения по stdin.

Нет ни одного источника → HWID недоступен. Тогда заголовки не шлются, а в ошибке будет
`hwid_unavailable`.

## Заголовки устройства

- `x-device-os`: `DISTRIB_ID` из `/etc/openwrt_release` (`OpenWrt` / `ImmortalWrt`).
- `x-ver-os`: `DISTRIB_RELEASE`.
- `x-device-model`: `/tmp/sysinfo/model`.
- `User-Agent: monkey-business/<версия пакета>`. UA шлётся ВСЕГДА, в том числе при выключенном
  тумблере: `curl/x` светится в кабинете провайдера и режется некоторыми сервисами.

Значения санитизируются: печатный ASCII, ≤ 128 символов. Передаются строками `header = …` в
приватном `curl.conf`, а не через argv.

## Поток `subscription_update`

1. Тянем подписку. Если `send_hwid=1`, HWID доступен и `dev≠1`, добавляем `x-hwid` и `x-device-*`.
   curl без `-f`: код ответа нужен, чтобы разобрать `404`.
2. Классифицируем ответ:
   - **требует HWID**: `404` + (заголовок `x-hwid-*` или слово `HWID` в теле), либо заглушки
     (см. ниже) с `HWID` в remarks;
   - **лимит устройств**: `x-hwid-max-devices-reached: true`;
   - **заглушки без пояснения**: сработал детектор, но слова `HWID` нет;
   - иначе как сейчас (`fetch failed` при не-2xx, иначе парсинг).
3. Ответ «требует HWID», `send_hwid` не задан (авто), HWID доступен и не dev → пишем
   `send_hwid=1` и сразу повторяем запрос с заголовками (один раз). При `send_hwid=0` (выключен
   вручную) → `hwid_required` без повтора.
4. Ответ после шага 3 всё ещё не настоящий → ошибка. Серверы не трогаем, `kept` = текущее число.

Детектор заглушек (одно из условий для КАЖДОГО узла ответа):

- UUID/пароль совпадает с `^0{8}-0{4}-0{4}-0{4}-0{8}[0-9a-f]{4}$`;
- адрес = хост URL подписки и `security=none`.

Новые ошибки RPC (тексты в UI, EN + ru.po):

| error | Когда |
|-------|-------|
| `hwid_required` | панель требует HWID, а тумблер выключен вручную (`send_hwid=0`) |
| `hwid_rejected` | HWID отправлен, но панель всё равно отдала заглушки |
| `hwid_device_limit` | `x-hwid-max-devices-reached` |
| `hwid_unavailable` | на железе не найден ни один источник HWID |
| `hwid_dev` | `global.dev=1`: на стенде HWID не шлётся |
| `placeholder_servers` | заглушки без явного упоминания HWID |

## Хранение и UI

- UCI: `monkey-business.<sub>.send_hwid`: нет = авто, `1` = вкл., `0` = выкл. вручную.
  `subscription_add` опцию не пишет. Чекбокс в UI: отмечен ⇔ `1`. Снятие пишет `0`, отметка
  пишет `1`; вернуть «авто» из UI нельзя (и не нужно).
- Автовключение пишет опцию под `withMutation`, в той же транзакции, что и список серверов.
  Опция пишется, даже если повтор не удался: панель ведь явно попросила HWID.
- UI: тумблер «Send device ID (HWID)» в форме подписки. `srv/subpanel.js` уже 247 строк, поэтому
  тумблер живёт в новом модуле. Тексты ошибок выше — через существующий маппинг ошибок
  подписки.
- `make dev` (`scripts/dev-env.sh provision`) ставит `global.dev=1`. Боевой
  `root/etc/config/monkey-business` опцию не содержит.

## Модули

| Файл | Что |
|------|-----|
| `src/runtime/hwid.uc` (новый) | цепочка источников, фильтр мусора, хэш; чтение через инжектируемые `readfile`/`sh` |
| `src/runtime/device-headers.uc` (новый) | os/ver/model/UA + санитизация |
| `src/runtime/net.uc` | `fetchSubscription(url, opts)` → `{ status, body, userinfo, hwid_headers }`, заголовки в `curl.conf`, без `-f` |
| `src/parser/placeholder.uc` (новый) | детектор заглушек и HWID-подсказки |
| `src/rpcd/sub-fetch.uc` (новый) | классификация, автовключение, один повтор, новые ошибки, `settle` |
| `src/rpcd/subscription.uc` | вызов `fetchChecked`, `send_hwid` в транзакции списка |
| `src/runtime/sub-hwid.uc` (новый) | ctx: `deviceHwid`, `fetchSubscription(url, hwid)` |
| `src/runtime/sub-store.uc` (новый) | ctx: `setSendHwid` (UI), `enableSendHwid` (только из «авто», url не менялся) |
| `src/runtime/version.uc` (новый) | `VERSION` для UA; lint сверяет с CHANGELOG |
| `root/usr/share/rpcd/ucode/monkey-business.uc` | спред `subHwidRuntime`/`subStoreRuntime`, `send_hwid` в `storeSubscription`; dev — `getGlobal().dev` |
| `luci/…/srv/` | тумблер + тексты ошибок |
| `scripts/dev-env.sh` | `global.dev=1` |

## DoD

- [x] Подписка с заглушками НЕ затирает список (регрессионный тест на живой форме ответа xConnect,
      обезличенной).
- [x] `404`/заглушки с `HWID` → `send_hwid` включается сам → повтор с заголовками → настоящий
      список.
- [x] `send_hwid=0` → заголовок `x-hwid` не уходит; UA `monkey-business/<ver>` уходит всегда.
- [x] `global.dev=1` → `x-hwid` не уходит никогда, ошибка `hwid_dev`.
- [x] Цепочка источников HWID покрыта тестами: каждый источник, мусор, порядок, отсутствие всех.
- [x] URL, HWID и серийник не попадают ни в argv, ни в syslog.
- [x] Хостнеймы VPNON в дереве заменены.
- [ ] `make lint check test-unit` зелёные; ревью `code-reviewer`; один живой curl с R2S с HWID
      устройства возвращает не-заглушки.
      2026-12-14: не достижимо — xConnect принял HWID, опознал роутер (`profile-title` «Xconnect : роутер»)
      и отдал заглушки «Подключение роутера — отдельная услуга». Политика провайдера, не код;
      результат `hwid_rejected`, список не затёрт.
- [x] `.context/` и CHANGELOG (EN+RU) обновлены.
