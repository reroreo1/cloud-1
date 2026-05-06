#!/bin/bash
set -e

echo "[1/3] Stopping stack..."
cd /home/ansibleuser/stack && docker compose down --volumes --remove-orphans 2>/dev/null || true

echo "[2/3] Wiping volume data..."
docker run --rm -v /home/ansibleuser/data/mariadb:/target alpine sh -c "rm -rf /target/*" 2>/dev/null || true
rm -rf /home/ansibleuser/data/wordpress
rm -rf /home/ansibleuser/nginx

echo "[3/3] Done. Run ansible-playbook to redeploy."
