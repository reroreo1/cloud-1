#!/bin/bash
# prune.sh — full stack teardown for a clean redeploy.
#
# Run this ON THE VM (not from the Ansible control machine) when you need to
# wipe all state and start fresh:
#
#   ssh ansibleuser@<VM-IP>
#   sudo bash ~/prune.sh
#   # then re-run the playbook from your local machine
#
# WARNING: this deletes ALL persistent data — MariaDB database, WordPress uploads,
# and Nginx config/certs. There is no undo. Take a snapshot or backup first.
set -e

echo "[1/3] Stopping stack..."
# --volumes removes named volumes declared in docker-compose.yml (none here, but safe to pass).
# --remove-orphans removes containers for services no longer in the compose file.
# '|| true' prevents set -e from aborting if the stack isn't running.
cd /home/ansibleuser/stack && docker compose down --volumes --remove-orphans 2>/dev/null || true

echo "[2/3] Wiping volume data..."
# MariaDB data: run a throw-away Alpine container to delete files as root inside the
# bind-mount path. Direct 'rm -rf /home/ansibleuser/data/mariadb/*' can fail if files
# are owned by the mysql UID inside the container (UID 999), which may differ on the host.
docker run --rm -v /home/ansibleuser/data/mariadb:/target alpine sh -c "rm -rf /target/*" 2>/dev/null || true
# WordPress files and Nginx config/certs: owned by ansibleuser, safe to remove directly.
rm -rf /home/ansibleuser/data/wordpress
rm -rf /home/ansibleuser/nginx

echo "[3/3] Done. Run ansible-playbook to redeploy."
