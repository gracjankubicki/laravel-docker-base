#!/usr/bin/env bash

set -Eeuo pipefail

cd "$APP_ROOT"

command=(php artisan queue:work)

if [[ -n "$QUEUE_CONNECTION" ]]; then
    command+=("$QUEUE_CONNECTION")
fi

command+=(
    "--queue=${QUEUE_NAMES}"
    "--sleep=${QUEUE_SLEEP}"
    "--tries=${QUEUE_TRIES}"
    "--timeout=${QUEUE_TIMEOUT}"
)

if (( QUEUE_MAX_TIME > 0 )); then
    command+=("--max-time=${QUEUE_MAX_TIME}")
fi

exec "${command[@]}"
