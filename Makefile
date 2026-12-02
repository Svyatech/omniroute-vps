.PHONY: help mode build deploy bootstrap init pull up start down stop restart recreate ps logs health shell password domain show config update backup backup-full restore db-backup db-restore reset

# OmniRoute stack — ONE entry point.
#
#   make deploy      # local on macOS, VPS when run as root on Linux
#   make up          # start the current stack
#   make down        # stop/remove the current stack
#   make logs        # tail logs
#   make build       # pull the pinned images
#
# The mode is auto-detected:
#   root .env exists        -> vps
#   _local/.env exists      -> local
#   macOS                   -> local
#   Linux as root           -> vps
#   otherwise               -> local
#
# Override explicitly with MODE=local or MODE=vps:
#   MODE=local make up
#   MODE=vps   make up

SHELL := /bin/bash

MODE ?= auto
LOCAL_TEMPLATES ?= local
LOCAL_DIR ?= _local
LOCAL_ENV := $(LOCAL_DIR)/.env
VPS_ENV := .env

ifeq ($(MODE),auto)
  ifneq ($(wildcard $(VPS_ENV)),)
    RESOLVED_MODE := vps
  else
    ifneq ($(wildcard $(LOCAL_ENV)),)
      RESOLVED_MODE := local
    else
      ifeq ($(shell uname -s),Darwin)
        RESOLVED_MODE := local
      else
        ifeq ($(shell id -u),0)
          RESOLVED_MODE := vps
        else
          RESOLVED_MODE := local
        endif
      endif
    endif
  endif
else
  RESOLVED_MODE := $(MODE)
endif

ifeq ($(RESOLVED_MODE),vps)
  ENV_FILE := .env
  PROJECT := omniroute
  SERVICES := redis omniroute caddy
  COMPOSE := docker compose
else
  ENV_FILE := $(LOCAL_ENV)
  PROJECT := omniroute-local
  SERVICES := redis omniroute caddy-local
  COMPOSE := OMNIROUTE_ENV_FILE=$(LOCAL_ENV) docker compose -p omniroute-local --env-file $(LOCAL_ENV) -f compose.yaml -f $(LOCAL_TEMPLATES)/compose.local.yaml
endif

DOMAIN := $(shell grep -E '^OMNIROUTE_DOMAIN=' $(ENV_FILE) 2>/dev/null | cut -d= -f2)
DATA_VOLUME := $(PROJECT)_omniroute-data
BACKUP_DIR ?= backups
DB_FILE ?= storage.sqlite

