#!/usr/bin/env bash

# Run the deploy INSIDE the Lima VM. The VM is the deploy host; the Linode VPS
# is the target.
#
# Usage:
#   nix-run-deploys-vps.sh          # deploy from the GitHub flake (no mount needed)
#   nix-run-deploys-vps.sh dev      # deploy from the local checkout (needs a VM
#                                   # created with `make limavm-dev`)

# leaving -e out to allow the completion message to be heard :P
set -uo pipefail

MODE=${1:-github}
VM_NAME=${VM_NAME:-deploy-vm}
LINODE_IP=${LINODE_IP:-127.0.0.1}
PUBLIC_URL=${PUBLIC_URL:-http://localhost}
FLAKE_REF="github:osvaldotoja/tabernetes-infra"

# Variables forwarded to the deploy (same list nix/deploy-vps.nix reads).
FORWARD="CLOUDFLARE_API_TOKEN CLOUDFLARE_ZONE_ID DEMO LETSENCRYPT_EMAIL LETSENCRYPT_ENV MAX_NODES MAX_NODES_PER_ADDRESS SEEDS ZONE"
env_args=""
for name in $FORWARD; do
  if [ -n "${!name-}" ]; then
    env_args+=" $(printf '%q=%q' "$name" "${!name}")"
  fi
done

case "$MODE" in
  dev)
    # Local development: the VM must see this directory (and its .env).
    if ! limactl shell "$VM_NAME" test -f "$PWD/flake.nix" 2>/dev/null; then
      echo "ERROR: '$PWD' is not visible inside VM '$VM_NAME'." >&2
      echo "Recreate the VM with the project mounted:" >&2
      echo "  make cleanup-limavm && make limavm-dev && make nixos-rebuild" >&2
      exit 1
    fi
    cmd="nix run .#deploy-vps -- $LINODE_IP $PUBLIC_URL"
    ;;
  github)
    # Deploy-only: nothing is mounted, so settings are passed as environment.
    cmd="nix run $FLAKE_REF#deploy-vps -- $LINODE_IP $PUBLIC_URL"
    ;;
  *)
    echo "usage: $0 [github|dev]" >&2
    exit 2
    ;;
esac

time limactl shell "$VM_NAME" sh -c "env$env_args $cmd"
status=$?

# macOS only
command -v say >/dev/null 2>&1 && say deployment complete
exit $status
