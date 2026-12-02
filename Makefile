.PHONY: help deploy bootstrap init pull up down stop restart recreate ps logs health shell password domain show config update backup reset

# OmniRoute VPS stack — https://github.com/<you>/omniroute-vps
# First deploy: sudo make deploy
# Then:         make show && make health

COMPOSE ?= docker compose
SERVICE ?=
IP ?=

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