help: ## Show this help
	@echo "OmniRoute stack — mode: $(RESOLVED_MODE) (env: $(ENV_FILE))"
	@echo
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-12s\033[0m %s\n", $$1, $$2}'

mode: ## Show the resolved mode and env file
	@echo "mode: $(RESOLVED_MODE)"
	@echo "env:  $(ENV_FILE)"

build: ## Pull the pinned images (no app source to compile)
	$(COMPOSE) pull $(SERVICES)

deploy: ## One-command deploy (local on Mac, VPS as root)
	@if [ "$(RESOLVED_MODE)" = "vps" ]; then \
		test "$$(id -u)" = "0" || { echo "error: VPS deploy needs root: sudo make deploy"; exit 1; }; \
		$(MAKE) bootstrap; \
	fi
	$(MAKE) init
	$(MAKE) build
	$(MAKE) up
	@$(MAKE) --no-print-directory show
	@echo
	@$(MAKE) --no-print-directory health || echo "health check timed out; retry with: make health"

bootstrap: ## VPS only: Docker, 2 GB swap and firewall
	@if [ "$(RESOLVED_MODE)" = "vps" ]; then \
		bash bootstrap.sh; \
	else \
		echo "local mode: bootstrap not needed"; \
	fi

init: ## Create .env / _local/.env with secrets (idempotent)
	@if [ "$(RESOLVED_MODE)" = "vps" ]; then \
		if [ -f .env ]; then echo ".env already exists; leaving it untouched."; else bash init-env.sh $(IP); fi; \
	else \
		if [ -f $(LOCAL_ENV) ]; then echo "$(LOCAL_ENV) already exists; leaving it untouched."; else bash $(LOCAL_TEMPLATES)/init-local.sh; fi; \
	fi

pull: ## Pull images for the current stack
	$(COMPOSE) pull $(SERVICES)

up: ## Start the current stack
	@test -f $(ENV_FILE) || { echo "error: $(ENV_FILE) is missing. Run 'make init' first."; exit 1; }
	$(COMPOSE) up -d $(SERVICES)

start: up ## Alias for up

down: ## Stop and remove containers (keeps data volumes)
	@if [ ! -f $(ENV_FILE) ]; then echo "no $(ENV_FILE); nothing to stop"; exit 0; fi
	$(COMPOSE) down

stop: ## Stop containers without removing them
	@if [ ! -f $(ENV_FILE) ]; then echo "no $(ENV_FILE); nothing to stop"; exit 0; fi
	$(COMPOSE) stop

restart: ## Restart containers
	@if [ ! -f $(ENV_FILE) ]; then echo "no $(ENV_FILE); nothing to restart"; exit 0; fi
	$(COMPOSE) restart

recreate: ## Recreate containers after .env changes
	@test -f $(ENV_FILE) || { echo "error: $(ENV_FILE) is missing. Run 'make init' first."; exit 1; }
	$(COMPOSE) up -d --force-recreate $(SERVICES)

ps: ## Show stack status
	@if [ ! -f $(ENV_FILE) ]; then echo "no $(ENV_FILE); no stack"; exit 0; fi
	$(COMPOSE) ps

logs: ## Tail logs (SERVICE=omniroute|caddy|caddy-local|redis)
	@if [ ! -f $(ENV_FILE) ]; then echo "no $(ENV_FILE); no stack"; exit 1; fi
	$(COMPOSE) logs -f --tail=100 $(SERVICE)

health: ## Check /healthz for the current stack (waits up to 60s)
	@if [ "$(RESOLVED_MODE)" = "local" ]; then \
		for i in $$(seq 1 30); do \
			if curl -fsS http://127.0.0.1:20128/healthz >/dev/null 2>&1 \
				&& curl -kfsS https://localhost:8443/healthz >/dev/null 2>&1; then \
				echo "local: OK (http://127.0.0.1:20128, https://localhost:8443)"; exit 0; \
			fi; \
			sleep 2; \
		done; \
		echo "local: not healthy after 60s; check: make logs SERVICE=omniroute"; exit 1; \
	else \
		test -n "$(DOMAIN)" || { echo "error: OMNIROUTE_DOMAIN is not set in .env"; exit 1; }; \
		for i in $$(seq 1 30); do \
			if curl -fsS "https://$(DOMAIN)/healthz" >/dev/null 2>&1; then \
				echo "vps: OK (https://$(DOMAIN))"; exit 0; \
			fi; \
			sleep 2; \
		done; \
		echo "vps: not healthy after 60s; Caddy may still be issuing the cert: make logs SERVICE=caddy"; exit 1; \
	fi

shell: ## Open a shell in the OmniRoute container
	@test -f $(ENV_FILE) || { echo "error: $(ENV_FILE) is missing. Run 'make init' first."; exit 1; }
	$(COMPOSE) exec omniroute sh

password: ## Print the dashboard password
	@test -f $(ENV_FILE) || { echo "error: $(ENV_FILE) is missing. Run 'make init' first."; exit 1; }
	@grep -E '^INITIAL_PASSWORD=' $(ENV_FILE) | cut -d= -f2-

domain: ## Print the dashboard URL
	@if [ "$(RESOLVED_MODE)" = "local" ]; then \
		echo "http://127.0.0.1:20128/login"; \
	else \
		test -n "$(DOMAIN)" || { echo "error: OMNIROUTE_DOMAIN is not set in .env"; exit 1; }; \
		echo "https://$(DOMAIN)/login"; \
	fi

show: ## Print mode, URLs and password
	@echo "Mode:     $(RESOLVED_MODE)"
	@if [ "$(RESOLVED_MODE)" = "local" ]; then \
		echo "Direct:   http://127.0.0.1:20128/login"; \
		echo "HTTPS:    https://localhost:8443/login  (self-signed)"; \
	else \
		test -n "$(DOMAIN)" || { echo "error: OMNIROUTE_DOMAIN is not set in .env"; exit 1; }; \
		echo "Dashboard: https://$(DOMAIN)/login"; \
	fi
	@test -f $(ENV_FILE) && echo "Password:  $$(grep -E '^INITIAL_PASSWORD=' $(ENV_FILE) | cut -d= -f2-)" || true

config: ## Validate compose config
	@test -f $(ENV_FILE) || { echo "error: $(ENV_FILE) is missing. Run 'make init' first."; exit 1; }
	$(COMPOSE) config --quiet && echo "config: OK"

update: ## Pull new images and recreate the stack
	@test -f $(ENV_FILE) || { echo "error: $(ENV_FILE) is missing. Run 'make init' first."; exit 1; }
	$(COMPOSE) pull $(SERVICES)
	$(COMPOSE) up -d $(SERVICES)

backup: ## Backup only the SQLite DB into ./backups
	@test -f $(ENV_FILE) || { echo "error: $(ENV_FILE) is missing. Run 'make init' first."; exit 1; }
	@test -n "$$($(COMPOSE) ps -q omniroute 2>/dev/null)" || { echo "error: omniroute is not running. Run 'make up' first."; exit 1; }
	@mkdir -p $(BACKUP_DIR)
	@set -e; \
	  name="$$(basename "$(DB_FILE)" .sqlite)-$$(date +%Y-%m-%d-%H%M%S).sqlite"; \
	  $(COMPOSE) exec -T omniroute rm -f /app/data/.db-backup.sqlite; \
	  $(COMPOSE) exec -T omniroute node -e "const Database=require('better-sqlite3'); const db=new Database('/app/data/$(DB_FILE)',{readonly:true}); db.exec(\"VACUUM INTO '/app/data/.db-backup.sqlite'\"); db.close();"; \
	  id="$$($(COMPOSE) ps -q omniroute)"; \
	  docker cp "$$id:/app/data/.db-backup.sqlite" "$(BACKUP_DIR)/$$name"; \
	  $(COMPOSE) exec -T omniroute rm -f /app/data/.db-backup.sqlite; \
	  echo "DB backup: $(BACKUP_DIR)/$$name"

backup-full: ## Archive the whole data volume into ./backups
	@test -f $(ENV_FILE) || { echo "error: $(ENV_FILE) is missing. Run 'make init' first."; exit 1; }
	@mkdir -p $(BACKUP_DIR)
	$(COMPOSE) stop omniroute
	docker run --rm \
		-v $(DATA_VOLUME):/data:ro \
		-v "$$PWD/$(BACKUP_DIR):/backup" \
		alpine:3.23 tar -C /data -czf /backup/omniroute-full-$$(date +%Y-%m-%d-%H%M%S).tar.gz .
	$(COMPOSE) start omniroute
	@echo "full backup: $(BACKUP_DIR)/omniroute-full-*.tar.gz"

restore: ## Restore DB from FILE=backups/storage-....sqlite
	@test -n "$(FILE)" || { echo "error: set FILE=backups/storage-....sqlite"; exit 1; }
	@test -f "$(FILE)" || { echo "error: $(FILE) not found"; exit 1; }
	@test -f $(ENV_FILE) || { echo "error: $(ENV_FILE) is missing. Run 'make init' first."; exit 1; }
	@head -c 16 "$(FILE)" | grep -aq 'SQLite format 3' || { echo "error: $(FILE) is not a SQLite database"; exit 1; }
	@mkdir -p $(BACKUP_DIR)
	@set -e; \
	  stamp=$$(date +%Y-%m-%d-%H%M%S); \
	  backup_dir="$$(cd "$$(dirname "$(FILE)")" && pwd)"; \
	  $(COMPOSE) stop omniroute; \
	  docker run --rm \
	    -v $(DATA_VOLUME):/data:ro \
	    -v "$$PWD/$(BACKUP_DIR):/backup" \
	    alpine:3.23 sh -c "tar -C /data -czf /backup/pre-restore-$$stamp.tar.gz storage.sqlite storage.sqlite-wal storage.sqlite-shm 2>/dev/null || true"; \
	  docker run --rm \
	    -v $(DATA_VOLUME):/data \
	    -v "$$backup_dir:/backup:ro" \
	    alpine:3.23 sh -c "rm -f /data/storage.sqlite /data/storage.sqlite-wal /data/storage.sqlite-shm; cp '/backup/$(notdir $(FILE))' /data/storage.sqlite; chown 1000:1000 /data/storage.sqlite; chmod 600 /data/storage.sqlite"; \
	  $(COMPOSE) up -d omniroute; \
	  echo "restored: $(FILE)"; \
	  echo "previous DB: $(BACKUP_DIR)/pre-restore-$$stamp.tar.gz"
	@$(MAKE) --no-print-directory health

db-backup: backup ## Alias for backup (DB only)

db-restore: restore ## Alias for restore (DB only)

reset: ## DESTRUCTIVE: remove containers and all data volumes
	@test -f $(ENV_FILE) || { echo "error: $(ENV_FILE) is missing. Run 'make init' first."; exit 1; }
	$(COMPOSE) down -v
