# cloud-1

Ansible playbook that provisions a single Azure VM (Ubuntu 22.04 Jammy) with a fully automated, Dockerized LEMP-ish stack behind HTTPS.

**Live URL:** `https://rezzahra.duckdns.org`

---

## Stack Overview

```
Internet (HTTPS 443 / HTTP 80)
        │
   nginx_proxy          ← Nginx:stable-alpine, TLS termination
        │
        ├──  /            → wordpress_container  (wordpress:latest)
        └──  /phpmyadmin/ → phpmyadmin_container (phpmyadmin:latest, localhost-only)
                                  │
                          mariadb_container  (mariadb:10.6)
                                  │
                     /home/ansibleuser/data/mariadb  (host volume)
```

All containers share the `cloud1_network` Docker bridge network. Container names are DNS hostnames on that network — renaming any container breaks cross-container references.

---

## Architecture: Role Execution Order

`site.yml` runs five roles sequentially. **Order is load-bearing** — each role depends on the one before it.

| # | Role | What it does | Why it runs here |
|---|------|-------------|-----------------|
| 1 | `common` | Install Docker, update DuckDNS IP | Everything else needs Docker |
| 2 | `ssl` | Obtain Let's Encrypt cert (certbot standalone) | Port 80 must be free; no nginx container yet |
| 3 | `nginx` | Create `conf.d/` dir, render `default.conf` | Dir must exist before docker-compose bind-mounts it |
| 4 | `stack` | `docker compose up` (all four containers) | Requires cert + config on disk |
| 5 | `wordpress` | WP-CLI install, create `rezzahra` admin | Container must be running |

---

## Prerequisites

### Control machine (your laptop)

- Python 3 + pip
- Ansible (installed in a virtualenv — see below)
- `community.docker` collection
- SSH key at `~/.ssh/cloud-1.pem` (Azure-generated, from VM setup)
- Vault password file at `.vault_pass` (single line, gitignored)

### Target VM

- Ubuntu 22.04 LTS on Azure
- User `ansibleuser` with sudo access
- Port 22, 80, 443 open in the Azure NSG

---

## Local Setup

```bash
# Create and activate the virtualenv
python3 -m venv .venv
source .venv/bin/activate

# Install Ansible
pip install ansible

# Install required collection
ansible-galaxy collection install community.docker

# Create vault password file (ask a team member for the password)
echo "your-vault-password" > .vault_pass
```

---

## Running the Playbook

**Full deploy (first time or re-deploy after prune):**
```bash
ansible-playbook site.yml
```
> `ansible.cfg` already sets `inventory`, `vault_password_file`, and `host_key_checking` — no extra flags needed.

**Limit to a single role (by tag):**
```bash
ansible-playbook site.yml --tags nginx
```

**Dry run (no changes applied):**
```bash
ansible-playbook site.yml --check
```

---

## Vault (Secrets)

All secrets live in `group_vars/all/vault.yml`, AES256-encrypted by `ansible-vault`.

| Variable | Used for |
|---|---|
| `vault_db_root_password` | MariaDB root password |
| `vault_db_user_password` | MariaDB `wp_user` password (also used by WordPress) |
| `vault_wp_admin_user` | WordPress primary admin username |
| `vault_wp_admin_password` | WordPress primary admin password (also used for `rezzahra`) |
| `vault_wp_admin_email` | WordPress primary admin email |

**Edit vault:**
```bash
ansible-vault edit group_vars/all/vault.yml
```

> **Note:** The DuckDNS API token is currently hardcoded in `roles/common/tasks/main.yml`. To move it to the vault: add `vault_duckdns_token` to `vault.yml` and replace the literal token with `{{ vault_duckdns_token }}`.

---

## Key Files

```
ansible_quickstart/
├── site.yml                                  # Playbook entry point
├── inventory.ini                             # Target VM IP + SSH config
├── ansible.cfg                               # Ansible defaults (inventory, vault, etc.)
├── group_vars/all/vault.yml                  # Encrypted secrets
├── prune.sh                                  # Teardown script (run on the VM)
└── roles/
    ├── common/tasks/main.yml                 # Docker install + DuckDNS update
    ├── ssl/
    │   ├── defaults/main.yml                 # domain, certbot_email, nginx_certs_dir
    │   └── tasks/main.yml                    # certbot standalone + cert copy
    ├── nginx/
    │   ├── defaults/main.yml                 # domain, nginx_conf_dir, nginx_certs_dir
    │   ├── tasks/main.yml                    # Create conf.d dir + render config
    │   └── templates/default.conf.j2         # Nginx vhost: HTTP→HTTPS + proxy rules
    ├── stack/
    │   ├── tasks/main.yml                    # docker compose up
    │   └── templates/docker-compose.yml.j2   # Four-service compose spec
    └── wordpress/tasks/main.yml              # WP-CLI install + wp core install
```

---

## Data Persistence

All persistent data lives on the host VM under `/home/ansibleuser/`:

| Path | Contents |
|---|---|
| `data/mariadb/` | MariaDB database files |
| `data/wordpress/` | WordPress core files, uploads, plugins |
| `nginx/conf.d/` | Nginx vhost config (rendered by Ansible) |
| `nginx/certs/` | TLS certificates (copied from Let's Encrypt) |

Containers can be destroyed and recreated without data loss, as long as these directories are intact.

---

## Accessing phpMyAdmin

phpMyAdmin is restricted to `127.0.0.1` in the Nginx config. Access it via SSH tunnel:

```bash
# On your local machine:
ssh -L 8080:localhost:443 ansibleuser@51.105.234.87

# Then open in browser:
# https://localhost:8080/phpmyadmin/
```

---

## Full Teardown (Clean Redeploy)

SSH into the VM and run `prune.sh` as root:

```bash
ssh ansibleuser@51.105.234.87
sudo bash ~/stack/../prune.sh   # or copy prune.sh to the VM first
```

Then re-run the playbook from your local machine:
```bash
ansible-playbook site.yml
```

> **Warning:** `prune.sh` deletes all MariaDB data, WordPress files, and certs. There is no undo.

---

## TLS Certificate Renewal

Certbot does **not** auto-renew in this setup — there is no cron job or systemd timer configured. To renew manually:

```bash
# On the VM, stop nginx container to free port 80, then renew:
docker stop nginx_proxy
certbot renew
# Copy new certs to the bind-mount path:
cp /etc/letsencrypt/live/rezzahra.duckdns.org/fullchain.pem /home/ansibleuser/nginx/certs/
cp /etc/letsencrypt/live/rezzahra.duckdns.org/privkey.pem /home/ansibleuser/nginx/certs/
chown ansibleuser:ansibleuser /home/ansibleuser/nginx/certs/*.pem
docker start nginx_proxy
```

Or re-run the Ansible playbook — the `ssl` role's `creates` guard will skip cert issuance if the cert exists, but you'd need to remove the guard or delete the cert file to force renewal via Ansible.
