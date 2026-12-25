#!/bin/sh
# Apply tabernetes external-dns resources with configurable hostname.
#
# Usage:
#   deploy-extdns.sh [hostname] [domain]
#
# Examples:
#   deploy-extdns.sh wwww.tabernet.es tabernet.es  # Explicit hostname
set -eu

TABERNETES_HOSTNAME=$1
DOMAIN=$2
PUBLIC_IP=$(curl -s4 ifconfig.me)

echo "Applying external-dns resources for hostname: $TABERNETES_HOSTNAME"

# provisioning namespace in advance and create token next
# Apply namespace
kubectl get ns external-dns || cat <<EOF  | kubectl apply -f -
apiVersion: v1
kind: Namespace
metadata:
  name: external-dns
  labels:
    app.kubernetes.io/part-of: tabernetes  
EOF

# Create Cloudflare API key secret for external-dns
if [ -n "${CLOUDFLARE_API_TOKEN:-}" ]; then
  echo "Creating cloudflare-api-key secret in external-dns namespace..."
  kubectl create secret generic cloudflare-api-key -n external-dns \
    --from-literal=apiKey="$CLOUDFLARE_API_TOKEN" \
    --dry-run=client -o yaml | kubectl apply -f -
  echo "Secret created."
else
  echo "WARNING: CLOUDFLARE_API_TOKEN not set, skipping secret creation."
fi

cat <<EOF > /var/lib/rancher/k3s/server/manifests/external-dns.yaml
---
apiVersion: helm.cattle.io/v1
kind: HelmChart
metadata:
  name: external-dns
  namespace: kube-system
spec:
  repo: https://kubernetes-sigs.github.io/external-dns/
  chart: external-dns
  targetNamespace: external-dns
  valuesContent: |-
    replicas: 1
    sources:
      - crd
    provider:
      name: cloudflare
    env:
      - name: CF_API_TOKEN
        valueFrom:
          secretKeyRef:
            name: cloudflare-api-key
            key: apiKey
    domainFilters:
      - ${DOMAIN}
    policy: sync
    txtOwnerId: k3s-cluster
    logLevel: debug
    extraArgs:
      - --zone-id-filter=${CLOUDFLARE_ZONE_ID} # (optional) limit to a specific zone.
      - --cloudflare-record-comment="provisioned by external-dns" # (optional) configure comments for provisioned records; <=100 chars for free zones; <=500 chars for paid zones
      - --txt-prefix=extdns-%{record_type}.
EOF

timeout 300s bash -c '
  until kubectl wait --for=condition=Complete --timeout=1s -n kube-system job/helm-install-external-dns 2>/dev/null || \
        kubectl wait --for=condition=Failed --timeout=1s -n kube-system job/helm-install-external-dns 2>/dev/null; do
    sleep 2
  done
'

if [ "$(kubectl get job -n kube-system helm-install-external-dns -o jsonpath='{.status.conditions[?(@.type=="Complete")].status}')" = "True" ]; then
  echo "Job succeeded"
else
  echo "Job failed or timed out"
  exit 1
fi

echo "Creating DNS record."
cat <<EOF  | kubectl apply -f -
---
apiVersion: externaldns.k8s.io/v1alpha1
kind: DNSEndpoint
metadata:
  name: tabernetesdnsrecord
  namespace: external-dns
spec:
  endpoints:
  - dnsName: ${TABERNETES_HOSTNAME}
    recordType: A
    targets:
    - ${PUBLIC_IP}
    providerSpecific:
    - name: cloudflare/proxied
      value: "false"
EOF
echo "Applying DNS A Record for hostname: $TABERNETES_HOSTNAME pointing to $PUBLIC_IP"

echo ""
echo "External-DNS resources applied."
echo ""
echo "Next steps:"
echo "  1. Check logs to verify DNS record provisioning:"
echo "     kubectl logs -n external-dns deploy/external-dns --tail=5 -f"
echo ""
