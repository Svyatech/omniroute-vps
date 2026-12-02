# OmniRoute stack

Один репозиторий и **одна точка входа** для локального запуска и VPS.
Внутри нет исходников OmniRoute — только Docker Compose, Caddy, Makefile и
скрипты. Приложение берётся официальным образом
`cheaperinference/omniroute` (3.8.54, pinned by digest).

```
Интернет ──80/443──> Caddy (HTTPS)
                         │
                         ▼
                 omniroute:20128  (внутри compose-сети)
                         │
                         ▼
                       Redis
```

## Один Makefile, два режима

`make` сам определяет, где он запущен:

| Условие | Режим |
| --- | --- |
| есть корневой `.env` | `vps` |
| есть `_local/.env` | `local` |
| macOS | `local` |
| Linux + root | `vps` |
| остальное | `local` |

Посмотреть режим:

```bash
make mode
```

Принудительно:

```bash
MODE=local make up
MODE=vps   make up
```

## Локально (Mac)

```bash
make deploy
```

Это создаст `_local/.env`, скачает образ и поднимет Redis + OmniRoute +
локальный Caddy. Никакого root, UFW и Let's Encrypt.

Пароль админки по умолчанию: **`TemP1`** (меняется в дашборде после входа).

Адреса:

- напрямую: `http://127.0.0.1:20128/login`
- через Caddy: `https://localhost:8443/login` (самоподписанный сертификат)

```bash
make show      # URL + пароль
make health
make down
make reset     # DESTRUCTIVE: удалить локальные volumes
```

Шаблоны локального стека лежат в `local/` и коммитятся. Runtime-состояние
(`.env`, секреты) — в `_local/`, которая целиком в `.gitignore`:

```
local/                 # коммитится: compose override, Caddyfile, init script
_local/                # gitignored: .env + runtime
```

`_local/` можно удалить в любой момент: `make deploy` создаст её заново.

## VPS

Требования: Ubuntu 22.04/24.04 x86_64, 1 ГБ RAM (лучше 2 ГБ), публичный IPv4,
открытые 80/443, root по SSH.

```bash
ssh root@<VPS_IP>
git clone https://github.com/Svyatech/omniroute-vps.git /opt/omniroute
cd /opt/omniroute
sudo make deploy
```

`sudo make deploy` сам:

1. поставит Docker Engine + Compose, создаст swap 2 ГБ и настроит UFW;
2. сгенерирует `.env` и домен `<IP>.nip.io`;
3. скачает образы;
4. поднимет OmniRoute + Redis + Caddy;
5. напечатает URL и пароль.

Пароль админки по умолчанию: **`TemP1`**. После первого входа сразу смени его
в **Settings → Security**.

Через 30–60 секунд Caddy выпустит сертификат:

```bash
make health
make show
```

Дашборд: `https://<IP>.nip.io/login`.

## Команды

| Команда | Действие |
| --- | --- |
| `make deploy` | первый деплой в текущем режиме |
| `make mode` | показать режим и env-файл |
| `make build` | скачать/pull образы (компилировать нечего) |
| `make up` / `make start` | запустить стек |
| `make down` | остановить и удалить контейнеры (данные остаются) |
| `make stop` | остановить, не удаляя |
| `make restart` | перезапустить |
| `make recreate` | пересоздать после правки env |
| `make ps` | статус |
| `make logs SERVICE=omniroute` | логи (`omniroute`, `caddy`, `redis`, локально `caddy-local`) |
| `make health` | проверить `/healthz` |
| `make show` | режим, URL, пароль |
| `make password` | только пароль |
| `make shell` | shell внутри контейнера |
| `make config` | проверить compose |
| `make update` | pull + пересоздать |
| `make backup` | бэкап только SQLite-БД в `./backups` |
| `make backup-full` | бэкап всего data-volume |
| `make restore FILE=...` | восстановить БД из файла |
| `make reset` | **удалить контейнеры и данные** |

`make init` идемпотентен: существующий `.env` / `_local/.env` не перезаписывает.

## Настройки памяти

VPS-профиль (1 ГБ + swap) находится в `.env`:

```dotenv
OMNIROUTE_MEMORY_MB=512
OMNIROUTE_MEMORY_LIMIT=820m
OMNIROUTE_MEMSWAP_LIMIT=1820m
```

После апгрейда до 2 ГБ:

