FROM dart:stable AS build

WORKDIR /workspace

COPY packages/shared/pubspec.yaml packages/shared/pubspec.yaml
COPY apps/api/pubspec.yaml apps/api/pubspec.yaml

RUN printf 'name: kitchen_hero_workspace\npublish_to: none\nenvironment:\n  sdk: ^3.6.0\nworkspace:\n  - packages/shared\n  - apps/api\n' > pubspec.yaml \
  && dart pub get \
  && dart pub global activate dart_frog_cli

ENV PATH="${PATH}:/root/.pub-cache/bin"

COPY packages/shared packages/shared
COPY apps/api apps/api

RUN dart pub get --offline \
  && cd apps/api \
  && dart_frog build \
  && dart compile exe build/bin/server.dart -o /workspace/server

FROM debian:bookworm-slim

RUN apt-get update \
  && apt-get install -y --no-install-recommends ca-certificates curl \
  && rm -rf /var/lib/apt/lists/*

WORKDIR /app

COPY --from=build /workspace/server /app/server
COPY --from=build /workspace/apps/api/migrations /app/migrations

EXPOSE 8080

CMD ["/app/server"]
