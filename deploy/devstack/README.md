# Local DevStack dev environment for Sunrise

Reproducible single-VM backend (DevStack + Keycloak + Ceph RGW/STS) for
developing Sunrise locally with the full Keycloak -> Keystone federation login.
Everything is configured by the Ansible roles under [`ansible/`](ansible/);
Vagrant just builds the VM and runs them.

```mermaid
flowchart LR
    Browser["Browser (Mac)"] --> Sunrise["Sunrise pnpm dev :9990 (Mac)"]
    Sunrise -->|OIDC + token-exchange| KC["Keycloak :8081 (VM)"]
    Sunrise -->|"Bearer federation, X-Auth-Token"| KS["Keystone /identity (VM)"]
    Sunrise -->|"AssumeRoleWithWebIdentity"| RGW["Ceph RGW S3/STS :8080 (VM)"]
    KS --> OS["Nova / Glance / Cinder / Neutron (VM)"]
```

## Prerequisites (on the Intel Mac)

- VirtualBox
- Vagrant
- Optional: `vagrant plugin install vagrant-disksize` (to grow the root disk to `disk_gb`)

## Usage

```bash
cd deploy/devstack
vagrant up            # first run builds the VM and runs stack.sh (~30-40 min)
```

When provisioning finishes, `.env.local` is written to the repo root (next to
`package.json`). Then, on the Mac:

```bash
cd ../..              # repo root
pnpm install
pnpm dev -p 9990
```

Open http://localhost:9990, enter the identity provider id `atmosphere`, and log
in as `demo` / `demo`.

## What gets configured

| Role | What it does |
| --- | --- |
| `common` | base packages, Docker, the `stack` user |
| `devstack` | clones DevStack, templates `local.conf` (Ceph plugin + RGW, `LIBVIRT_TYPE=qemu`), runs `stack.sh` |
| `keycloak` | runs Keycloak in Docker and imports the `atmosphere` realm (clients, audience mapper, test user) |
| `keystone_federation` | upstream `mod_auth_openidc` + OAuth-bearer vhost (JWKS over http) + IdP/mapping/protocol + Keystone `[auth]` methods |
| `rgw_sts` | Phase 2: enables STS, registers the Keycloak OIDC provider + `AssumeRoleSunrise` role, registers the `s3` catalog endpoint |
| `sunrise_env` | writes the repo-root `.env.local` |

## Configuration

All knobs live in [`ansible/group_vars/all.yml`](ansible/group_vars/all.yml)
(VM size, IP, ports, passwords, realm, client ids/secrets). The Vagrantfile
reads the same file for VM sizing, so there is a single source of truth.

The host-only IP (`192.168.56.10` by default) is used as the one hostname for
Keystone, RGW, and the Keycloak issuer, so the token `iss` matches from both the
browser and the Next.js server with no `/etc/hosts` edits.

## Re-running / resetting

```bash
vagrant provision     # re-run the Ansible roles (idempotent)
vagrant snapshot save clean   # snapshot after a good build
vagrant destroy       # tear it all down
```

## Known sharp edges

- **Nested virt:** VirtualBox on macOS can't pass VT-x to the guest, so Nova
  uses QEMU emulation (`LIBVIRT_TYPE=qemu`). Instances boot slowly; fine for UI
  dev.
- **Keycloak token-exchange:** the realm enables Standard Token Exchange v2
  (`group_vars: keycloak_features`, `keycloak_image`). If the STS step fails the
  exchange (HTTP 4xx), confirm the feature flag matches your Keycloak version and
  that `sunrise-server` has token exchange enabled.
- **Ceph CLI path:** the `rgw_sts` role calls `cephadm shell -- ceph ...`
  (`group_vars: ceph_cmd`). If `cephadm` is not on root's PATH in your build,
  override `ceph_cmd`. The RGW service name assumed for restart is `rgw.default`.
- **devstack-plugin-ceph RGW** is not in upstream CI; expect occasional
  roughness. RGW listens on `:8080` and Keycloak on `:8081` to avoid a clash.
- **STS thumbprint** is derived from Keycloak's JWKS `x5c` certs; if you recreate
  the realm signing key, re-run `vagrant provision`.
- **mod_auth_openidc must be the upstream build:** Ubuntu 22.04's 2.4.11
  *segfaults* when validating a bearer token (OpenSSL 3) and rejects an `http`
  JWKS URI. The role installs the upstream `.deb`
  (`group_vars: mod_auth_openidc_deb_url`); a federation request that resets the
  Apache connection (`fetch failed` in Sunrise, `HTTP 000` via curl) means the
  upstream module didn't get installed.
- **Keystone `[auth]` methods:** federation needs `openid` added (it maps to the
  Mapped plugin) and `external` *removed* — otherwise the `REMOTE_USER` that
  `mod_auth_openidc` sets makes Keystone's `external` plugin resolve a local user
  and clash with the federated one (symptom: `401 "requires authentication"`
  *after* the mapping logs show the user was shadowed). Controlled by
  `group_vars: keystone_auth_methods`. Note `<method> = <plugin>` lines are NOT
  needed; `openid` resolves via the `keystone.auth.openid` entry point.
