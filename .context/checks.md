# Проверки

Все проверки гоняются в Linux-контейнере (`Dockerfile.test`, alpine+ucode+shellcheck),
т.к. macOS-хост не имеет ucode/nftables/netns.

| Что | Команда | Уровень |
|-----|---------|---------|
| Синтаксис ucode (types-эквивалент) | `make check` | T1 |
| Линт (shellcheck + ucode + синтаксис JS + ESLint + Prettier) | `make lint` | T1 |
| Автоформат JS (eslint --fix + prettier --write) | `make fmt` | — |
| Unit/snapshot тесты (ucode, sh, node:test) | `make test-unit` | T2/T4 |
| Интеграция (netns) | `make test-integ` | T3 |
| Всё разом | `make test` | — |
| Обновить образ проверок | `make test-build` | — (нужна сеть) |
| Сборка ipk | `make package` | T2 (нужен OpenWrt SDK) |
| Сверка UI с макетом (pixel diff + замер, А.2) | `make ui-diff SCREEN=servers WIDTH=1280` | T3 (стенд, глобальный Playwright; на хосте) |
| Dev-стенд | `make dev` (поднять) / `make dev FIXTURE=1` (с вариантами UI) / `make dev-down` (погасить и сбросить) / `make dev-ssh` | T2 (нужен qemu, sshpass) |

ESLint и Prettier берутся из `node_modules`. `make lint`/`fmt` зависят от `make deps`: нет
`node_modules/.bin/{eslint,prettier}` — `npm ci` в образе проверок (один раз, нужна сеть); контейнер
видит их через монтирование `/w`. Первый запуск на новой машине — `make setup HOST=…`.

Перед коммитом минимум: `make lint && make check && make test-unit` зелёные.
Записать `.claude/.verify-state.json` с актуальным tier/result.

## Сети нет / Docker Hub недоступен

Проверки сетью не пользуются: образ берётся с диска, пересборка — только когда образа нет или
`Dockerfile.test` менялся (`scripts/docker-image.sh`). Сборка не прошла, а образ есть — печатается
предупреждение и проверки идут дальше. Подробности и правило — `decisions/2026-08-07-offline-checks.md`.

Если образа нет вовсе, а деплой нужен сейчас: `MB_SKIP_CHECKS=1 make deploy HOST=root@<ip>` (nushell:
`with-env {MB_SKIP_CHECKS: "1"} { make deploy HOST=root@<ip> }`).
