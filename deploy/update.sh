#!/usr/bin/env bash
#
# Updates a HUIFAX installation made with deploy/install.sh to the latest
# commit of its branch: dependencies, assets, migrations and caches.
#
#   bash /srv/huifax/deploy/update.sh
#
# Options:
#   --no-pull   Build what is already checked out, without fetching.

set -euo pipefail

APP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_USER=frankenphp
PULL=true

for arg in "$@"; do
    case "$arg" in
        --no-pull) PULL=false ;;
        *) printf 'Unknown option: %s\n' "$arg" >&2; exit 1 ;;
    esac
done

step() { printf '\n==> %s\n' "$*"; }
fail() { printf 'Error: %s\n' "$*" >&2; exit 1; }

[ "$(id -u)" -eq 0 ] || fail 'run this script as root.'
[ -f "$APP_DIR/.env" ] || fail "$APP_DIR/.env is missing; run deploy/install.sh first."

app_home="$(getent passwd "$APP_USER" | cut -d: -f6)"
as_app() { runuser -u "$APP_USER" -- env HOME="$app_home" "$@"; }

cd "$APP_DIR"

if $PULL; then
    step 'Fetching the latest version'
    before="$(as_app git rev-parse HEAD)"
    as_app git pull --quiet --ff-only
    after="$(as_app git rev-parse HEAD)"
    if [ "$before" = "$after" ]; then
        echo 'Already up to date; rebuilding anyway.'
    else
        as_app git --no-pager log --oneline "$before..$after"
    fi
fi

step 'Installing PHP dependencies'
as_app composer install --no-dev --no-interaction --no-progress --prefer-dist --optimize-autoloader

step 'Building assets'
as_app npm ci --no-audit --no-fund
as_app npm run build

step 'Migrating the database'
as_app php artisan migrate --force --no-interaction

if [ ! -L public/storage ]; then
    as_app php artisan storage:link
fi

step 'Caching configuration, routes and views'
as_app php artisan optimize

# Only restart what is already running: on the first install the services are
# started by install.sh once everything is in place.
restarted=false
for service in frankenphp huifax-scheduler.service; do
    if systemctl is-active --quiet "$service"; then
        systemctl restart "$service"
        restarted=true
    fi
done

if $restarted; then
    step 'Checking that the application responds'
    for _ in 1 2 3 4 5 6 7 8 9 10; do
        if curl -fsS -o /dev/null http://127.0.0.1/up; then
            echo "OK: HUIFAX is up at commit $(as_app git rev-parse --short HEAD)."
            exit 0
        fi
        sleep 1
    done
    fail 'the application does not respond at http://127.0.0.1/up; check: journalctl -u frankenphp -n 50'
fi
