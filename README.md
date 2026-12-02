# OmniRoute VPS

Отдельный репозиторий для развёртывания [OmniRoute](https://github.com/cheaper-inference/OmniRoute) на VPS.
Никаких исходников OmniRoute здесь нет — только Docker Compose, Caddy, Makefile и скрипты.
На сервере используется официальный образ `cheaperinference/omniroute:3.8.54`, закреплённый по digest.

```
Интернет ──80/443──> Caddy (HTTPS, Let's Encrypt)
                         │
                         ▼
                 omniroute:20128  (только внутри compose-сети)
                         │
                         ▼
                    Redis (внутри сети)
```

## Требования

- Ubuntu 22.04/24.04, x86_64.
- 1 ГБ RAM + 2 ГБ swap (создаётся автоматически). Для комфортной работы лучше 2 ГБ.
- Публичный IPv4 и открытые порты 80/443 (или их проброс).
- Root-доступ по SSH.
- Домен не нужен: используется `<IP>.nip.io`.

## Быстрый старт

На VPS:

```bash
ssh root@<VPS_IP>
git clone https://github.com/Svyatech/omniroute-vps.git /opt/omniroute
cd /opt/omniroute
sudo make deploy
```

Репозиторий можно держать публичным: секретов в нём нет, `.env` генерируется
уже на VPS и в git не попадает. Если хочешь приватный — добавь SSH-ключ VPS
как deploy key в настройках репозитория и клонируй по SSH.

`make deploy` последовательно:

1. ставит Docker Engine + Compose, создаёт swap 2 ГБ, настраивает UFW;
2. генерирует `.env` с новыми секретами и доменом `<IP>.nip.io`;
3. тянет образы;
4. поднимает стек;
5. печатает URL дашборда и пароль.

Через 30–60 секунд Caddy выпустит сертификат:

```bash
make health
make show
```

Дашборд: `https://<IP>.nip.io/login`.

## После первого входа

1. Смени пароль в **Settings → Security**.
2. **Providers** → подключи Codex (OAuth), OpenCode Go (API key) и остальных провайдеров.
3. **API Keys** → создай ключ для Mac/агентов.
4. На клиенте укажи `https://<IP>.nip.io/v1` и этот ключ.

Пример для Codex CLI (`~/.codex/config.toml`):

```toml
model          = "cx/gpt-5.5"
model_provider = "omniroute"

[model_providers.omniroute]
name                 = "OmniRoute"
base_url             = "https://<IP>.nip.io/v1"
env_key              = "OMNIROUTE_API_KEY"
requires_openai_auth = false
wire_api             = "responses"
```

```bash
export OMNIROUTE_API_KEY="sk-..."
```

## Локальная отладка

Локальный деплой живёт в этом же репозитории, в каталоге `_local/`, который
целиком в `.gitignore`:

```
_local/
├── .env              # локальные секреты
├── compose.local.yaml
├── Caddyfile.local
└── ...               # Docker volumes (named, project omniroute-local)
```

```bash
make local-deploy
```

`local-deploy`:

- создаёт `_local/.env` с `localhost` и новыми секретами;
- поднимает Redis + OmniRoute + отдельный Caddy с внутренним CA;
- использует project name `omniroute-local`, поэтому volumes не пересекаются с VPS;
- не трогает UFW, swap и не требует root;
- не пытается получить сертификат Let's Encrypt.

Адреса:

- напрямую: `http://127.0.0.1:20128/login`
- через локальный Caddy: `https://localhost:8443/login` (самоподписанный сертификат, принять предупреждение)

```bash
make local-health
make local-logs SERVICE=omniroute
make local-down
make local-reset    # DESTRUCTIVE: удалить локальные volumes
rm -rf _local       # удалить и сам sandbox вместе с .env
```

Если в корне нет боевого `.env`, общие команды `make down`, `make ps`,
`make logs`, `make restart`, `make health`, `make shell`, `make show` и
`make password` автоматически работают с локальным стеком. `make up` и
`make update` всегда относятся к VPS — для локалки есть `local-*`.

`_local/` не коммитится и не пушится: в git попадают только `compose.yaml`,
`Caddyfile`, Makefile и VPS-скрипты.

## Команды

| Команда | Действие |
| --- | --- |
| `sudo make deploy` | полный первый деплой |
| `make show` | URL дашборда + пароль |
| `make health` | проверить `https://<домен>/healthz` |
| `make ps` | статус контейнеров |
| `make logs SERVICE=omniroute` | логи (`omniroute`, `caddy`, `redis`) |
| `make restart` | перезапустить контейнеры |
| `make recreate` | пересоздать после правки `.env` |
| `make update` | pull + пересоздать |
| `make backup` | архив data-volume в `./backups` |
| `make shell` | shell внутри контейнера OmniRoute |
| `make password` | пароль дашборда |
| `make reset` | **удалить контейнеры и все данные** |

`make init` не перезаписывает существующий `.env`. Если нужен другой IP/домен:

```bash
nano .env          # OMNIROUTE_DOMAIN=...
make recreate
```

## Настройки памяти

В `.env`:

```dotenv
OMNIROUTE_MEMORY_MB=512
OMNIROUTE_MEMORY_LIMIT=820m
OMNIROUTE_MEMSWAP_LIMIT=1820m
```

Это профиль для 1 ГБ VPS в роли прокси. После апгрейда до 2 ГБ:

```dotenv
OMNIROUTE_MEMORY_MB=1536
OMNIROUTE_MEMORY_LIMIT=2g
OMNIROUTE_MEMSWAP_LIMIT=3g
```

```bash
make recreate
```

## Обновление

Версия закреплена в `.env`:

```dotenv
OMNIROUTE_IMAGE=cheaperinference/omniroute@sha256:...
```

1. Найди digest новой версии на Docker Hub (`cheaperinference/omniroute`).
2. Поменяй `OMNIROUTE_IMAGE` в `.env`.
3. `make update`.

Не используй `:latest` на unattended-сервере.

## Бэкап

```bash
make backup
ls -lh backups/
```

Архив лежит в `backups/` (gitignored). Храни копию вне VPS.
Вместе с данными сохрани `.env`: без `JWT_SECRET` и `API_KEY_SECRET` старые сессии и ключи не расшифруются.

## Безопасность

- Наружу открыты только SSH, 80 и 443; OmniRoute слушает `127.0.0.1:20128`.
- `REQUIRE_API_KEY=true`, дашборд за паролем.
- `nip.io`-домен публичный: любой, кто его знает, увидит страницу логина. Поэтому сильный пароль и API-ключи обязательны.
- Хочешь полностью закрытый доступ — убери Caddy и используй SSH-туннель:
  `ssh -L 20128:127.0.0.1:20128 root@<VPS_IP>`.
- Web-cookie провайдеры (`gemini-web`, `claude-web`) здесь недоступны: нужен образ с Chromium и больше RAM.

## Диагностика

```bash
make ps
make logs SERVICE=caddy
make logs SERVICE=omniroute
free -h
swapon --show
```

**Caddy не выпускает сертификат**
- `dig +short <домен>` должен вернуть IP VPS.
- Порты 80/443 должны быть открыты у провайдера и в UFW.
- `make logs SERVICE=caddy | grep -i acme`.

**OmniRoute перезапускается / OOM**
- Уменьши `OMNIROUTE_MEMORY_MB` до 384 и `OMNIROUTE_MEMORY_LIMIT` до 700m.
- Проверь swap: `swapon --show`.
- Лучшее решение — VPS на 2 ГБ.
