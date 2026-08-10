#!/usr/bin/env bash

set -Eeuo pipefail

if [[ "${1:-}" == '/usr/bin/supervisord' || "${1:-}" == 'supervisord' ]]; then
    /usr/local/bin/configure-laravel-runtime

    install -d -o app -g app -m 0775 \
        "${APP_ROOT}/bootstrap/cache" \
        "${APP_ROOT}/storage/framework/cache" \
        "${APP_ROOT}/storage/framework/sessions" \
        "${APP_ROOT}/storage/framework/views" \
        "${APP_ROOT}/storage/logs"
fi

exec "$@"
