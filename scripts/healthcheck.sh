#!/usr/bin/env bash

set -Eeuo pipefail

is_enabled() {
    case "${1,,}" in
        true|1|yes|on) return 0 ;;
        *) return 1 ;;
    esac
}

status_output=$(supervisorctl -c /etc/supervisor/supervisord.conf status)

if grep -Eq '[[:space:]](BACKOFF|EXITED|FATAL|STOPPED|UNKNOWN)[[:space:]]' <<<"$status_output"; then
    printf '%s\n' "$status_output" >&2
    exit 1
fi

if is_enabled "$RUN_WEB"; then
    grep -Eq '^php-fpm[[:space:]]+RUNNING' <<<"$status_output"
    grep -Eq '^nginx[[:space:]]+RUNNING' <<<"$status_output"
    curl --fail --silent --show-error --max-time 3 "http://127.0.0.1:8080${HEALTHCHECK_PATH}" >/dev/null
fi

if is_enabled "$RUN_QUEUE"; then
    running_workers=$(grep -Ec '^queue-worker:queue-worker_[0-9]+[[:space:]]+RUNNING' <<<"$status_output")
    [[ "$running_workers" -eq "$QUEUE_WORKERS" ]]
fi

if is_enabled "$RUN_SCHEDULER"; then
    grep -Eq '^scheduler[[:space:]]+RUNNING' <<<"$status_output"
fi
