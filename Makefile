.PHONY: pub-get setup-hooks format format-check analyze build-api build-docker-api migrate seed-dev seed-pilot smoke test test-shared test-api-static test-api test-app check-static check up down

pub-get:
	flutter pub get

setup-hooks:
	git config core.hooksPath .githooks

format:
	dart format packages/shared apps/api apps/app

format-check:
	dart format --output=none --set-exit-if-changed packages/shared apps/api apps/app

analyze:
	dart analyze --fatal-infos

build-api:
	cd apps/api && dart_frog build && rm -rf build .dart_tool/package_config.json

build-docker-api:
	BUILDKIT_PROGRESS=plain docker compose build api

migrate:
	cd apps/api && dart run bin/migrate.dart

seed-dev:
	cd apps/api && dart run bin/seed_dev.dart

seed-pilot:
	cd apps/api && dart run bin/seed_pilot.dart

smoke:
	BUILDKIT_PROGRESS=plain docker compose up -d --build --wait postgres minio minio-init api
	$(MAKE) seed-pilot
	cd apps/api && dart run bin/smoke_full_day.dart

test-shared:
	cd packages/shared && dart test

test-api-static:
	dart test apps/api/test/routes_sync_test.dart apps/api/test/config_env_sync_test.dart

test-api:
	cd apps/api && dart test

test-app:
	cd apps/app && flutter test

test: test-shared test-api test-app

check-static: format-check analyze test-shared test-api-static

check: check-static build-api test-api test-app

up:
	BUILDKIT_PROGRESS=plain docker compose up -d --build --quiet-pull

down:
	docker compose down
