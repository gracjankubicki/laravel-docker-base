#!/usr/bin/env bash

set -Eeuo pipefail

shellcheck scripts/*.sh tests/*.sh
docker build --check --build-arg PHP_VERSION=8.5 .

for forbidden_file in id_rsa id_ed25519; do
    if find . -path './.git' -prune -o -type f -name "$forbidden_file" -print | grep -q .; then
        printf 'forbidden secret file found: %s\n' "$forbidden_file" >&2
        exit 1
    fi
done

if git grep -I -E -- '(BEGIN (RSA |OPENSSH )?PRIVATE KEY|github_pat_|ghp_)' -- . ':(exclude)tests/static.sh'; then
    printf 'possible credential material found\n' >&2
    exit 1
fi
