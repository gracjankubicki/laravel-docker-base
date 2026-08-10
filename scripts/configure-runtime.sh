#!/usr/bin/env bash

set -Eeuo pipefail

readonly generated_dir=/etc/supervisor/conf.d
readonly templates_dir=/etc/supervisor/templates

fail() {
    printf 'runtime configuration error: %s\n' "$1" >&2
    exit 64
}

is_boolean() {
    case "${1,,}" in
        true|false|1|0|yes|no|on|off) return 0 ;;
        *) return 1 ;;
    esac
}

is_enabled() {
    case "${1,,}" in
        true|1|yes|on) return 0 ;;
        *) return 1 ;;
    esac
}

is_integer() {
    [[ "$1" =~ ^[0-9]+$ ]]
}

validate_boolean() {
    local name=$1
    local value=${!name}

    is_boolean "$value" || fail "${name} must be a boolean, got '${value}'"
}

validate_range() {
    local name=$1
    local minimum=$2
    local maximum=$3
    local value=${!name}

    is_integer "$value" || fail "${name} must be an integer, got '${value}'"
    (( value >= minimum && value <= maximum )) || fail "${name} must be between ${minimum} and ${maximum}, got '${value}'"
}

validate_boolean RUN_WEB
validate_boolean RUN_QUEUE
validate_boolean RUN_SCHEDULER
validate_boolean OPCACHE_VALIDATE_TIMESTAMPS

if ! is_enabled "$RUN_WEB" && ! is_enabled "$RUN_QUEUE" && ! is_enabled "$RUN_SCHEDULER"; then
    fail 'at least one of RUN_WEB, RUN_QUEUE or RUN_SCHEDULER must be enabled'
fi

validate_range QUEUE_WORKERS 1 32
validate_range QUEUE_SLEEP 0 60
validate_range QUEUE_TRIES 1 100
validate_range QUEUE_TIMEOUT 1 109
validate_range QUEUE_MAX_TIME 0 86400
validate_range SHUTDOWN_TIMEOUT 1 110

if (( QUEUE_TIMEOUT >= SHUTDOWN_TIMEOUT )); then
    fail "QUEUE_TIMEOUT (${QUEUE_TIMEOUT}) must be lower than SHUTDOWN_TIMEOUT (${SHUTDOWN_TIMEOUT})"
fi

if is_enabled "$OPCACHE_VALIDATE_TIMESTAMPS"; then
    printf 'opcache.validate_timestamps=1\n' > "${PHP_INI_DIR}/conf.d/zz-runtime.ini"
else
    printf 'opcache.validate_timestamps=0\n' > "${PHP_INI_DIR}/conf.d/zz-runtime.ini"
fi

rm -f "${generated_dir}"/*.conf

if is_enabled "$RUN_WEB"; then
    install -m 0644 "${templates_dir}/php-fpm.conf" "${generated_dir}/10-php-fpm.conf"
    install -m 0644 "${templates_dir}/nginx.conf" "${generated_dir}/20-nginx.conf"
fi

if is_enabled "$RUN_QUEUE"; then
    install -m 0644 "${templates_dir}/queue-worker.conf" "${generated_dir}/30-queue-worker.conf"
fi

if is_enabled "$RUN_SCHEDULER"; then
    install -m 0644 "${templates_dir}/scheduler.conf" "${generated_dir}/40-scheduler.conf"
fi
