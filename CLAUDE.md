# Homelab

IaC for one Proxmox host: **Terraform** (`terraform/`) creates VMs, **Ansible** (`ansible/`) configures them and deploys Docker Compose stacks. Public traffic: Cloudflare Tunnel → Traefik. The Debian 13 cloud-init template (VM 9000) is built manually (see README).

## Terraform

- `bpg/proxmox` with API token (`pm_endpoint`, `pm_api_token` in gitignored `terraform.tfvars`). Node `proxmox`, storage `local-lvm`, bridge `vmbr0`, gateway `192.168.1.1`.
- VMs cloned from 9000 via one `for_each` map `local.vms`; cloud-init user `dev`, key `~/.ssh/id_ed25519_cloud.pub`.

| VM         | ID  | CPU | RAM  | Disk  | IP   |
| ---------- | --- | --- | ---- | ----- | ---- |
| production | 101 | 2   | 4 GB | 20 GB | .201 |
| staging    | 102 | 2   | 3 GB | 20 GB | .202 |
| custom     | 103 | 2   | 2 GB | 40 GB | .203 |
| plane      | 104 | 2   | 4 GB | 20 GB | .204 |

- Host: 6 cores, ~16 GB. No RAM overcommit (13 GB allocated, ~2.5 GB left for Proxmox; CPU may exceed 6). Disks only grow.
- All VMs: `cpu.type = "host"` (images like Silo and `sharp` need x86-64-v2; the default `qemu64` crashes them) and `memory.floating = dedicated` (balloon device without shrinking: the guest returns free/cache pages and Proxmox shows real usage). Changing either reboots the VM.
- Keep `prevent_destroy` and the `moved` blocks.

## Ansible

`ansible.cfg`: `remote_user=dev`, pipelining on. Collections in `requirements.yaml`.

- `servers` (production, staging): base → docker → edge → tailscale → deploy
- `custom`: base → docker → postgres (no edge; Postgres only, for pickrr)
- `plane`: base → docker → edge → plane

| Role      | Purpose                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                |
| --------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| base      | packages, TZ Asia/Ho_Chi_Minh, vim/aliases, UFW (deny in, allow SSH), `/swapfile` (`swap_size_mb`: 1024, 2048 on plane; `vm.swappiness=10`)                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                            |
| docker    | Docker CE + compose/buildx; `dev` in docker group                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                         |
| edge      | `proxy` network; Traefik v3 + cloudflared in `/opt/edge`; needs `tunnel_token`                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                         |
| tailscale | joins with `tag:server`; first join needs `-e tailscale_authkey=…`                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                     |
| deploy    | `deploy` user (docker group), CI SSH key, `/opt/apps`                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                            |
| postgres  | Postgres 18-alpine on custom, host `postgres`, LAN :5432 (compose default network); roles/DBs from `postgres_users` / `postgres_databases`; `postgres_settings` tuned for 2 GB                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                         |
| plane     | Plane (`plane_version` = AIO tag) in `/opt/plane`, self-contained: one `plane` container (`makeplane/plane-aio-community`; supervisor runs api, worker, beat, live, space, migrator and a Caddy that serves web/admin static and routes /api /auth /live /spaces; migrations run automatically on start) plus `plane-db` (postgres:18-alpine, small buffers; data came from the old Postgres 18), `plane-redis` (Valkey, 64mb, no persistence, no password, internal), `plane-mq` (RabbitMQ 3.13-alpine, `+S 1:1`), `plane-minio` (Silo, no console, private bucket `uploads`). Nothing published on the host. json-file logs 10m x3. Measured RAM: AIO ~1.0 GB, whole VM ~1.8 GB used of 3.9 GB |

## Networking

- Internet → Cloudflare (`*.sojunx.site`, TLS ends here) → cloudflared → Traefik HTTP :80 → container on `proxy`.
- Expose an app: join external `proxy` network; labels `traefik.enable=true`, `traefik.docker.network=proxy`, `Host()` rule on `web` entrypoint, service port.
- Plane: router `plane` = whole `Host()` → AIO :80 (its Caddy does the internal routing); router `plane-uploads` = `Host() && PathPrefix(`/uploads`)` → plane-minio:9000 (longest rule wins). The AIO forces `USE_MINIO=0`, so `AWS_S3_ENDPOINT_URL` = `https://plane.sojunx.site` (`plane_s3_endpoint`): Plane's own S3 calls and presigned URLs go Cloudflare → Traefik → MinIO (path-style, s3v4, `AWS_REGION` us-east-1).
- Plane security: no host ports, UFW deny in, API/auth rate limits. Signup is changed in /god-mode. `/god-mode` should sit behind a Cloudflare Access policy (Zero Trust → Access → Applications → self-hosted, `plane.sojunx.site` path `god-mode`, email OTP allow-list). The Cloudflare Tunnel token is in `host_vars/plane.yaml` (moved from custom; same tunnel, DNS unchanged).
- Admin: Tailscale (production/staging) or LAN 192.168.1.0/24.

## Secrets

- `host_vars/*.yaml` are Ansible Vault-encrypted (production/staging: tunnel tokens; custom: `vault_pg_*`; plane: `tunnel_token`, `vault_plane_{secret_key,live_secret_key,db_password,rabbitmq_password,minio_password}`). Never commit decrypted: run `ansible-vault encrypt host_vars/<host>.yaml` before committing. `group_vars/custom.yaml` and `plane.yaml` map `vault_*` → role vars.
- Roles assert required secrets and use `no_log: true` on secret tasks. mc gets credentials via env (`MC_HOST_local`), not argv.

## Commands

```bash
cd terraform && terraform init && terraform plan && terraform apply
cd ansible && ansible-galaxy collection install -r requirements.yaml
ansible-playbook site.yaml --ask-vault-pass [--limit custom] [-e tailscale_authkey=tskey-auth-...]
ansible-vault edit host_vars/<host>.yaml
```

## Conventions

- Role layout: `tasks/main.yaml`, `defaults/main.yaml`, `templates/{compose.yaml,env}.j2`; stacks in `/opt/<name>`.
- `.yaml` not `.yml`; FQCN modules; apply with `community.docker.docker_compose_v2`; `.env` mode `0600`.
- Bind-mount config directories, not single files (Ansible rewrites files atomically; a file mount keeps the old inode).

## Gotchas

- Docker published ports bypass UFW: Postgres :5432 on custom is reachable beyond the LAN. Plane publishes nothing.
- Plane uses its own Valkey, always db 0 (`redis.Redis.from_url(..., db=0)`).
- Plane upgrade: bump `plane_version` (AIO tag). The AIO's `start.sh` only lets you override some env vars; others come from `/app/plane.env` inside the image.
- `custom` and `plane` get no Tailscale or deploy user.
- Proxmox provider uses `insecure = true` (no TLS checks).
- `traefik:v3` and `cloudflared:latest` are unpinned.
