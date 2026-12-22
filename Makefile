SHELL := /usr/bin/env bash
.DEFAULT_GOAL := help

V1 ?= 50
V2 ?= 50

.PHONY: help tools up baseline istio gateway-api canary decommission rollback \
        validate validate-baseline validate-istio validate-canary validate-gateway-api \
        validate-post-migration lint down

help: ## Show available migration workflow targets
	@grep -E '^[a-zA-Z0-9_-]+:.*?## ' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-26s\033[0m %s\n", $$1, $$2}'

tools: ## Install pinned kind, kubectl, and istioctl into ./.bin
	@bash scripts/install-tools.sh

up: baseline istio ## Run Phases 1 & 2 (Kind + NGINX baseline + Istio side-by-side)
	@echo "Dual-controller migration environment is ready. Run 'make validate' next."

baseline: ## Phase 1: Create Kind cluster, install Ingress-NGINX, deploy shared apps & TLS
	@bash scripts/setup-kind.sh
	@bash scripts/install-ingress-nginx.sh
	@bash scripts/deploy-baseline.sh

istio: ## Phase 2: Install Istio 1.32.1 (NodePort), inject sidecars, deploy Gateway & VirtualServices
	@bash scripts/install-istio.sh
	@bash scripts/deploy-istio-routes.sh

gateway-api: ## Bonus: Install Gateway API CRDs v1.7.0 and deploy portable Gateway + HTTPRoute
	@bash scripts/deploy-gateway-api.sh

canary: ## Phase 4: Shift echo.istio.local weights (usage: make canary V1=80 V2=20)
	@bash scripts/canary.sh $(V1) $(V2)

decommission: ## Phase 5: Validate Istio, enforce STRICT mTLS + AuthZ, remove Ingress-NGINX
	@bash scripts/decommission-nginx.sh

rollback: ## Roll back to PERMISSIVE mTLS and reinstall Ingress-NGINX alongside Istio
	@bash scripts/rollback.sh

validate: ## Phase 3: Validate parity across both Ingress-NGINX and Istio Gateway
	@bash tests/validate.sh all

validate-baseline: ## Validate baseline Ingress-NGINX routing, rewrite, TLS, and 404 handling
	@bash tests/validate.sh baseline

validate-istio: ## Validate Istio Gateway routing, headers, rewrite, TLS, and 404 handling
	@bash tests/validate.sh istio

validate-canary: ## Probe echo.istio.local to observe v1/v2 weighted distribution
	@bash tests/validate.sh canary

validate-gateway-api: ## Validate optional Kubernetes Gateway API HTTPRoute listener
	@bash tests/validate.sh gateway-api

validate-post-migration: ## Phase 5 check: confirm NGINX is removed, mTLS is STRICT, and Istio is healthy
	@bash tests/validate.sh post-migration

lint: ## Lint shell scripts (shellcheck) and YAML manifests (yamllint) if installed
	@shellcheck -x -P scripts scripts/*.sh tests/*.sh
	@yamllint -d "{extends: default, rules: {line-length: {max: 140}, document-start: disable, truthy: disable}}" \
		kind-config.yaml manifests/ .github/workflows/

down: ## Delete Kind cluster and remove local .bin/ and .certs/ artifacts
	@bash scripts/cleanup.sh
