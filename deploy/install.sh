#!/usr/bin/env bash
#
# Installs HUIFAX on a fresh Debian 13 host (for example a Proxmox LXC
# container) with FrankenPHP, behind a reverse proxy that terminates HTTPS.
#
#   HUIFAX_URL=https://huifax.example.org bash install.sh
#
# Optional settings (environment variables):
#   HUIFAX_PROXY_IP    Address of the reverse proxy; only it will be trusted
#                      for X-Forwarded-* headers. Default: private ranges.
#   HUIFAX_TIMEZONE    Instance timezone. Default: the one in .env.example.
#   HUIFAX_DIR         Installation directory. Default: /srv/huifax.
#   HUIFAX_REPO        Git repository to install from.
#   HUIFAX_REF         Branch to follow. Default: main.
#   HUIFAX_PHP_SERIES  PHP series of the FrankenPHP packages. Default: 85.
#
# It is safe to run again: each step keeps what is already in place.

set -euo pipefail

APP_URL="${HUIFAX_URL:-}"
PROXY_IP="${HUIFAX_PROXY_IP:-}"
TIMEZONE="${HUIFAX_TIMEZONE:-}"
APP_DIR="${HUIFAX_DIR:-/srv/huifax}"
REPO="${HUIFAX_REPO:-https://github.com/pichilemutvorg/huifax.git}"
REF="${HUIFAX_REF:-main}"
PHP_SERIES="${HUIFAX_PHP_SERIES:-85}"

APP_USER=frankenphp
PRIVATE_RANGES='10.0.0.0/8,172.16.0.0/12,192.168.0.0/16,127.0.0.0/8,fc00::/7,::1'

step() { printf '\n==> %s\n' "$*"; }
fail() { printf 'Error: %s\n' "$*" >&2; exit 1; }

[ "$(id -u)" -eq 0 ] || fail 'run this script as root.'
[[ "$APP_URL" =~ ^https?://[^/]+$ ]] \
    || fail 'set HUIFAX_URL to the public address, e.g. HUIFAX_URL=https://huifax.example.org (no trailing slash).'
[[ "$APP_DIR" = /* && "$APP_DIR" != /home/* && "$APP_DIR" != /root/* ]] \
    || fail 'HUIFAX_DIR must be an absolute path outside /home and /root (the service cannot read them).'

export DEBIAN_FRONTEND=noninteractive

step 'Installing system packages'
apt-get update -qq
apt-get install -y -qq ca-certificates curl git unzip sqlite3 nodejs npm >/dev/null

step "Installing FrankenPHP (PHP series $PHP_SERIES)"
keyring="/etc/apt/keyrings/static-php${PHP_SERIES}.asc"
if [ ! -s "$keyring" ]; then
    install -d -m 0755 /etc/apt/keyrings
    curl -fsSL "https://pkg.henderkes.com/api/packages/${PHP_SERIES}/debian/repository.key" -o "$keyring"
fi
echo "deb [signed-by=$keyring] https://pkg.henderkes.com/api/packages/${PHP_SERIES}/debian php-zts main" \
    > "/etc/apt/sources.list.d/static-php${PHP_SERIES}.list"
apt-get update -qq
apt-get install -y -qq frankenphp \
    php-zts-pdo php-zts-pdo-sqlite php-zts-sqlite3 php-zts-intl php-zts-gd \
    php-zts-zip php-zts-bcmath php-zts-curl php-zts-fileinfo >/dev/null

if [ ! -x /usr/local/bin/composer ]; then
    step 'Installing Composer'
    installer="$(mktemp)"
    curl -fsSL https://getcomposer.org/installer -o "$installer"
    expected="$(curl -fsSL https://composer.github.io/installer.sig)"
    [ "$(sha384sum "$installer" | cut -d' ' -f1)" = "$expected" ] || fail 'the Composer installer checksum does not match.'
    php "$installer" --quiet --install-dir=/usr/local/bin --filename=composer
    rm -f "$installer"
fi

app_home="$(getent passwd "$APP_USER" | cut -d: -f6)"
as_app() { runuser -u "$APP_USER" -- env HOME="$app_home" "$@"; }

if [ ! -d "$APP_DIR/.git" ]; then
    step "Cloning $REPO ($REF) into $APP_DIR"
    install -d -o "$APP_USER" -g "$APP_USER" "$APP_DIR"
    as_app git clone --quiet --branch "$REF" "$REPO" "$APP_DIR"
fi

cd "$APP_DIR"

# Sets KEY=value in .env, replacing the line if the key is already there.
set_env() {
    local key="$1" value="$2"
    if grep -q "^${key}=" .env; then
        sed -i "s|^${key}=.*|${key}=${value}|" .env
    else
        printf '%s=%s\n' "$key" "$value" >> .env
    fi
}

new_env=false
if [ ! -f .env ]; then
    step 'Creating .env for production'
    new_env=true
    as_app cp .env.example .env
    chmod 600 .env
    set_env APP_ENV production
    set_env APP_DEBUG false
    set_env LOG_STACK daily
    set_env LOG_LEVEL warning
fi

set_env APP_URL "$APP_URL"
set_env TRUSTED_PROXIES "${PROXY_IP:-$PRIVATE_RANGES}"
if [[ "$APP_URL" = https://* ]]; then
    set_env SESSION_SECURE_COOKIE true
fi
if [ -n "$TIMEZONE" ]; then
    set_env APP_TIMEZONE "$TIMEZONE"
fi

step 'Configuring FrankenPHP'
caddyfile=/etc/frankenphp/Caddyfile
if [ -f "$caddyfile" ] && [ ! -f "$caddyfile.dist" ]; then
    cp "$caddyfile" "$caddyfile.dist"
fi
sed "s|/srv/huifax|$APP_DIR|g" deploy/Caddyfile > "$caddyfile"

step 'Installing systemd units'
for unit in deploy/systemd/*; do
    sed "s|/srv/huifax|$APP_DIR|g" "$unit" > "/etc/systemd/system/$(basename "$unit")"
done
systemctl daemon-reload

step 'Building the application'
as_app touch database/database.sqlite
# Composer runs artisan, which needs the key; generate it once dependencies exist.
as_app composer install --no-dev --no-interaction --no-progress --prefer-dist --optimize-autoloader --no-scripts
if $new_env; then
    as_app php artisan key:generate --force --no-interaction
fi
bash deploy/update.sh --no-pull

step 'Enabling services'
systemctl enable --quiet frankenphp huifax-scheduler.service huifax-backup.timer
systemctl restart frankenphp huifax-scheduler.service
systemctl start huifax-backup.timer

cat <<EOF

HUIFAX is installed in $APP_DIR and listening on port 80 (HTTP).

Next steps:
  1. Create the first administrator:
       cd $APP_DIR
       runuser -u $APP_USER -- php artisan make:filament-user
       runuser -u $APP_USER -- php artisan huifax:admin you@example.org
  2. Point the reverse proxy for $APP_URL to this host, port 80
     (see docs/despliegue.md).
  3. Open $APP_URL/admin and set up the content.

To update later: bash $APP_DIR/deploy/update.sh
EOF
