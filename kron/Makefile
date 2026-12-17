ROOT_DIR := $(abspath ..)
ENV_FILE := secrets/devnet/devnet.env
COMPOSE := docker compose -f docker-compose.yml --env-file $(ENV_FILE)

GIT_COMMIT := $(shell git -C $(ROOT_DIR) rev-parse HEAD)

.PHONY: build bootstrap up down logs verify stats clean

build:
	docker build -f Dockerfile --build-arg GIT_COMMIT=$(GIT_COMMIT) -t kron-geth:dev $(ROOT_DIR)

bootstrap:
	./scripts/bootstrap-devnet.sh

up: bootstrap
	$(COMPOSE) up -d

down:
	$(COMPOSE) down

logs:
	$(COMPOSE) logs -f --tail=100

verify:
	python3 ./scripts/verify-devnet.py

stats:
	docker stats --no-stream --format "table {{.Name}}\t{{.CPUPerc}}\t{{.MemUsage}}\t{{.MemPerc}}"

clean:
	-$(COMPOSE) down -v 2>/dev/null || true
	rm -rf data/devnet secrets/devnet