```dotenv
OMNIROUTE_MEMORY_MB=1536
OMNIROUTE_MEMORY_LIMIT=2g
OMNIROUTE_MEMSWAP_LIMIT=3g
```

```bash
make recreate
```

Локально профиль мягче: `_local/.env` даёт 1 ГБ heap и лимит 2 ГБ.

## Провайдеры и клиенты

1. Войди в дашборд, смени пароль в **Settings → Security**.
2. **Providers** → Codex (OAuth), OpenCode Go (API key), остальные.
3. **API Keys** → создай ключ для Mac/агентов.
4. На клиенте укажи `https://<домен>/v1` (VPS) или
   `http://127.0.0.1:20128/v1` (локально) и этот ключ.

Codex CLI (`~/.codex/config.toml`):

```toml
model          = "cx/gpt-5.5"
model_provider = "omniroute"

[model_providers.omniroute]
name                 = "OmniRoute"
base_url             = "https://<домен>/v1"
env_key              = "OMNIROUTE_API_KEY"
requires_openai_auth = false
wire_api             = "responses"
```

```bash
export OMNIROUTE_API_KEY="sk-..."
```

## Обновление

Версия закреплена в env-файле (`OMNIROUTE_IMAGE=...@sha256:...`).
Порядок:

```bash
make backup
# поменять digest в .env (VPS) или _local/.env (локально)
make update
make health
```

Не используй `:latest` на unattended-сервере. Откат — вернуть старый digest и
сделать `make update`; если миграции БД уже прошли, восстановить бэкап.

## Бэкап БД и восстановление

База одна: `/app/data/storage.sqlite` (в WAL-режиме). `make backup` делает
консистентный online-снимок через SQLite `VACUUM INTO`, без остановки
приложения:

```bash
make backup
ls -lh backups/
# backups/storage-2026-12-02-175648.sqlite
```

Восстановление:

```bash
make restore FILE=backups/storage-2026-12-02-175648.sqlite
```

`make restore`:

1. проверяет, что файл действительно SQLite;
2. останавливает контейнер OmniRoute;
3. сохраняет текущую БД в `backups/pre-restore-<timestamp>.tar.gz`;
4. заменяет `storage.sqlite`, выставляет владельца `1000:1000`;
5. поднимает контейнер и ждёт `health`.

Если restore прервался и контейнер остался остановленным:

```bash
make up
```

Вернуть БД, сохранённую перед restore:

```bash
mkdir -p /tmp/pre-restore
tar -xzf backups/pre-restore-2026-12-02-175652.tar.gz -C /tmp/pre-restore
make restore FILE=/tmp/pre-restore/storage.sqlite
```

`make backup-full` архивирует весь volume (`storage.sqlite`, логи, `server.env`).
Для обычного восстановления он не нужен.

Бэкапы работают в обоих режимах: Makefile сам выбирает volume
`omniroute_omniroute-data` или `omniroute-local_omniroute-data`.
Храни копию вне сервера вместе с env-файлом: без `JWT_SECRET` и
`API_KEY_SECRET` старые сессии и ключи не расшифруются. В бэкапе есть
зашифрованные ключи провайдеров, поэтому не клади его в публичный репозиторий.

## Безопасность

- Наружу открыты только SSH, 80 и 443; OmniRoute слушает `127.0.0.1:20128`.
- `REQUIRE_API_KEY=true`, дашборд за паролем.
- `nip.io`-домен публичный: сильный пароль и API-ключи обязательны.
- Закрытый доступ без Caddy: `ssh -L 20128:127.0.0.1:20128 root@<VPS_IP>`.
- Web-cookie провайдеры (`gemini-web`, `claude-web`) не поддерживаются этим
  образом: нужен вариант с Chromium и больше RAM.

## Диагностика

```bash
make mode
make ps
make logs SERVICE=omniroute
make logs SERVICE=caddy      # только VPS
free -h
swapon --show
```

**Caddy не выпускает сертификат**
- `dig +short <домен>` должен вернуть IP VPS.
- 80/443 должны быть открыты у провайдера и в UFW.
- `make logs SERVICE=caddy | grep -i acme`.

**OmniRoute перезапускается / OOM**
- Уменьши `OMNIROUTE_MEMORY_MB` до 384 и `OMNIROUTE_MEMORY_LIMIT` до 700m.
- Проверь `swapon --show`.
- Лучшее решение — VPS на 2 ГБ.
