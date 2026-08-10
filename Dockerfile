# syntax=docker/dockerfile:1.7

ARG PHP_VERSION=8.5

FROM php:${PHP_VERSION}-fpm-bookworm AS extensions

ARG REDIS_EXTENSION_VERSION=6.3.0

RUN set -eux; \
    apt-get update; \
    apt-get install -y --no-install-recommends \
        libfreetype6-dev \
        libicu-dev \
        libjpeg62-turbo-dev \
        libpng-dev \
        libpq-dev \
        libwebp-dev \
        libzip-dev; \
    docker-php-ext-configure gd --with-freetype --with-jpeg --with-webp; \
    docker-php-ext-install -j"$(nproc)" \
        bcmath \
        exif \
        gd \
        intl \
        pcntl \
        pdo_mysql \
        pdo_pgsql \
        sockets \
        zip; \
    pecl install "redis-${REDIS_EXTENSION_VERSION}"; \
    docker-php-ext-enable redis; \
    rm -rf /tmp/pear /var/lib/apt/lists/*

FROM composer:2 AS composer

FROM php:${PHP_VERSION}-fpm-bookworm AS runtime

ARG PHP_VERSION
ARG APP_UID=1000
ARG APP_GID=1000
ARG OCI_SOURCE=https://github.com/gracjankubicki/laravel-docker-base
ARG OCI_REVISION=local
ARG OCI_VERSION=dev

LABEL org.opencontainers.image.title="Laravel PHP runtime" \
      org.opencontainers.image.description="Shared Laravel runtime with Nginx, PHP-FPM and Supervisor" \
      org.opencontainers.image.source="${OCI_SOURCE}" \
      org.opencontainers.image.revision="${OCI_REVISION}" \
      org.opencontainers.image.version="${OCI_VERSION}" \
      org.opencontainers.image.licenses="MIT"

ENV APP_ROOT=/var/www/html \
    RUN_WEB=true \
    RUN_QUEUE=true \
    RUN_SCHEDULER=true \
    QUEUE_CONNECTION=database \
    QUEUE_NAMES=default \
    QUEUE_WORKERS=1 \
    QUEUE_SLEEP=3 \
    QUEUE_TRIES=3 \
    QUEUE_TIMEOUT=90 \
    QUEUE_MAX_TIME=3600 \
    SHUTDOWN_TIMEOUT=100 \
    HEALTHCHECK_PATH=/up \
    OPCACHE_VALIDATE_TIMESTAMPS=false \
    COMPOSER_ALLOW_SUPERUSER=1 \
    PHP_VERSION_SERIES=${PHP_VERSION}

RUN set -eux; \
    apt-get update; \
    apt-get install -y --no-install-recommends \
        bash \
        ca-certificates \
        curl \
        git \
        libfreetype6 \
        libicu72 \
        libjpeg62-turbo \
        libpng16-16 \
        libpq5 \
        libwebp7 \
        libzip4 \
        nginx \
        procps \
        supervisor \
        unzip \
        zip; \
    rm -rf /var/lib/apt/lists/*; \
    groupadd --gid "${APP_GID}" app; \
    useradd --uid "${APP_UID}" --gid "${APP_GID}" --create-home --shell /bin/bash app; \
    rm -f /etc/nginx/sites-enabled/default; \
    mkdir -p \
        /etc/supervisor/conf.d \
        /etc/supervisor/templates \
        /run/nginx \
        /run/php \
        /run/supervisor \
        "${APP_ROOT}"; \
    chown -R app:app "${APP_ROOT}" /home/app

COPY --from=extensions /usr/local/lib/php/extensions/ /usr/local/lib/php/extensions/
COPY --from=extensions /usr/local/etc/php/conf.d/ /usr/local/etc/php/conf.d/
COPY --from=composer /usr/bin/composer /usr/local/bin/composer

RUN cp "${PHP_INI_DIR}/php.ini-production" "${PHP_INI_DIR}/php.ini"

COPY php/laravel.ini ${PHP_INI_DIR}/conf.d/99-laravel.ini
COPY php/fpm-pool.conf /usr/local/etc/php-fpm.d/zz-laravel.conf
COPY nginx/nginx.conf /etc/nginx/nginx.conf
COPY nginx/default.conf /etc/nginx/conf.d/default.conf
COPY supervisor/supervisord.conf /etc/supervisor/supervisord.conf
COPY supervisor/templates/ /etc/supervisor/templates/
COPY --chmod=0755 scripts/entrypoint.sh /usr/local/bin/laravel-entrypoint
COPY --chmod=0755 scripts/configure-runtime.sh /usr/local/bin/configure-laravel-runtime
COPY --chmod=0755 scripts/healthcheck.sh /usr/local/bin/laravel-healthcheck
COPY --chmod=0755 scripts/start-queue-worker.sh /usr/local/bin/start-queue-worker
COPY --chmod=0755 scripts/start-scheduler.sh /usr/local/bin/start-scheduler

WORKDIR ${APP_ROOT}

EXPOSE 8080

STOPSIGNAL SIGTERM

HEALTHCHECK --interval=15s --timeout=5s --start-period=30s --retries=3 \
    CMD ["/usr/local/bin/laravel-healthcheck"]

ENTRYPOINT ["/usr/local/bin/laravel-entrypoint"]
CMD ["/usr/bin/supervisord", "-n", "-c", "/etc/supervisor/supervisord.conf"]
