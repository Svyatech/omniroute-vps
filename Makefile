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

pull: ## Pull the pinned OmniRoute, Redis and Caddy images
	$(COMPOSE) pull

up: ## Start the stack
	@test -f .env || { echo "error: .env is missing. Run 'make init' first."; exit 1; }
	$(COMPOSE) up -d

down: ## Stop and remove containers (keeps data volumes)
	$(COMPOSE) down

stop: ## Stop containers without removing them
	$(COMPOSE) stop

restart: ## Restart containers
	$(COMPOSE) restart

recreate: ## Recreate containers to pick up .env changes
	$(COMPOSE) up -d --force-recreate

ps: ## Show stack status
	$(COMPOSE) ps

logs: ## Tail logs (SERVICE=omniroute|caddy|redis)
	$(COMPOSE) logs -f --tail=100 $(SERVICE)

health: ## Check the public /healthz endpoint
	@test -n "$(DOMAIN)" || { echo "error: OMNIROUTE_DOMAIN is not set in .env"; exit 1; }
	@curl -fsS "https://$(DOMAIN)/healthz" && echo

shell: ## Open a shell in the OmniRoute container
	$(COMPOSE) exec omniroute sh

password: ## Print the dashboard password
	@grep -E '^INITIAL_PASSWORD=' .env | cut -d= -f2-

domain: ## Print the dashboard URL
	@test -n "$(DOMAIN)" || { echo "error: OMNIROUTE_DOMAIN is not set in .env"; exit 1; }
	@echo "https://$(DOMAIN)/login"

show: ## Print the dashboard URL and password
	@echo "Dashboard: https://$(DOMAIN)/login"
	@echo "Password:  $$(grep -E '^INITIAL_PASSWORD=' .env | cut -d= -f2-)"

config: ## Validate compose.yaml + .env
	$(COMPOSE) config --quiet && echo "config: OK"

update: ## Pull new images and recreate the stack
	$(COMPOSE) pull
	$(COMPOSE) up -d

backup: ## Archive the OmniRoute data volume into ./backups
	@mkdir -p backups
	$(COMPOSE) stop omniroute
	docker run --rm \
		-v omniroute_omniroute-data:/data:ro \
		-v "$$PWD/backups:/backup" \
		alpine:3.23 tar -C /data -czf /backup/omniroute-$$(date +%F-%H%M).tar.gz .
	$(COMPOSE) start omniroute
	@echo "backup written to ./backups"

reset: ## DESTRUCTIVE: remove containers and all data volumes
	$(COMPOSE) down -v

# ── Local debug stack (no root, no Let's Encrypt) ───────────────────────────
# Run this in a separate clone, e.g. ~/projects/omniroute-vps-local.
# Direct: http://127.0.0.1:20128  |  HTTPS: https://localhost:8443 (internal CA)

local-deploy: ## Local first start: .env + pull + up
	$(MAKE) local-init
	$(MAKE) local-up
	@$(MAKE) --no-print-directory local-show

local-init: ## Generate _local/.env (localhost, internal CA)
	bash $(LOCAL_DIR)/init-local.sh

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
