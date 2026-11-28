#!/bin/bash
# Backend user-data (Express.js API as a systemd service).
# Expects: NODE_NAME REPO_URL BACKEND_DIR APP_PORT DB_HOST DB_NAME DB_USER DB_PASS INIT_DB
set -eux
exec > >(tee /var/log/todo-setup.log) 2>&1
export DEBIAN_FRONTEND=noninteractive

hostnamectl set-hostname "$NODE_NAME"
apt-get update -y
apt-get install -y curl git mysql-client ca-certificates
curl -fsSL https://deb.nodesource.com/setup_20.x | bash -
apt-get install -y nodejs

# ---- app code ----
git clone "$REPO_URL" /opt/todo-src
mkdir -p /opt/todo-api
cp -r "/opt/todo-src/$BACKEND_DIR/." /opt/todo-api/
cd /opt/todo-api
npm ci --omit=dev || npm install --omit=dev

useradd --system --home /opt/todo-api --shell /usr/sbin/nologin todoapp || true
chown -R todoapp:todoapp /opt/todo-api

# ---- secrets file (readable by root only) ----
cat > /etc/todo-api.env <<ENV
NODE_ENV=production
PORT=$APP_PORT
DB_HOST=$DB_HOST
DB_PORT=3306
DB_USER=$DB_USER
DB_PASS=$DB_PASS
DB_NAME=$DB_NAME
ENV
chmod 600 /etc/todo-api.env

# ---- create table + seed data (only on the server started with INIT_DB=1) ----
if [ "${INIT_DB:-0}" = "1" ]; then
  export MYSQL_PWD="$DB_PASS"
  for i in $(seq 1 40); do
    mysql -h "$DB_HOST" -u "$DB_USER" -e "SELECT 1" && break
    echo "waiting for RDS... ($i)"; sleep 15
  done

  mysql -h "$DB_HOST" -u "$DB_USER" "$DB_NAME" <<'SQL'
CREATE TABLE IF NOT EXISTS tasks (
  id INT AUTO_INCREMENT PRIMARY KEY,
  title VARCHAR(255) NOT NULL,
  completed TINYINT(1) NOT NULL DEFAULT 0,
  created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);
SQL

  COUNT=$(mysql -N -h "$DB_HOST" -u "$DB_USER" "$DB_NAME" -e "SELECT COUNT(*) FROM tasks")
  if [ "$COUNT" = "0" ]; then
    mysql -h "$DB_HOST" -u "$DB_USER" "$DB_NAME" <<'SQL'
INSERT INTO tasks (title, completed) VALUES
  ('Learn AWS VPC', 0),
  ('Deploy 3-tier app', 0),
  ('Take console screenshots', 0);
SQL
  fi
  unset MYSQL_PWD
fi

# ---- systemd service ----
cat > /etc/systemd/system/todo-api.service <<'UNIT'
[Unit]
Description=To-Do Express.js API
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=todoapp
Group=todoapp
WorkingDirectory=/opt/todo-api
EnvironmentFile=/etc/todo-api.env
ExecStart=/usr/bin/node /opt/todo-api/server.js
Restart=always
RestartSec=5
StandardOutput=journal
StandardError=journal
SyslogIdentifier=todo-api
NoNewPrivileges=true
PrivateTmp=true
ProtectSystem=full
ProtectHome=true

[Install]
WantedBy=multi-user.target
UNIT

systemctl daemon-reload
systemctl enable --now todo-api
sleep 3
systemctl --no-pager status todo-api || true
echo "backend ready"
