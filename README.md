# OmniRoute stack

Один репозиторий, один `compose.yaml`, один `Caddyfile`, один `.env`.
Всё лежит в корне и коммитится, кроме `.env` и `backups/`.

Внутри нет исходников OmniRoute: приложение берётся официальным образом
`cheaperinference/omniroute` (3.8.54, pinned by digest). Локально и на VPS
запускаются **одни и те же контейнеры**; отличаются только значения в `.env`.

```
Интернет ──80/443──> Caddy (HTTPS)
                         │
                         ▼
                 omniroute:20128  (loopback + compose network)
                         │
                         ▼
                       Redis
```

## Один набор команд

```bash
make deploy      # первый деплой: .env + pull + up + health
make up          # запустить
make down        # остановить и удалить контейнеры (volumes остаются)
make stop        # остановить
make restart
make recreate    # после правки .env
make ps
make logs SERVICE=omniroute
make health
make show
make password
make build       # docker compose pull
make reset       # DESTRUCTIVE: удалить контейнеры и данные
```

`make` определяет режим по `.env` (`STACK_MODE=local|vps`), а если `.env` ещё
нет — по платформе: macOS → local, Linux + root → vps.

```bash
make mode
MODE=local make up
MODE=vps   make up
```

## Локально (Mac)

```bash
make deploy
```

`init-env.sh` создаст `.env`:

- `STACK_MODE=local`
- `OMNIROUTE_DOMAIN=localhost:8443`
- Caddy internal CA (`CADDY_GLOBAL_OPTIONS=local_certs`)
- порты `8080`/`8443`, чтобы не занимать системные 80/443
- пароль админки `TemP1`
- heap 1 ГБ, лимит 2 ГБ

Адреса:

- напрямую: `http://127.0.0.1:20128/login`
- через Caddy: `https://localhost:8443/login` (самоподписанный сертификат)

## VPS

Требования: Ubuntu 22.04/24.04 x86_64, 1 ГБ RAM (лучше 2 ГБ), публичный IPv4,
открытые 80/443, root по SSH.

```bash
ssh root@<VPS_IP>
git clone https://github.com/Svyatech/omniroute-vps.git /opt/omniroute
cd /opt/omniroute
sudo make deploy
```

`make deploy` сам:

1. поставит Docker Engine + Compose, создаст swap 2 ГБ и настроит UFW;
2. сгенерирует `.env`: `STACK_MODE=vps`, домен `<IP>.nip.io`, Let's Encrypt,
   порты 80/443, пароль `TemP1`, heap 512 МБ;
3. скачает образы;
4. поднимет OmniRoute + Redis + Caddy;
5. проверит health.

Дашборд: `https://<IP>.nip.io/login`, пароль `TemP1`.
После первого входа смени пароль в **Settings → Security**.

Если автоопределение IP ошибётся:

```bash
sudo make deploy IP=1.2.3.4
```

## Что в `.env`

`init-env.sh` создаёт секреты и профиль. Вручную менять можно так:

```bash
nano .env
make recreate
```

Ключевые поля:

```dotenv
STACK_MODE=local|vps
OMNIROUTE_DOMAIN=localhost:8443 | <ip>.nip.io
NEXT_PUBLIC_BASE_URL=https://...
CADDY_GLOBAL_OPTIONS=local_certs | (пусто)
CADDY_HTTP_PORT=8080 | 80
CADDY_HTTPS_PORT=8443 | 443
CADDY_INTERNAL_HTTPS_PORT=8443 | 443
AUTH_COOKIE_SECURE=false | true
INITIAL_PASSWORD=TemP1
OMNIROUTE_MEMORY_MB=1024 | 512
OMNIROUTE_MEMORY_LIMIT=2g | 820m
OMNIROUTE_MEMSWAP_LIMIT=3g | 1820m
```

После апгрейда VPS до 2 ГБ:

```dotenv
OMNIROUTE_MEMORY_MB=1536
OMNIROUTE_MEMORY_LIMIT=2g
OMNIROUTE_MEMSWAP_LIMIT=3g
```

```bash
make recreate
```

## Провайдеры и клиенты

1. Войди в дашборд, смени пароль.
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

Версия закреплена в `.env` (`OMNIROUTE_IMAGE=...@sha256:...`).

```bash
make backup
# поменять digest в .env
make update
make health
```

Откат — вернуть старый digest и `make update`; если миграции уже прошли,
восстановить БД из бэкапа.

## Бэкап БД и восстановление

База одна: `storage.sqlite`.

```bash
make backup
# backups/storage-2026-12-02-175648.sqlite

make restore FILE=backups/storage-2026-12-02-175648.sqlite
```

`make backup` делает консистентный online-снимок через `VACUUM INTO`, не
останавливая приложение. `make restore` проверяет файл, останавливает
контейнер, сохраняет текущую БД в `backups/pre-restore-*.tar.gz`, подменяет
`storage.sqlite`, поднимает контейнер и ждёт health.

Если restore прервался:

```bash
make up
```

Вернуть БД, сохранённую перед restore:

```bash
mkdir -p /tmp/pre-restore
tar -xzf backups/pre-restore-2026-12-02-175652.tar.gz -C /tmp/pre-restore
make restore FILE=/tmp/pre-restore/storage.sqlite
```

`make backup-full` архивирует весь data-volume (БД, логи, `server.env`).
Бэкапы gitignored. В них зашифрованные ключи провайдеров — не публикуй.

## Безопасность

- Наружу открыты только SSH, 80 и 443; OmniRoute слушает `127.0.0.1:20128`.
- `REQUIRE_API_KEY=true`, дашборд за паролем.
- `TemP1` — временный пароль, смени его сразу после первого входа.
- `nip.io`-домен публичный: сильный пароль и API-ключи обязательны.
- Закрытый доступ без Caddy: `ssh -L 20128:127.0.0.1:20128 root@<VPS_IP>`.
- Web-cookie провайдеры (`gemini-web`, `claude-web`) этим образом не
  поддерживаются: нужен вариант с Chromium и больше RAM.

## Диагностика

```bash
make mode
make ps
make logs SERVICE=omniroute
make logs SERVICE=caddy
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
