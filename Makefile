.PHONY: help deploy bootstrap init pull up down stop restart recreate ps logs health shell password domain show config update backup reset \
        local-deploy local-init local-pull local-up local-down local-stop local-restart local-recreate local-ps local-logs local-health local-shell local-show local-config local-reset

# OmniRoute VPS stack — https://github.com/Svyatech/omniroute-vps
# First deploy:     sudo make deploy
# Local debugging:  make local-deploy   (sandbox lives in _local/, gitignored)

COMPOSE ?= docker compose
SERVICE ?=
IP ?=

# Local sandbox: _local/ is gitignored; separate project name so volumes
# never collide with the VPS.
LOCAL_DIR ?= _local
LOCAL_ENV ?= $(LOCAL_DIR)/.env
LOCAL_COMPOSE = OMNIROUTE_ENV_FILE=$(LOCAL_ENV) docker compose -p omniroute-local --env-file $(LOCAL_ENV) -f compose.yaml -f $(LOCAL_DIR)/compose.local.yaml

DOMAIN := $(shell grep -E '^OMNIROUTE_DOMAIN=' .env 2>/dev/null | cut -d= -f2)

help: ## Show this help
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-12s\033[0m %s\n", $$1, $$2}'

deploy: ## One-command first deploy (run as root)
	@test "$$(id -u)" = "0" || { echo "error: run as root: sudo make deploy"; exit 1; }
	$(MAKE) bootstrap
	$(MAKE) init
	$(MAKE) pull
	$(MAKE) up
	@$(MAKE) --no-print-directory show
	@echo
	@echo "Caddy needs 30-60 seconds to issue the certificate. Then run: make health"

bootstrap: ## Install Docker, 2 GB swap and the firewall
	bash bootstrap.sh

init: ## Generate .env with secrets (IP=1.2.3.4 optional; never overwrites)
	@if [ -f .env ]; then \
		echo ".env already exists; leaving it untouched."; \
	else \
		bash init-env.sh $(IP); \
	fi

pull: ## Pull VPS images
	@test -f .env || { echo "error: .env is missing. VPS: make init. Local: make local-pull."; exit 1; }
	$(COMPOSE) pull

up: ## Start the VPS stack
	@test -f .env || { echo "error: .env is missing. VPS: make init. Local: make local-up."; exit 1; }
	$(COMPOSE) up -d

down: ## Stop the stack (VPS; falls back to local if .env is absent)
	@if [ -f .env ]; then $(COMPOSE) down; else echo "root .env not found -> stopping local stack"; $(MAKE) --no-print-directory local-down; fi

stop: ## Stop containers (VPS; local fallback)
	@if [ -f .env ]; then $(COMPOSE) stop; else echo "root .env not found -> stopping local stack"; $(MAKE) --no-print-directory local-stop; fi

restart: ## Restart containers (VPS; local fallback)
	@if [ -f .env ]; then $(COMPOSE) restart; else echo "root .env not found -> restarting local stack"; $(MAKE) --no-print-directory local-restart; fi

recreate: ## Recreate containers after .env changes (VPS)
	@test -f .env || { echo "error: .env is missing. For local use 'make local-recreate'."; exit 1; }
	$(COMPOSE) up -d --force-recreate

ps: ## Show stack status (VPS; local fallback)
	@if [ -f .env ]; then $(COMPOSE) ps; else echo "root .env not found -> local stack"; $(MAKE) --no-print-directory local-ps; fi

logs: ## Tail logs (SERVICE=...; VPS; local fallback)
	@if [ -f .env ]; then $(COMPOSE) logs -f --tail=100 $(SERVICE); else echo "root .env not found -> local stack"; $(MAKE) --no-print-directory local-logs SERVICE=$(SERVICE); fi

health: ## Check /healthz (VPS; local fallback)
	@if [ -f .env ]; then \
		test -n "$(DOMAIN)" || { echo "error: OMNIROUTE_DOMAIN is not set in .env"; exit 1; }; \
		curl -fsS "https://$(DOMAIN)/healthz" && echo; \
	else \
		echo "root .env not found -> local health"; \
		$(MAKE) --no-print-directory local-health; \
	fi

shell: ## Open a shell (VPS; local fallback)
	@if [ -f .env ]; then $(COMPOSE) exec omniroute sh; else $(MAKE) --no-print-directory local-shell; fi

password: ## Print the dashboard password (VPS or local)
	@if [ -f .env ]; then grep -E '^INITIAL_PASSWORD=' .env | cut -d= -f2-; \
	elif [ -f _local/.env ]; then grep -E '^INITIAL_PASSWORD=' _local/.env | cut -d= -f2-; \
	else echo "error: no .env or _local/.env"; exit 1; fi

domain: ## Print the dashboard URL (VPS; local fallback)
	@if [ -f .env ]; then \
		test -n "$(DOMAIN)" || { echo "error: OMNIROUTE_DOMAIN is not set in .env"; exit 1; }; \
		echo "https://$(DOMAIN)/login"; \
	else \
		$(MAKE) --no-print-directory local-show; \
	fi

show: ## Print dashboard URL and password (VPS; local fallback)
	@if [ -f .env ]; then \
		echo "Dashboard: https://$(DOMAIN)/login"; \
		echo "Password:  $$(grep -E '^INITIAL_PASSWORD=' .env | cut -d= -f2-)"; \
	else \
		$(MAKE) --no-print-directory local-show; \
	fi

config: ## Validate compose config (VPS; local fallback)
	@if [ -f .env ]; then $(COMPOSE) config --quiet && echo "config: OK"; else $(MAKE) --no-print-directory local-config; fi

update: ## Pull new VPS images and recreate the stack
	@test -f .env || { echo "error: .env is missing. Local update: edit _local/.env, then make local-pull && make local-recreate."; exit 1; }
	$(COMPOSE) pull
	$(COMPOSE) up -d

backup: ## Archive the VPS data volume into ./backups
	@test -f .env || { echo "error: .env is missing; backup is a VPS command."; exit 1; }
	@mkdir -p backups
	$(COMPOSE) stop omniroute
	docker run --rm \
		-v omniroute_omniroute-data:/data:ro \
		-v "$$PWD/backups:/backup" \
		alpine:3.23 tar -C /data -czf /backup/omniroute-$$(date +%F-%H%M).tar.gz .
	$(COMPOSE) start omniroute
	@echo "backup written to ./backups"

reset: ## DESTRUCTIVE: remove VPS containers and data volumes
	@test -f .env || { echo "error: .env is missing. For the local sandbox use 'make local-reset'."; exit 1; }
	$(COMPOSE) down -v

# ── Local debug stack (no root, no Let's Encrypt) ───────────────────────────
# Run this in a separate clone, e.g. ~/projects/omniroute-vps-local.
# Direct: http://127.0.0.1:20128  |  HTTPS: https://localhost:8443 (internal CA)

local-deploy: ## Local first start: .env + pull + up
	$(MAKE) local-init
	$(MAKE) local-up
	@$(MAKE) --no-print-directory local-show

local-init: ## Generate _local/.env (never overwrites an existing one)
	@if [ -f $(LOCAL_ENV) ]; then \
		echo "$(LOCAL_ENV) already exists; leaving it untouched."; \
	else \
		bash $(LOCAL_DIR)/init-local.sh; \
	fi

local-pull: ## Pull images for the local stack
	$(LOCAL_COMPOSE) pull redis omniroute caddy-local

local-up: ## Start local stack (direct :20128 + HTTPS :8443)
	@test -f $(LOCAL_ENV) || { echo "error: $(LOCAL_ENV) is missing. Run 'make local-init' first."; exit 1; }
	$(LOCAL_COMPOSE) up -d redis omniroute caddy-local

local-down: ## Stop local stack (keeps volumes)
	$(LOCAL_COMPOSE) down

local-stop: ## Stop local containers without removing them
	$(LOCAL_COMPOSE) stop

local-restart: ## Restart local containers
	$(LOCAL_COMPOSE) restart

local-recreate: ## Recreate local containers after .env changes
	$(LOCAL_COMPOSE) up -d --force-recreate redis omniroute caddy-local

local-ps: ## Show local stack status
	$(LOCAL_COMPOSE) ps

local-logs: ## Tail local logs (SERVICE=omniroute|caddy-local|redis)
	$(LOCAL_COMPOSE) logs -f --tail=100 $(SERVICE)

local-health: ## Check local /healthz on :20128 and :8443
	@curl -fsS http://127.0.0.1:20128/healthz && echo
	@curl -kfsS https://localhost:8443/healthz && echo

local-shell: ## Open a shell in the local OmniRoute container
	$(LOCAL_COMPOSE) exec omniroute sh

local-show: ## Print local URLs and password
	@echo "Direct:   http://127.0.0.1:20128/login"
	@echo "HTTPS:    https://localhost:8443/login  (self-signed)"
	@echo "Password: $$(grep -E '^INITIAL_PASSWORD=' $(LOCAL_ENV) | cut -d= -f2-)"

local-config: ## Validate the local compose merge
	$(LOCAL_COMPOSE) config --quiet && echo "config: OK"

local-reset: ## DESTRUCTIVE: remove local containers and volumes
	$(LOCAL_COMPOSE) down -v
