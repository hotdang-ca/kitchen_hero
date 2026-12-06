.PHONY: pub-get format format-check analyze test test-shared test-api test-app check up down

pub-get:
	flutter pub get

format:
	dart format packages/shared apps/api apps/app

format-check:
	dart format --output=none --set-exit-if-changed packages/shared apps/api apps/app

analyze:
	dart analyze --fatal-infos

test-shared:
	cd packages/shared && dart test

test-api:
	cd apps/api && dart test

test-app:
	cd apps/app && flutter test

test: test-shared test-api test-app

check: format-check analyze test

up:
	docker compose up -d --build

down:
	docker compose down
