# Переменные окружения (БЕЗ значений)

## Сборка/разработка (хост)
- `DOCKER_HOST` — если используется удалённый Docker (обычно не нужно).

## Dev-VM (scripts/dev-vm.sh, scripts/dev-env.sh = make dev)
- `MB_IMMORTALWRT_URL` — URL образа ImmortalWrt aarch64 для QEMU (переопределение дефолта); кэш
  образа — `.dev-vm/cache/<имя файла>`, `make dev-down` его не трогает.
- `MB_VM_SSH_PORT` / `MB_VM_HTTP_PORT` — проброшенные SSH- и LuCI-порты dev-VM (дефолты в скриптах).
- `MB_VM_SUB_FILE` — файл с URL подписки для `make dev` (дефолт `.context/notes/vpnon-sub.local`).
- `MB_GEO_CACHE` — кэш geo-баз на хосте (дефолт `.dev-vm/cache/geo`, `make dev-down` не трогает);
  `MB_GEO_R2S` — откуда наполнять пустой кэш (дефолт `root@192.168.1.1`, scp по ключу);
  `MB_GEO_MIRRORS` — зеркала (дефолт — `DEFAULT_MIRRORS` из `geo.sh`).
- `MB_FIXTURE` (= `make dev FIXTURE=1`) — засев вариантов UI; `MB_FIXTURE_PORT` — порт HTTP-раздачи
  фикстуры на хосте (дефолт 18099, VM ходит на `https://10.0.2.2:<порт>`); `MB_FIXTURE_TLS` — каталог
  тестового CA и сертификата фикстуры (дефолт `.dev-vm/fixture-tls`, CA дописывается в bundle VM).
- `MB_PO2LMO` — необязательно. Порядок в `scripts/tools.sh lmo`: `MB_PO2LMO` → `po2lmo` в PATH →
  образ `monkey-business-tools` (`Dockerfile.tools`: po2lmo из `openwrt/luci@<pin>`
  `modules/luci-base/src`, jsDelivr → raw.githubusercontent; у lemon.c на jsDelivr 403).
- `MB_CLOCK_BIN` / `MB_CLOCK_CC` — необязательно. Порядок в `scripts/tools.sh clock`: `MB_CLOCK_BIN` →
  `MB_CLOCK_CC` → `aarch64-linux-musl-gcc` → gcc в образе tools (кэш `.make/tools/mb-incident-clock`,
  пересборка, если `scripts/incident-clock.c` новее).
- `MB_HOST`/`MB_PORT`/`MB_PASS` для `make setup` (`scripts/setup.sh`): `MB_PASS` — только
  неинтерактивные прогоны (sshpass); ключ ищется `~/.ssh/id_{ed25519,ecdsa,rsa}`, иначе создаётся.

## Рантайм на роутере (этап 3+)
- Секреты (токен подписки VPNON, ключи Reality) хранятся в UCI с правами 0600,
  НЕ в переменных окружения, НЕ в репозитории, НЕ логируются.

## Загрузка файлов (fetch.sh, geo.sh, ruset.sh, hysteria.sh)
Дефолты в самих скриптах; переопределять нужно разве что при отладке на медленном канале.
- `MB_FETCH_TIMEOUT` — общий лимит на одну загрузку.
- `MB_FETCH_CONNECT` — лимит на установление соединения (быстро отсечь мёртвый хост).
- `MB_FETCH_MIN_RATE` / `MB_FETCH_STALL` — порог скорости и окно: ниже порога дольше окна зеркало
  бросается. Ловит зеркало, которое соединение приняло, но данные не отдаёт.
- `MB_FETCH_SOCKS`, `MB_FETCH_XRAY_MATCH` — адрес socks-фолбэка и cmdline боевого xray.
- `MB_HY_SUM_TIMEOUT` — отдельный, укороченный лимит на релизный `hashes.txt` (килобайты против
  21МБ бинаря).
- `MB_HY_MIN_VOTES` — сколько зеркал должны отдать ОДНУ И ТУ ЖЕ сумму, чтобы она считалась
  подтверждённой (дефолт 2). Меньше — установка отменяется: одинокий (в т.ч. перехваченный) прокси
  не вправе авторизовать бинарь. Ничья двух версий — тоже отказ.
- `MB_HY_BIN_TIMEOUT` — лимит на скачивание самого бинаря (21МБ через gh-прокси идут минутами, и
  общий `MB_FETCH_TIMEOUT` тут короток).
- `MB_HY_LOCK_STALE` — возраст, после которого каталог-замок считается протухшим и подбирается
  (reboot/OOM посреди установки иначе блокировал бы кнопку навсегда).
- `MB_HY_MIRRORS`, `MB_HY_HASHES`, `MB_HY_BIN`, `MB_HY_STATE`, `MB_HY_CONF`, `MB_HY_LOCK` — пути и
  зеркала установщика hysteria (зеркала также читаются из UCI `monkey-business.hysteria.mirrors`).

## Подписка
- Реальная ссылка VPNON — у пользователя. В репозиторий/фикстуры НЕ коммитится.
  Для мока используется санитизированная фикстура (`scripts/capture-sub.sh`, этап 3).
