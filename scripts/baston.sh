#!/bin/bash
# Bastion host user-data. Expects: NODE_NAME
set -eux
exec > >(tee /var/log/todo-setup.log) 2>&1
export DEBIAN_FRONTEND=noninteractive

hostnamectl set-hostname "$NODE_NAME"
apt-get update -y
apt-get upgrade -y
apt-get install -y fail2ban

# key-only SSH, no root login
sed -i 's/^#\?PasswordAuthentication.*/PasswordAuthentication no/' /etc/ssh/sshd_config
sed -i 's/^#\?PermitRootLogin.*/PermitRootLogin no/'               /etc/ssh/sshd_config
systemctl restart ssh

systemctl enable --now fail2ban
echo "bastion ready"
