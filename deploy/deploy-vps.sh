#!/bin/bash
# Single entry point: runs setup.sh then custom deploy-*.sh scripts
#
# Usage:
#  deploy-vps.sh <public address>
#
# Examples:
#  deploy-vps.sh https://my-tabernetes.com
#
# Environment variables (passed from deploy-vps):
#   MAX_NODES, MAX_NODES_PER_ADDRESS, SEEDS, ZONE, DEMO
#   LETSENCRYPT_ENV CLOUDFLARE_API_TOKEN CLOUDFLARE_ZONE_ID
#
# This script is executed on the remote host (tabox) via SSH.
set -euo pipefail

# url == public address
PUBLIC_URL=$1
TABERNETES_HOSTNAME=$(echo $PUBLIC_URL | awk -F[/:] '{print $4}')
LETSENCRYPT_ENV=${LETSENCRYPT_ENV:-staging}
BUNDLE=/opt/tabernetes

dots="${TABERNETES_HOSTNAME//[^.]}"  # count dots
if [[ ${#dots} -le 1 ]]; then
    DOMAIN="$TABERNETES_HOSTNAME"
else
    DOMAIN=$(echo "$TABERNETES_HOSTNAME" | awk -F. '{print $(NF-1)"."$NF}')
fi
EMAIL="admin@${DOMAIN}"
LETSENCRYPT_EMAIL=${LETSENCRYPT_EMAIL:-$EMAIL}


MAX_NODES="${MAX_NODES:-1000}"
MAX_NODES_PER_ADDRESS="${MAX_NODES_PER_ADDRESS:-4}"
# SEEDS="${SEEDS:-0}"
# deploying at least 2 headless nodes
SEEDS="${SEEDS:-2}"
ZONE="${ZONE:-America/Los_Angeles}"
DEMO="${DEMO:-yes}"
CLOUDFLARE_API_TOKEN="${CLOUDFLARE_API_TOKEN:-cfut_0000000000000000000000000000000000000000000000}"
CLOUDFLARE_ZONE_ID=${CLOUDFLARE_ZONE_ID:-00000000000000000000000000000000}

echo "=========================================="
echo "Tabernetes VPS Setup"
echo "=========================================="
echo "Public URL: $PUBLIC_URL"
echo "Domain:     $DOMAIN"
echo "Email:      $LETSENCRYPT_EMAIL"
echo "LetsEncrypt Environment: $LETSENCRYPT_ENV"
echo "CLOUDFLARE_ZONE_ID:      $CLOUDFLARE_ZONE_ID"
echo "=========================================="

# Step 1: Run setup.sh (k3s, agent, seeds, firewall)
echo ""

# Pass settings through environment
export MAX_NODES MAX_NODES_PER_ADDRESS SEEDS ZONE DEMO LETSENCRYPT_ENV CLOUDFLARE_API_TOKEN CLOUDFLARE_ZONE_ID

echo "[1/4] Running setup.sh..."
"$BUNDLE/deploy/setup.sh" "$PUBLIC_URL"

echo "[2/4] Running deploy-extdns.sh..."
"$BUNDLE/deploy/deploy-extdns.sh" "$TABERNETES_HOSTNAME" "$DOMAIN"

echo "[3/4] Running deploy-ingress.sh..."
"$BUNDLE/deploy/deploy-ingress.sh" "$TABERNETES_HOSTNAME" "$LETSENCRYPT_EMAIL" "$LETSENCRYPT_ENV"

echo "[4/4] Running ufw.sh..."
"$BUNDLE/deploy/ufw.sh"

echo ""
echo "=========================================="
echo "VPS setup complete!"
echo "=========================================="

