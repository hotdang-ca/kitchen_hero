FROM debian:bookworm-slim AS build

ARG FLUTTER_VERSION=3.50.1
ARG API_BASE_URL=http://localhost:8080

RUN apt-get update \
  && apt-get install -y --no-install-recommends \
    ca-certificates \
    curl \
    git \
    unzip \
    xz-utils \
  && rm -rf /var/lib/apt/lists/*

ENV FLUTTER_HOME=/usr/local/flutter
ENV PATH="${FLUTTER_HOME}/bin:${FLUTTER_HOME}/bin/cache/dart-sdk/bin:${PATH}"

RUN git clone --depth 1 --branch "${FLUTTER_VERSION}" https://github.com/flutter/flutter.git "${FLUTTER_HOME}" \
  && flutter config --enable-web --no-analytics \
  && flutter precache --web

WORKDIR /workspace

COPY packages/shared/pubspec.yaml packages/shared/pubspec.yaml
COPY apps/app/pubspec.yaml apps/app/pubspec.yaml

RUN printf 'name: kitchen_hero_workspace\npublish_to: none\nenvironment:\n  sdk: ^3.6.0\nworkspace:\n  - packages/shared\n  - apps/app\n' > pubspec.yaml \
  && flutter pub get

COPY packages/shared packages/shared
COPY apps/app apps/app

RUN flutter pub get --offline \
  && cd apps/app \
  && flutter build web --release --dart-define=API_BASE_URL="${API_BASE_URL}"

FROM nginx:1.27-alpine

COPY docker/nginx/default.conf /etc/nginx/conf.d/default.conf
COPY --from=build /workspace/apps/app/build/web /usr/share/nginx/html

EXPOSE 80
