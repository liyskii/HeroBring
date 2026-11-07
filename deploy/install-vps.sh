#!/usr/bin/env bash
# One-shot install of HeroBring on a fresh Ubuntu 22.04/24.04 or Debian 12 VPS.
# Run from the project folder as root (or with sudo):
#   sudo bash deploy/install-vps.sh              # app on port 80 via nginx
#   sudo DOMAIN=example.com bash deploy/install-vps.sh
#   sudo SEED=no bash deploy/install-vps.sh      # empty database, no demo users
# Re-running is safe: it keeps the existing .env and database unless RESET_DB=yes.
set -euo pipefail

APP_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_USER="${APP_USER:-herobring}"
PORT="${PORT:-3000}"
DOMAIN="${DOMAIN:-_}"
SEED="${SEED:-yes}"
RESET_DB="${RESET_DB:-no}"

[ "$(id -u)" -eq 0 ] || { echo "Run as root: sudo bash $0"; exit 1; }
echo "==> Installing into $APP_DIR"

export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq curl ca-certificates gnupg nginx mysql-server >/dev/null 2>&1 \
  || apt-get install -y -qq curl ca-certificates gnupg nginx mariadb-server >/dev/null

# Node.js 20 LTS (skip if a recent node is already there)
if ! command -v node >/dev/null || [ "$(node -p 'process.versions.node.split(".")[0]')" -lt 18 ]; then
  echo "==> Installing Node.js 20"
  curl -fsSL https://deb.nodesource.com/setup_20.x | bash - >/dev/null
  apt-get install -y -qq nodejs >/dev/null
fi
echo "==> node $(node -v)"

systemctl enable --now mysql 2>/dev/null || systemctl enable --now mariadb

# System user that runs the app
id "$APP_USER" >/dev/null 2>&1 || useradd --system --home "$APP_DIR" --shell /usr/sbin/nologin "$APP_USER"

# Database user + .env (generated once)
if [ ! -f "$APP_DIR/.env" ]; then
  DB_PASS="$(head -c 24 /dev/urandom | base64 | tr -dc 'A-Za-z0-9' | head -c 24)"
  mysql -uroot <<SQL
CREATE USER IF NOT EXISTS 'herobring'@'localhost' IDENTIFIED BY '${DB_PASS}';
ALTER USER 'herobring'@'localhost' IDENTIFIED BY '${DB_PASS}';
GRANT ALL PRIVILEGES ON herobring.* TO 'herobring'@'localhost';
-- db-reset drops and creates the database; functions need this with binary logging on
SET GLOBAL log_bin_trust_function_creators = 1;
FLUSH PRIVILEGES;
SQL
  cat > "$APP_DIR/.env" <<ENV
PORT=$PORT
HOST=127.0.0.1
DB_HOST=127.0.0.1
DB_PORT=3306
DB_USER=herobring
DB_PASSWORD=$DB_PASS
DB_NAME=herobring
COOKIE_SECURE=false
CR_API_TOKEN=
CR_API_BASE=https://api.clashroyale.com/v1
ENV
  chmod 600 "$APP_DIR/.env"
  RESET_DB=yes
  echo "==> Created .env with a random database password"
fi
# keep the trust setting across MySQL restarts
if [ -d /etc/mysql/mysql.conf.d ]; then
  printf '[mysqld]\nlog_bin_trust_function_creators = 1\n' > /etc/mysql/mysql.conf.d/herobring.cnf
fi

echo "==> npm install"
cd "$APP_DIR"
npm ci --omit=dev --no-audit --no-fund >/dev/null

if [ "$RESET_DB" = "yes" ]; then
  echo "==> Creating database"
  node scripts/db-reset.js
  if [ "$SEED" = "yes" ]; then
    node scripts/seed.js
  fi
fi

chown -R "$APP_USER":"$APP_USER" "$APP_DIR"

echo "==> systemd service"
cat > /etc/systemd/system/herobring.service <<UNIT
[Unit]
Description=HeroBring web app
After=network.target mysql.service mariadb.service

[Service]
Type=simple
User=$APP_USER
WorkingDirectory=$APP_DIR
Environment=NODE_ENV=production
ExecStart=$(command -v node) src/server.js
Restart=on-failure
RestartSec=3
NoNewPrivileges=true
ProtectSystem=full
PrivateTmp=true

[Install]
WantedBy=multi-user.target
UNIT
systemctl daemon-reload
systemctl enable --now herobring
systemctl restart herobring

echo "==> nginx"
cat > /etc/nginx/sites-available/herobring <<NGINX
server {
    listen 80;
    listen [::]:80;
    server_name $DOMAIN;
    client_max_body_size 1m;
    location / {
        proxy_pass http://127.0.0.1:$PORT;
        proxy_set_header Host \$host;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
    }
}
NGINX
ln -sf /etc/nginx/sites-available/herobring /etc/nginx/sites-enabled/herobring
rm -f /etc/nginx/sites-enabled/default
nginx -t -q && systemctl reload nginx
command -v ufw >/dev/null && ufw status | grep -q active && ufw allow 'Nginx Full' >/dev/null || true

sleep 2
if curl -fsS -o /dev/null "http://127.0.0.1:$PORT/"; then
  IP="$(curl -fsS -4 https://ifconfig.me 2>/dev/null || hostname -I | awk '{print $1}')"
  echo
  echo "HeroBring is running:  http://${DOMAIN/_/$IP}/"
  [ "$SEED" = "yes" ] && echo "Demo logins: admin / admin12345, yerassyl / password123  (change them before sharing the link)"
  echo "Logs: journalctl -u herobring -f     Restart: systemctl restart herobring"
  [ "$DOMAIN" != "_" ] && echo "HTTPS: apt install certbot python3-certbot-nginx && certbot --nginx -d $DOMAIN, then COOKIE_SECURE=true in .env"
else
  echo "The app did not answer. Check: journalctl -u herobring -n 50"
  exit 1
fi
