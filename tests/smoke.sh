#!/usr/bin/env bash

set -Eeuo pipefail

php_version=${1:-8.5}
base_image="laravel-docker-base:test-${php_version}"
fixture_image="laravel-docker-base:fixture-${php_version}"
name_prefix="laravel-runtime-${php_version//./-}-$$"
containers=()
started_container=

cleanup() {
    if (( ${#containers[@]} > 0 )); then
        docker rm -f "${containers[@]}" >/dev/null 2>&1 || true
    fi
}

trap cleanup EXIT

fail() {
    printf 'smoke test failed: %s\n' "$1" >&2
    exit 1
}

wait_for_health() {
    local container=$1
    local status

    for _ in $(seq 1 60); do
        status=$(docker inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}missing{{end}}' "$container")

        case "$status" in
            healthy) return 0 ;;
            unhealthy)
                docker logs "$container" >&2
                fail "${container} became unhealthy"
                ;;
        esac

        sleep 1
    done

    docker logs "$container" >&2
    fail "${container} did not become healthy"
}

start_container() {
    local suffix=$1
    shift
    local container="${name_prefix}-${suffix}"

    containers+=("$container")
    docker run --name "$container" -d "$@" "$fixture_image" >/dev/null
    wait_for_health "$container"
    started_container=$container
}

printf 'Building PHP %s runtime...\n' "$php_version"
docker build \
    --quiet \
    --build-arg "PHP_VERSION=${php_version}" \
    --tag "$base_image" \
    .

docker build \
    --quiet \
    --build-arg "BASE_IMAGE=${base_image}" \
    --tag "$fixture_image" \
    tests/fixture

actual_version=$(docker run --rm --entrypoint php "$base_image" -r 'echo PHP_MAJOR_VERSION.".".PHP_MINOR_VERSION;')
[[ "$actual_version" == "$php_version" ]] || fail "expected PHP ${php_version}, got ${actual_version}"

modules=$(docker run --rm --entrypoint php "$base_image" -m)
for extension in bcmath exif gd intl pcntl PDO pdo_mysql pdo_pgsql redis sockets zip; do
    grep -Eiq "^${extension}$" <<<"$modules" || fail "missing PHP extension ${extension}"
done
grep -Eiq '^Zend OPcache$' <<<"$modules" || fail 'missing Zend OPcache'

docker run --rm --entrypoint php-fpm "$fixture_image" -t >/dev/null
docker run --rm --entrypoint nginx "$fixture_image" -t >/dev/null
docker run --rm --entrypoint composer "$base_image" --version >/dev/null

start_container all -e QUEUE_WORKERS=2
all_container=$started_container
all_status=$(docker exec "$all_container" supervisorctl -c /etc/supervisor/supervisord.conf status)
[[ $(docker exec "$all_container" ps -o comm= -p 1 | tr -d '[:space:]') == supervisord ]] || fail 'supervisord is not PID 1'
[[ $(docker exec "$all_container" php -r 'echo ini_get("opcache.validate_timestamps");') == 0 ]] || fail 'production OPcache timestamp validation should be disabled by default'
grep -Eq '^php-fpm[[:space:]]+RUNNING' <<<"$all_status"
grep -Eq '^nginx[[:space:]]+RUNNING' <<<"$all_status"
[[ $(grep -Ec '^queue-worker:queue-worker_[0-9]+[[:space:]]+RUNNING' <<<"$all_status") -eq 2 ]]
grep -Eq '^scheduler[[:space:]]+RUNNING' <<<"$all_status"

worker_pid=$(docker exec "$all_container" supervisorctl -c /etc/supervisor/supervisord.conf pid queue-worker:queue-worker_00)
docker exec "$all_container" kill -TERM "$worker_pid"

restarted_worker_pid=$worker_pid
for _ in $(seq 1 20); do
    restarted_worker_pid=$(docker exec "$all_container" supervisorctl -c /etc/supervisor/supervisord.conf pid queue-worker:queue-worker_00 2>/dev/null || true)
    if [[ "$restarted_worker_pid" =~ ^[0-9]+$ && "$restarted_worker_pid" -ne "$worker_pid" ]]; then
        break
    fi
    sleep 1
done
[[ "$restarted_worker_pid" =~ ^[0-9]+$ && "$restarted_worker_pid" -ne "$worker_pid" ]] || fail 'queue worker was not restarted after a clean exit'

started_at=$(date +%s)
docker stop --time 120 "$all_container" >/dev/null
stopped_at=$(date +%s)
shutdown_duration=$((stopped_at - started_at))
(( shutdown_duration < 120 )) || fail "graceful shutdown took ${shutdown_duration}s"
[[ $(docker inspect --format '{{.State.ExitCode}}' "$all_container") -eq 0 ]] || fail 'all-in-one container exited with a non-zero code'
[[ $(docker inspect --format '{{.State.Pid}}' "$all_container") -eq 0 ]] || fail 'all-in-one container left a running PID'
all_logs=$(docker logs "$all_container" 2>&1)
grep -Fq 'queue:work stopped gracefully' <<<"$all_logs" || fail 'queue worker did not confirm graceful shutdown'
grep -Fq 'schedule:work stopped gracefully' <<<"$all_logs" || fail 'scheduler did not confirm graceful shutdown'

start_container web -e RUN_QUEUE=false -e RUN_SCHEDULER=false -e OPCACHE_VALIDATE_TIMESTAMPS=true
web_container=$started_container
web_status=$(docker exec "$web_container" supervisorctl -c /etc/supervisor/supervisord.conf status)
[[ $(docker exec "$web_container" php -r 'echo ini_get("opcache.validate_timestamps");') == 1 ]] || fail 'development OPcache timestamp validation was not enabled'
grep -Eq '^php-fpm[[:space:]]+RUNNING' <<<"$web_status"
grep -Eq '^nginx[[:space:]]+RUNNING' <<<"$web_status"
if grep -Eq 'queue-worker|scheduler' <<<"$web_status"; then
    fail 'web-only mode started a queue worker or scheduler'
fi

start_container queue -e RUN_WEB=false -e RUN_SCHEDULER=false
queue_container=$started_container
queue_status=$(docker exec "$queue_container" supervisorctl -c /etc/supervisor/supervisord.conf status)
grep -Eq '^queue-worker:queue-worker_00[[:space:]]+RUNNING' <<<"$queue_status"
if grep -Eq 'php-fpm|nginx|scheduler' <<<"$queue_status"; then
    fail 'queue-only mode started a web or scheduler process'
fi

start_container scheduler -e RUN_WEB=false -e RUN_QUEUE=false
scheduler_container=$started_container
scheduler_status=$(docker exec "$scheduler_container" supervisorctl -c /etc/supervisor/supervisord.conf status)
grep -Eq '^scheduler[[:space:]]+RUNNING' <<<"$scheduler_status"
if grep -Eq 'php-fpm|nginx|queue-worker' <<<"$scheduler_status"; then
    fail 'scheduler-only mode started a web or queue process'
fi

set +e
docker run --rm \
    -e RUN_WEB=false \
    -e RUN_QUEUE=false \
    -e RUN_SCHEDULER=false \
    "$fixture_image" >/dev/null 2>&1
invalid_roles_exit=$?
set -e
[[ "$invalid_roles_exit" -eq 64 ]] || fail "configuration with every role disabled returned ${invalid_roles_exit}, expected 64"

set +e
docker run --rm \
    -e QUEUE_TIMEOUT=100 \
    -e SHUTDOWN_TIMEOUT=100 \
    "$fixture_image" >/dev/null 2>&1
invalid_timeout_exit=$?
set -e
[[ "$invalid_timeout_exit" -eq 64 ]] || fail "invalid timeout configuration returned ${invalid_timeout_exit}, expected 64"

printf 'PHP %s smoke test passed; graceful shutdown took %ss.\n' "$php_version" "$shutdown_duration"
