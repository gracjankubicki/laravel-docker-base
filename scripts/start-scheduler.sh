#!/usr/bin/env bash

set -Eeuo pipefail

cd "$APP_ROOT"

exec php artisan schedule:work --no-interaction
