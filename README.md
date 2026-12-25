# tabernetes-infra

Deploy [tabernetes](https://github.com/fzakaria/tabernetes) (a Kubernetes cluster whose nodes are browser tabs) to a single VPS, with HTTPS and DNS handled for you.

Upstream's `nix run github:fzakaria/tabernetes#deploy` copies the agent to a machine, installs k3s and starts the agent on port 8000. Its README says to "put HTTPS in front of the port" yourself. This repo does that part. It wraps the upstream bundle and adds:

- **Traefik ingress** on ports 80/443, with an HTTP→HTTPS redirect.
- **cert-manager + Let's Encrypt** certificates, issued with the DNS-01 challenge through Cloudflare.
- **external-dns**, which creates the Cloudflare `A` record for your hostname.
- **UFW firewall**: only 22, 80 and 443 are open. Port 8000 (the agent) and 6443 (the k8s API) are not.

It also includes optional helpers (a Makefile and scripts in `bin/`) that:

- create a Linode VPS,
- create a local NixOS VM (Lima) to run the deploy from, if you don't have `nix` locally,
- mount the project directory into that VM for local development.

```
nix run github:osvaldotoja/tabernetes-infra#deploy-vps -- <ssh host> https://<your hostname>
```

---

## Read this first

These points trip people up.

1. **There are two machines, sometimes three.**
   - *Deploy host*: where you run `nix run`. It only needs Nix, SSH and network access to the target.
   - *Target VPS*: where tabernetes ends up. This is the machine k3s is installed on.
   - *Lima VM* (optional): a NixOS VM on your laptop that acts as the deploy host. **It is never the target.** The VM SSHes into the VPS and deploys there.
2. **The deploy host must be `x86_64-linux`.** `flake.nix` only defines packages for that system. On macOS, or on a Linux box without Nix, use the [Lima VM path](#path-c-no-nix-locally-use-a-local-nixos-vm-lima). The target VPS must be x86-64 Linux with systemd, per upstream.
3. **The public address is a URL, not a bare hostname.** Use `https://tabernet.es`. The scripts parse the hostname out of it, so `tabernet.es` alone will not work.
4. **Cloudflare is required.** Your domain's DNS zone must be on Cloudflare. DNS records and certificate challenges both go through the Cloudflare API.
5. **Certificates are `staging` by default.** Browsers don't trust Let's Encrypt staging certificates and will show a warning. This is intentional, so you don't hit Let's Encrypt rate limits while testing. See [Going to production](#going-to-production).
6. **The domain is guessed from the hostname.** The scripts take the last two labels, so `www.tabernet.es` gives the zone `tabernet.es`. Multi-part public suffixes such as `example.co.uk` are not handled.
7. **The VPS is assumed to be Ubuntu/Debian-like.** `ufw` is installed via cloud-init on the Linode path. On another provider, run `sudo apt install -y ufw` first.
8. **The SSH user needs passwordless `sudo`** on the target. The deploy runs `sudo rsync` and `sudo ... deploy-vps.sh`.
9. **Do not lock yourself out.** `deploy/ufw.sh` runs `ufw --force enable` and allows only `22/tcp` for SSH. If your sshd listens on another port, edit `deploy/ufw.sh` first.

---

## Choose your path

| I have... | Go to |
|---|---|
| Nix on Linux (x86_64) and an existing VPS | [Path A](#path-a-you-have-nix-and-a-vps) |
| Nix and no VPS yet (Linode) | [Path B](#path-b-create-a-linode-vps-first) then Path A |
| macOS, or no Nix locally | [Path C](#path-c-no-nix-locally-use-a-local-nixos-vm-lima) |
| Want to hack on this repo | [Local development](#local-development-mounting-the-project-directory) (the only case that needs a mount) |

---

## Prerequisites

### For every path

- A domain on **Cloudflare**.
- A **Cloudflare API token** (Cloudflare dashboard → My Profile → API Tokens). Per the [cert-manager docs](https://cert-manager.io/docs/configuration/acme/dns01/cloudflare/), it needs two permissions, scoped to your zone:
  - `Zone - DNS - Edit`
  - `Zone - Zone - Read`
- Your **Cloudflare Zone ID** (zone Overview page, right sidebar).
- An SSH key pair whose public key is authorized on the VPS.

### Path A and B: Nix

Install Nix ([nixos.org/download](https://nixos.org/download)). Flakes are still flagged experimental, so either enable them once:

```sh
mkdir -p ~/.config/nix
echo 'experimental-features = nix-command flakes' >> ~/.config/nix/nix.conf
```

or pass the flags on each call: `nix --extra-experimental-features 'nix-command flakes' run ...`.

### Path B: Linode tooling

[`linode-cli`](https://www.linode.com/docs/products/tools/cli/get-started/) (already authenticated), `direnv`, `envsubst` (from `gettext`) and `openssl`.

### Path C: Lima tooling

[`lima`](https://lima-vm.io/docs/installation/) (`limactl`), `direnv`, `envsubst`, `make`.

---

## Configuration

Settings are read from a **`.env`** file in the directory you run from. `.env` is git-ignored. Secrets stay on your machine, never in the repo.

```sh
git clone https://github.com/osvaldotoja/tabernetes-infra.git
cd tabernetes-infra
cp .env-sample .env
cp .envrc-sample .envrc     # contains: dotenv_if_exists  (direnv loads .env)
direnv allow
```

Edit `.env`. The `.env-sample` values are placeholders; replace all of them.

### Needed for every deploy

| Variable | Example | Meaning |
|---|---|---|
| `CLOUDFLARE_API_TOKEN` | `cfut_...` | Token with the permissions above |
| `CLOUDFLARE_ZONE_ID` | `0123...` | Zone ID of your domain |
| `LETSENCRYPT_EMAIL` | `you@example.com` | Contact email for Let's Encrypt (default: `admin@<domain>`) |
| `LETSENCRYPT_ENV` | `staging` or `production` | Which Let's Encrypt CA to use (default `staging`) |
| `TABERNETES_HOSTNAME` | `tabernet.es` | Hostname to serve |
| `PUBLIC_URL` | `https://tabernet.es` | Same, as a URL. Used by the `make` targets |

> **Order matters in `.env`.** It is loaded with bash `source` under `set -u`, so define a variable *above* any line that uses it (`PUBLIC_URL="https://${TABERNETES_HOSTNAME}"` comes after `TABERNETES_HOSTNAME`). `.env-sample` is already ordered this way.

### Passed through to the upstream tabernetes setup (all optional)

The deploy wrapper forwards these to the VPS if they are set. See the [upstream README](https://github.com/fzakaria/tabernetes#run-your-own) for what they do.

| Variable | This repo's default | Meaning |
|---|---|---|
| `SEEDS` | `2` | Headless browsers kept as nodes, so the cluster is never empty |
| `MAX_NODES` | `1000` | Max simultaneous tab nodes |
| `MAX_NODES_PER_ADDRESS` | `4` | Max nodes per client IP |
| `ZONE` | `America/Los_Angeles` | Time zone of the machine (used for the globe) |
| `DEMO` | `yes` | `no` skips the example workloads |

### Only for the helper scripts (Linode / Lima)

| Variable | Default | Used by |
|---|---|---|
| `LINODE_NAME` | `tabernetes` | VPS label and hostname |
| `LINODE_REGION` | `us-east` | `create-vps.sh` |
| `LINODE_TYPE` | `g6-standard-2` (2 vCPU / 4 GB) | `create-vps.sh` |
| `LINODE_IMAGE` | `linode/ubuntu24.04` | `create-vps.sh` |
| `SSH_CONFIG` | see `.env-sample` | `authorized_keys` block injected into cloud-init |
| `GH_USERNAME` | | GitHub user whose public keys (`ssh_import_id`) are authorized on the VPS |
| `VM_NAME` | `deploy-vm` | Lima VM name, used by every `make` target and script |
| `VM_USER` | `$USER` (`deploy` in the sample) | Login user in the Lima VM, and an extra user created on the VPS |
| `LIMAVM_ARGS` | *(empty)* | Extra `limactl start` flags (`--cpus=8`, ...). Don't put mount flags here. Use `make limavm-dev` |
| `GH_KEY_NAME` | `id_ed25519` | Private key in `~/.ssh` copied into the Lima VM |
| `GH_USER_KEYS_SHA` | | Nix hash of `https://github.com/<GH_USERNAME>.keys`, used in the VM's NixOS config |

`create-vps.sh` appends `LINODE_ROOT_PASSWORD`, `LINODE_ID` and `LINODE_IP` to **`.envrc`** (not `.env`). That is why direnv is used.

---

## Path A: you have Nix and a VPS

The VPS needs:

- x86-64 Linux with systemd, `ufw` and `rsync` installed,
- SSH access from your machine, with a user that has passwordless `sudo`,
- ports 22, 80 and 443 reachable from the internet.

Run:

```sh
# from the directory containing your .env
nix run github:osvaldotoja/tabernetes-infra#deploy-vps -- <ssh host> https://<your hostname>
```

Example:

```sh
nix run github:osvaldotoja/tabernetes-infra#deploy-vps -- deploy@203.0.113.10 https://tabernet.es
```

- `<ssh host>` is anything `ssh` accepts: `user@ip`, or a `Host` alias from `~/.ssh/config`.
- No `.env`? Pass values inline. Only the variables listed in the two tables above are forwarded to the VPS:

  ```sh
  CLOUDFLARE_API_TOKEN=... CLOUDFLARE_ZONE_ID=... LETSENCRYPT_EMAIL=you@example.com \
  nix run github:osvaldotoja/tabernetes-infra#deploy-vps -- deploy@203.0.113.10 https://tabernet.es
  ```

- Working from a clone? `nix run .#deploy-vps -- <ssh host> <url>` does the same thing.

### What happens (in order)

1. **Local:** the wrapper rsyncs a bundle to `/opt/tabernetes/` on the VPS. The bundle is the upstream tabernetes bundle plus this repo's `deploy/` scripts. The rsync uses `--delete`, so don't keep your own files in that directory.
2. **Remote, `deploy/deploy-vps.sh`:**
   1. `setup.sh` (upstream): installs k3s, the agent and the seed browsers.
   2. `deploy-extdns.sh`: installs external-dns (Helm) and creates an `A` record for your hostname pointing at the VPS's public IP. The record is not proxied by Cloudflare.
   3. `deploy-ingress.sh`: installs cert-manager (Helm, pinned version), creates the Let's Encrypt ClusterIssuers (staging and production), enables Traefik and the HTTP→HTTPS redirect, exposes the agent (`:8000`) through an Ingress, and waits up to 5 minutes for the certificate.
   4. `ufw.sh`: enables the firewall (22/80/443 plus the k3s pod and service CIDRs).
3. **Summary** is printed.

Then open `https://<your hostname>`. A staging certificate shows a browser warning. That is expected.

### Check it worked

kubectl runs on the VPS, so you don't need it locally:

```sh
HOST=deploy@203.0.113.10

ssh $HOST sudo kubectl get nodes -o wide
ssh $HOST sudo kubectl get certificate -n default
ssh $HOST sudo kubectl get ingress -n default
ssh $HOST sudo kubectl logs -n external-dns deploy/external-dns --tail=20
ssh $HOST sudo kubectl logs -n kube-system -l app.kubernetes.io/name=traefik --tail=20
```

The certificate is named `tabernetes-agent-tls-<staging|production>` and should show `READY: True`. Use the ssh-and-kubectl pattern above for anything else, or open a shell on the VPS first with `ssh $HOST` and then `sudo kubectl ...`.

### Going to production

Staging certificates are untrusted. Once staging works:

```sh
sed -i 's/^LETSENCRYPT_ENV=.*/LETSENCRYPT_ENV=production/' .env    # on macOS: sed -i '' ...
nix run github:osvaldotoja/tabernetes-infra#deploy-vps -- <ssh host> https://<your hostname>
```

The deploy is meant to be re-run. It creates a new `tabernetes-agent-tls-production` certificate and points the Ingress at it.

---

## Path B: create a Linode VPS first

```sh
# 1. Check that your Linode and Cloudflare credentials work
make check

# 2. Create the instance (cloud-init installs ufw, git, jq, ... and your SSH keys)
make vps
```

`make vps` (`bin/create-vps.sh`):

- creates the Linode from `templates/cloud-config.tpl.yaml`,
- generates a random root password and stores it as `LINODE_ROOT_PASSWORD` in `.envrc`,
- waits until the instance is running and SSH answers,
- writes `LINODE_ID` and `LINODE_IP` to `.envrc`.

Then:

```sh
make connect        # ssh to the VPS (uses LINODE_IP)
make status         # is the Linode / Lima VM there?
```

On the VPS, root login over SSH is disabled and two sudo users are created: your local `$USER` and `$VM_USER`. Both get the keys from `SSH_CONFIG`. SSH as one of those users, then continue with [Path A](#path-a-you-have-nix-and-a-vps):

```sh
nix run github:osvaldotoja/tabernetes-infra#deploy-vps -- "$LINODE_IP" "$PUBLIC_URL"
```

> `make deploy` does **not** do this. It runs the deploy inside the Lima VM (Path C). With Nix installed locally, run the `nix run` command above.

---

## Path C: no Nix locally? Use a local NixOS VM (Lima)

Use this on macOS, or on any machine without `nix` or without an x86_64 Linux system. The VM is a NixOS machine with Nix and flakes enabled. You run the deploy *inside* it.

```
 your laptop                         internet
┌──────────────────────────┐
│  make deploy             │
│    └─▶ Lima VM (NixOS)   │──SSH──▶  Linode VPS (Ubuntu)   ← deploy TARGET
│         nix run          │          k3s + Traefik + tabernetes
│         .#deploy-vps     │
└──────────────────────────┘
```

The scripts create the VM with `--vm-type=qemu --arch=x86_64`, which matches the flake's `x86_64-linux`. On an Apple Silicon Mac that means emulation, so expect it to be slow.

**The Lima VM needs the VPS to exist first.** `create-lima-vm.sh` reads `LINODE_IP` to set up SSH. Do [Path B](#path-b-create-a-linode-vps-first) (`make vps`) first. Then:

```sh
# 1. Create the NixOS VM (downloads the nixos-lima image: several minutes)
make limavm

# 2. Apply this repo's NixOS config to the VM (flakes, your user, SSH settings)
make nixos-rebuild

# 3. Deploy: inside the VM, runs
#    nix run github:osvaldotoja/tabernetes-infra#deploy-vps -- $LINODE_IP $PUBLIC_URL
make deploy
```

**For deployment only, the VM does not mount anything from your laptop** (`--mount-none`). `make deploy` pulls this repo from GitHub inside the VM. Your settings from `.env` (Cloudflare token and zone ID, Let's Encrypt email and environment, and the optional `SEEDS`, `MAX_NODES`, ...) are passed to the VM as environment variables, so the VM never needs to see your files.

What each step does:

- **`make limavm`** (`bin/create-lima-vm.sh`):
  - starts a NixOS VM named `$VM_NAME` from [`github:nixos-lima`](https://github.com/nixos-lima/nixos-lima) with 8 GiB RAM, or 16 GiB on a MacBook with more than 32 GB,
  - copies `~/.ssh/$GH_KEY_NAME` into the VM, so the VM can SSH to the VPS and GitHub,
  - seeds `known_hosts` and runs `nixos-generate-config`.
- **`make nixos-rebuild`** (`bin/nixos-rebuild.sh`): renders `templates/configuration.tpl.nix` with `envsubst`, writes it to `/etc/nixos/configuration.nix` in the VM, and runs `nixos-rebuild switch`. This enables `nix-command flakes`, creates `$VM_USER` with passwordless sudo, and turns off host-key prompts. That last part is for throwaway development VMs only.
- **`make deploy`** (`bin/nix-run-deploys-vps.sh github`): runs the deploy inside the VM.

To get a `GH_USER_KEYS_SHA` for `.env`, hash your public keys file (the sample value is a 52-character Nix base32 hash):

```sh
nix-prefetch-url https://github.com/<GH_USERNAME>.keys
```

### Local development: mounting the project directory

**You only need this when you are changing this repo and want to deploy your working copy.** If you just want to deploy, use the steps above and skip this section.

For local development, create the VM with `make limavm-dev` instead of `make limavm`. It runs `create-lima-vm.sh` with `LIMA_DEV_MOUNT=yes`, which passes `--mount-only <this directory>`. Only the project directory is mounted, read-only, and nothing else from your home directory is. In that VM, `make deploy-dev` runs `nix run .#deploy-vps` against your working copy, including your uncommitted edits and your `.env`.

```sh
make vps                # if you don't have a VPS yet
make limavm-dev         # same as `make limavm`, plus the project mount
make nixos-rebuild
# edit files on your laptop, then:
make deploy-dev
```

| | `make limavm` + `make deploy` | `make limavm-dev` + `make deploy-dev` |
|---|---|---|
| Use for | Deploying | Developing this repo |
| Host directory mounted in the VM | none | this project, read-only |
| Code that gets deployed | `github:osvaldotoja/tabernetes-infra` | your working copy |
| Settings come from | env vars forwarded by the script | `.env` in the mounted directory |

`make deploy-dev` checks first that the project directory is visible in the VM. If you created the VM with plain `make limavm` it stops with an error and tells you to recreate it:

```sh
make cleanup-limavm && make limavm-dev && make nixos-rebuild
```

(Lima fixes a VM's mounts when it is created. To change them, recreate the VM.)

You can also develop without Lima, using the dev shell, which provides `deploy-vps`, `kubectl`, `curl`, `iptables` and `jq`:

```sh
nix develop
deploy-vps <ssh host> https://<your hostname>
```

Before pushing, check that the flake evaluates and builds:

```sh
nix flake check
nix build .#bundle && ls result/deploy
```

### Notes

- **`say deployment complete`** at the end of `make deploy` runs only if a `say` command exists (macOS).
- **The VM gets a copy of your private SSH key** (`GH_KEY_NAME`). Treat the VM as sensitive and don't share its disk image.
- **Switching the Lima VM between deploy-only and development** means recreating it. See above.

---

## Make targets

`make help` lists them. Summary:

| Target | What it does |
|---|---|
| `check` | Verifies Linode and Cloudflare credentials |
| `vps` | Creates the Linode instance |
| `connect` | SSH to the VPS |
| `limavm` | Creates the NixOS Lima VM, nothing mounted (deploy only) |
| `limavm-dev` | Same, with this project directory mounted read-only (local development) |
| `nixos-rebuild` | Applies `templates/configuration.tpl.nix` to the VM |
| `deploy` | Inside the VM, runs the deploy from the GitHub flake |
| `deploy-dev` | Inside the VM, runs the deploy from your local checkout (needs `limavm-dev`) |
| `status` | Shows whether the Linode / Lima VM exist |
| `cleanup-dns` | Deletes the external-dns record (waits 60 s for propagation) |
| `cleanup-vps` | Deletes the Linode and removes its `LINODE_*` lines from `.envrc` |
| `cleanup-limavm` | Stops and deletes the Lima VM |

### Tear down

Do the DNS cleanup first. external-dns uses `policy: sync` and owns the record. If you delete the VPS first, the `A` record stays and points at an IP you no longer own.

```sh
make cleanup-dns
make cleanup-vps
make cleanup-limavm     # only if you used Lima
```

---

## Troubleshooting

| Symptom | Likely cause / fix |
|---|---|
| `unbound variable` when loading `.env` | Variable order in `.env` (see [Configuration](#configuration)) |
| `usage: deploy-vps <ssh host> <public address>` | You passed fewer than 2 arguments |
| rsync or `sudo` prompts for a password | The SSH user needs passwordless sudo |
| Browser warns about the certificate | You're on `LETSENCRYPT_ENV=staging` (expected) |
| Certificate never becomes `Ready` | Check the token's permissions (DNS Edit + Zone Read), the zone ID, and `kubectl describe certificate,order,challenge -A`. Let's Encrypt DNS-01 can take a few minutes. |
| Site unreachable on 80/443 | `ssh $HOST sudo systemctl restart k3s` (this repo's script also suggests it), then `sudo ufw status verbose` |
| No DNS record created | `ssh $HOST sudo kubectl logs -n external-dns deploy/external-dns`. Check the zone ID and token. |
| `make limavm` fails on `LINODE_IP` | Create the VPS first (`make vps`), or `export LINODE_IP=...` |
| Lima VM exists already | `make cleanup-limavm`, or choose another `VM_NAME` |
| `make deploy-dev`: project directory not visible in VM | The VM was created without the mount. Recreate it with `make limavm-dev` |

---

## Repository layout

```
flake.nix                    # wraps upstream tabernetes bundle + adds deploy/ ; exposes packages.x86_64-linux.deploy-vps (default), bundle, devShell
nix/deploy-vps.nix           # the `deploy-vps` command: sources .env, rsyncs bundle, runs deploy-vps.sh over SSH
deploy/
  deploy-vps.sh              # runs on the VPS: setup.sh (upstream) → extdns → ingress → ufw
  deploy-extdns.sh           # external-dns + Cloudflare A record
  deploy-ingress.sh          # cert-manager, ClusterIssuers, Traefik redirect, Service + Ingress
  ufw.sh                     # firewall rules
bin/
  create-vps.sh              # create the Linode (cloud-init)
  create-lima-vm.sh          # create the NixOS Lima VM
  nixos-rebuild.sh           # apply the NixOS config to the Lima VM
  nix-run-deploys-vps.sh     # run the deploy inside the Lima VM (`github` or `dev` mode)
templates/
  cloud-config.tpl.yaml      # cloud-init for the VPS (users, packages, ssh hardening)
  configuration.tpl.nix      # NixOS config for the Lima VM
Makefile                     # convenience wrappers
.env-sample, .envrc-sample   # configuration templates
```

Upstream's `setup.sh` is not in this repo. It comes from the tabernetes bundle that `flake.nix` pulls from `github:fzakaria/tabernetes/main`. To pin a different upstream version, edit the `tabernetes.url` input and run `nix flake update`.

## Security notes

- `.env` and `.envrc` hold your Cloudflare token and the Linode root password. Both are git-ignored. Never commit them.
- The Cloudflare token is copied onto the VPS as Kubernetes secrets (in the `external-dns` and `cert-manager` namespaces). Scope it to the single zone.
- The Lima VM config disables SSH host-key checking and turns the VM's firewall off. That is acceptable for a throwaway local VM, not for a server.
- Upstream's design: tab nodes are strangers' browsers. The VPS firewall is what keeps them away from the internet, the API server and the host. Don't loosen `deploy/ufw.sh` without reading [upstream's design doc](https://github.com/fzakaria/tabernetes/blob/main/docs/design.md).

## Credits & license

Built on [fzakaria/tabernetes](https://github.com/fzakaria/tabernetes) (MIT), [k3s](https://k3s.io), [Traefik](https://traefik.io), [cert-manager](https://cert-manager.io), [external-dns](https://github.com/kubernetes-sigs/external-dns) and [nixos-lima](https://github.com/nixos-lima/nixos-lima).

[MIT](LICENSE).
