#!/bin/bash
# Frontend user-data (nginx + static To-Do page). Expects: NODE_NAME REPO_URL FRONTEND_DIR BE_A_IP BE_B_IP APP_PORT
set -eux
exec > >(tee /var/log/todo-setup.log) 2>&1
export DEBIAN_FRONTEND=noninteractive

hostnamectl set-hostname "$NODE_NAME"
apt-get update -y
apt-get install -y nginx git
rm -f /etc/nginx/sites-enabled/default

# fetch the site from your repo (works because the NAT Gateway gives outbound internet)
git clone "$REPO_URL" /opt/todo-src
mkdir -p /var/www/todo
cp -r "/opt/todo-src/$FRONTEND_DIR/." /var/www/todo/
chown -R www-data:www-data /var/www/todo

cat > /etc/nginx/conf.d/todo-frontend.conf <<'NGINX'
upstream backend_pool {
    least_conn;
    server @BE_A_IP@:@APP_PORT@ max_fails=3 fail_timeout=10s;
    server @BE_B_IP@:@APP_PORT@ max_fails=3 fail_timeout=10s;
    keepalive 16;
}

set_real_ip_from 10.0.0.0/16;
real_ip_header   X-Forwarded-For;

server {
    listen 80 default_server;
    server_name _;
    server_tokens off;

    root  /var/www/todo;
    index index.html;

    location / {
        try_files $uri $uri/ /index.html;
    }

    location /api/ {
        proxy_pass http://backend_pool;
        proxy_http_version 1.1;
        proxy_set_header Connection "";
        proxy_set_header Host              $host;
        proxy_set_header X-Real-IP         $remote_addr;
        proxy_set_header X-Forwarded-For   $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
        proxy_connect_timeout 5s;
        proxy_read_timeout    30s;
        proxy_next_upstream error timeout http_502 http_503 http_504;
    }

    location = /health {
        access_log off;
        default_type text/plain;
        return 200 "frontend ok\n";
    }

    access_log /var/log/nginx/todo-frontend.access.log;
    error_log  /var/log/nginx/todo-frontend.error.log warn;
}
NGINX

sed -i "s/@BE_A_IP@/$BE_A_IP/; s/@BE_B_IP@/$BE_B_IP/; s/@APP_PORT@/$APP_PORT/g" /etc/nginx/conf.d/todo-frontend.conf
nginx -t
systemctl enable nginx
systemctl restart nginx
echo "frontend ready"
