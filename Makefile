# Monterrey developer tasks. `make help` lists them.
SHELL := bash
.DEFAULT_GOAL := help

GO          := $(CURDIR)/tools/go
STATICCHECK := honnef.co/go/tools/cmd/staticcheck@v0.8.2
# /tmp is a small per-user tmpfs on some machines; Flutter's test compiler needs room.
FLUTTER_TMP := $(HOME)/.cache/monterrey-tmp
IMAGE       := monterrey:dev

.PHONY: help
help: ## List targets
	@grep -hE '^[a-zA-Z_-]+:.*## ' $(MAKEFILE_LIST) | awk -F':.*## ' '{printf "  \033[36m%-18s\033[0m %s\n", $$1, $$2}'

# --- design tokens & assets ---------------------------------------------------
.PHONY: tokens tokens-check fonts sample-library
tokens: ## Regenerate Dart/CSS/TS tokens from design/tokens.json
	dart run tools/gen_tokens.dart

tokens-check: ## Fail if generated token files are stale
	dart run tools/gen_tokens.dart --check

fonts: ## Re-download bundled fonts (pinned google/fonts revision)
	tools/fetch-fonts.sh

sample-library: ## Download sample EPUBs and generate CBZ/EPUB fixtures
	tools/sample-library/fetch.sh

# --- server (Go) ----------------------------------------------------------------
.PHONY: server-dev server-test server-lint
server-dev: ## Run the server on :8080 (serves web/dist if built)
	cd server && MONTERREY_WEB_DIR=$(CURDIR)/web/dist $(GO) run ./cmd/monterrey

server-test: ## Go unit tests
	cd server && $(GO) test ./...

server-lint: ## go vet + staticcheck
	cd server && $(GO) vet ./... && $(GO) run $(STATICCHECK) ./...

# --- web ------------------------------------------------------------------------
.PHONY: web-dev web-test web-lint web-build
web/node_modules: web/package-lock.json
	cd web && npm ci
	@touch $@

web-dev: web/node_modules ## Vite dev server (proxies /api to :8080)
	cd web && npm run dev

web-test: web/node_modules ## Vitest
	cd web && npm test

web-lint: web/node_modules ## Typecheck + oxlint
	cd web && npm run typecheck && npm run lint

web-build: web/node_modules ## Production build into web/dist
	cd web && npm run build

# --- app (Flutter) --------------------------------------------------------------
.PHONY: app-test app-lint app-goldens app-run
app-test: ## Flutter tests (incl. goldens)
	@mkdir -p $(FLUTTER_TMP)
	cd app && TMPDIR=$(FLUTTER_TMP) flutter test

app-lint: ## flutter analyze
	cd app && flutter analyze

app-goldens: ## Re-record golden images after an intended visual change
	@mkdir -p $(FLUTTER_TMP)
	cd app && TMPDIR=$(FLUTTER_TMP) flutter test --update-goldens --tags golden

app-run: ## Run the app on a connected device/emulator
	cd app && flutter run

# --- everything -----------------------------------------------------------------
.PHONY: test lint build docker-build ci-local
ci-local: ## Run the CI workflow's jobs locally in clean containers
	tools/ci-local.sh

test: server-test web-test app-test ## All tests

lint: tokens-check server-lint web-lint app-lint ## All static checks

build: web-build docker-build ## Web bundle + server image

docker-build: ## Build the server image (includes the web app)
	docker build -f docker/Dockerfile -t $(IMAGE) .
