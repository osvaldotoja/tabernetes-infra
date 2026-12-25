# `nix run .#deploy-vps -- <ssh host> <public address> [domain] [email]`:
# Copy the bundle to a machine and run the full VPS setup (setup.sh +
# deploy-vps.sh) via a single remote script (vps.sh).
#
# MAX_NODES, MAX_NODES_PER_ADDRESS, SEEDS, ZONE and DEMO in the
# environment are passed on to deploy/setup.sh.
#
# kubectl commands run via SSH on the remote host — no kubectl needed
# on the deploy machine.
{ pkgs, bundle }:
pkgs.writeShellApplication {
  name = "deploy-vps";
  runtimeInputs = [
    pkgs.openssh
    pkgs.rsync
    pkgs.curl
    pkgs.iptables
    pkgs.coreutils
    pkgs.bash
    pkgs.gnused
  ];
  text = ''
    set -euo pipefail

    # Source .env if available (nix run sandbox doesn't inherit user env vars)
    # shellcheck disable=SC1091
    if [ -f ".env" ]; then
      set -a
      source .env
      set +a
    fi

    if [ "$#" -lt 2 ]; then
      echo "usage: deploy-vps <ssh host> <public address>" >&2
      exit 2
    fi

    host=$1
    address=$2

    echo "=========================================="
    echo "Tabernetes VPS Deployment"
    echo "=========================================="
    echo "Host:        $host"
    echo "Public URL:  $address"
    echo "=========================================="

    # Step 1: Rsync bundle to tabox
    echo ""
    echo "[1/3] Rsyncing bundle to $host..."
    rsync --archive --checksum --delete --chmod=u+w --rsync-path="sudo rsync" \
      ${bundle}/ "$host":/opt/tabernetes/

    # Step 2: Run deploy-vps.sh on remote (handles setup.sh + deploy-*.sh)
    echo ""
    echo "[2/3] Running deploy-vps.sh on remote host..."

    # Pass settings from environment
    settings=()
    for name in CLOUDFLARE_API_TOKEN CLOUDFLARE_ZONE_ID DEMO LETSENCRYPT_EMAIL LETSENCRYPT_ENV MAX_NODES MAX_NODES_PER_ADDRESS SEEDS ZONE; do
      if [ -n "''${!name-}" ]; then
        settings+=("$name=''${!name}")
      fi
    done

    # shellcheck disable=SC2029
    ssh "$host" sudo "''${settings[@]}" /opt/tabernetes/deploy/deploy-vps.sh "$address"

    # Step 3: Summary
    echo ""
    echo "[3/3] Deployment Summary"
    echo "=========================================="
    echo ""
    # echo "Check certificate status:"
    # echo "  ssh $host sudo kubectl get certificate -n tabernetes-ingress"
    # echo ""
    # echo "Check ingress status:"
    # echo "  ssh $host sudo kubectl get ingress -n default"
    # echo ""
    # echo "View Traefik logs:"
    # echo "  ssh $host sudo kubectl logs -n kube-system -l app.kubernetes.io/name=traefik"
    # echo ""
    echo "Access your site:"
    echo "  open $address"
    echo ""
    # echo "To switch to production:"
    # echo "  update .env file with LETSENCRYPT_ENV=production"
    # echo "  then execute deployment"
    echo "=========================================="
  '';
}
