# Homelab

Terraform creates the VMs on Proxmox. Ansible configures them and deploys the Docker Compose stacks.

| VM         | ID  | IP            | CPU | RAM  | Runs                                                                                                                            |
| ---------- | --- | ------------- | --- | ---- | ------------------------------------------------------------------------------------------------------------------------------- |
| production | 101 | 192.168.1.201 | 2   | 4 GB | apps (Traefik + cloudflared)                                                                                                    |
| staging    | 102 | 192.168.1.202 | 2   | 3 GB | apps (Traefik + cloudflared)                                                                                                    |
| custom     | 103 | 192.168.1.203 | 2   | 2 GB | Postgres 18 only (pickrr)                                                                                                       |
| plane      | 104 | 192.168.1.204 | 2   | 4 GB | self-contained Plane in `/opt/plane` (all-in-one `makeplane/plane-aio-community` container `plane`, plus own Postgres 18, Valkey, RabbitMQ, MinIO; compose project `plane`), Traefik + cloudflared |

Ansible roles per host:

- `servers` (production, staging): base, docker, edge, tailscale, deploy
- `custom`: base, docker, postgres
- `plane`: base, docker, edge, plane

The Cloudflare tunnel token lives on `plane` (it moved from `custom`; same tunnel, so DNS for `plane.sojunx.site` is unchanged).

## Debian 13 template (VM 9000)

```bash
wget https://cloud.debian.org/images/cloud/trixie/latest/debian-13-genericcloud-amd64.qcow2
qm create 9000 --name debian13-tpl --memory 2048 --cores 2 \
  --net0 virtio,bridge=vmbr0 --scsihw virtio-scsi-pci
qm set 9000 --scsi0 local-lvm:0,import-from=/root/debian-13-genericcloud-amd64.qcow2
qm set 9000 --ide2 local-lvm:cloudinit --boot order=scsi0 \
  --serial0 socket --vga serial0
qm template 9000
```

## Move Plane from custom to the plane VM

1. Back up the old Plane data **first** (custom still runs it with 7 GB):

   ```bash
   ssh dev@192.168.1.203 'docker exec postgres pg_dump -U postgres -Fc plane' > plane.dump
   # Uploads: copy the bucket out of the old MinIO with mc (its data dir is not plain files)
   ssh dev@192.168.1.203 'mkdir -p ~/plane-uploads && docker run --rm --network db -v ~/plane-uploads:/out \
     -e MC_HOST_old="http://root:$(docker exec minio printenv MINIO_ROOT_PASSWORD)@minio:9000" \
     pgsty/mc:RELEASE.2026-11-12T00-00-00Z mirror old/plane-uploads /out'
   scp -r dev@192.168.1.203:plane-uploads .
   ```

2. Create the plane VM and shrink `custom` to 2 GB (it reboots):

   ```bash
   cd terraform && terraform apply
   ```

3. Provision the plane VM:

   ```bash
   ansible-vault encrypt ansible/host_vars/plane.yaml
   cd ansible && ansible-playbook site.yaml --ask-vault-pass --limit plane
   ```

4. Restore on the plane VM, then start everything again. This migration is already done; the steps are kept as a runbook. `plane-db` is `postgres:18-alpine`, so a dump from the old Postgres 18 restores directly. Compose needs `sudo` because `/opt/plane/.env` is root-only (0600):

   ```bash
   scp plane.dump dev@192.168.1.204: && scp -r plane-uploads dev@192.168.1.204:
   ssh dev@192.168.1.204
   cd /opt/plane
   sudo docker compose stop plane
   sudo docker compose exec -T plane-db pg_restore -U plane -d plane --clean --if-exists --no-owner < ~/plane.dump
   # Old bucket "plane-uploads" becomes "uploads"
   docker run --rm --network plane_default -v ~/plane-uploads:/in \
     -e MC_HOST_new="http://plane:$(sudo docker compose exec -T plane-minio printenv MINIO_ROOT_PASSWORD)@plane-minio:9000" \
     pgsty/mc:RELEASE.2026-11-12T00-00-00Z mirror /in new/uploads
   sudo docker compose start plane
   ```

   Log in at https://plane.sojunx.site and open an issue with an attachment to check.

5. Clean up `custom`. **`-v` deletes data: run this only after the restore is verified.**

   ```bash
   ssh dev@192.168.1.203 'cd /opt/plane && docker compose down; for s in redis rabbitmq minio edge; do (cd /opt/$s && docker compose down -v); done; sudo rm -rf /opt/{plane,redis,rabbitmq,minio,edge}; docker network rm db proxy'
   cd ansible && ansible-playbook site.yaml --ask-vault-pass --limit custom
   ```

6. Cloudflare:
   - In the tunnel config, delete the public hostname `s3.sojunx.site`. It is no longer served.
   - In Zero Trust, add an Access application for `plane.sojunx.site`, path `god-mode` (email OTP, your email only). Signup is off (invite-only).
