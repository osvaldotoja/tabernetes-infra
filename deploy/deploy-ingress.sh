#!/bin/sh
# Apply tabernetes ingress resources with configurable domain.
#
# Usage:
#   deploy-ingress.sh [hostname] [letsencrypt_email] [letsencrypt_environment]
#
set -eu


TABERNETES_HOSTNAME=$1
LETSENCRYPT_EMAIL=$2
LE_ENV=$3

# https://github.com/cert-manager/cert-manager/releases
CERT_MANAGER_VERSION="v1.21.3" # Check for latest version if needed

echo "Applying ingress resources for hostname: $TABERNETES_HOSTNAME"
echo "Let's Encrypt environment: $LE_ENV"

# enable services if disabled
K3S_CONFIG=/etc/rancher/k3s/config.yaml
changed=no

if grep -q traefik "$K3S_CONFIG"; then
  sed -i '/traefik/d' "$K3S_CONFIG"
  grep -q servicelb "$K3S_CONFIG" && sed -i '/servicelb/d' "$K3S_CONFIG"
  changed=yes
fi

if [ "$changed" = yes ]; then
  systemctl restart k3s.service
fi

# The API server, before anything is asked of it.
until k3s kubectl get --raw /readyz >/dev/null 2>&1; do
  sleep 1
done


echo "2. Creating cert-manager HelmChart manifest..."
cat <<EOF > /var/lib/rancher/k3s/server/manifests/cert-manager.yaml
apiVersion: v1
kind: Namespace
metadata:
  name: cert-manager
---
apiVersion: helm.cattle.io/v1
kind: HelmChart
metadata:
  name: cert-manager
  namespace: kube-system
spec:
  repo: https://charts.jetstack.io
  chart: cert-manager
  version: v1.21.3 # ${CERT_MANAGER_VERSION}
  targetNamespace: cert-manager
  valuesContent: |-
    crds:
      enabled: true
EOF
chmod 600 /var/lib/rancher/k3s/server/manifests/cert-manager.yaml



cat <<EOF > /var/lib/rancher/k3s/server/manifests/traefik-config.yaml
apiVersion: helm.cattle.io/v1
kind: HelmChartConfig
metadata:
  name: traefik
  namespace: kube-system
spec:
  valuesContent: |-
    ports:
      web:
        http:
          redirections:
            entryPoint:
              to: websecure
              scheme: https
              permanent: true
EOF
chmod 600 /var/lib/rancher/k3s/server/manifests/traefik-config.yaml


echo "4. Waiting for K3s API and cert-manager CRDs to become ready..."
timeout 300s bash -c '
  until kubectl wait --for=condition=Complete --timeout=1s -n kube-system job/helm-install-cert-manager 2>/dev/null || \
        kubectl wait --for=condition=Failed --timeout=1s -n kube-system job/helm-install-cert-manager  2>/dev/null; do
    printf .
    sleep 3
  done
'
echo

# Wait for cert-manager webhook to be ready to accept ClusterIssuer resources
kubectl wait --for=condition=Available deployment/cert-manager-webhook -n cert-manager --timeout=180s


if [ "$(kubectl get job -n kube-system helm-install-cert-manager -o jsonpath='{.status.conditions[?(@.type=="Complete")].status}')" = "True" ]; then
  echo "Job succeeded"
else
  echo "Job failed or timed out"
  exit 1
fi

echo "5. Creating Cloudflare Token secret ..."
# Create Cloudflare API key secret for cert-manager
if [ -n "${CLOUDFLARE_API_TOKEN:-}" ]; then
  echo "Creating cloudflare-api-key secret in cert-manager namespace..."
  kubectl create secret generic cloudflare-api-token -n cert-manager \
    --from-literal=api-token="$CLOUDFLARE_API_TOKEN" \
    --dry-run=client -o yaml | kubectl apply -f -
  echo "Secret created."
else
  echo "WARNING: CLOUDFLARE_API_TOKEN not set, skipping secret creation."
fi

echo "6. Creating Let's Encrypt ClusterIssuer..."
cat <<EOF | kubectl apply -f -
apiVersion: cert-manager.io/v1
kind: ClusterIssuer
metadata:
  name: letsencrypt-staging
spec:
  acme:
    server: https://acme-staging-v02.api.letsencrypt.org/directory
    email: ${LETSENCRYPT_EMAIL}
    privateKeySecretRef:
      name: letsencrypt-staging-key
    solvers:
      - dns01:
          cloudflare:
            apiTokenSecretRef:
              name: cloudflare-api-token
              key: api-token
---
apiVersion: cert-manager.io/v1
kind: ClusterIssuer
metadata:
  name: letsencrypt-production
spec:
  acme:
    server: https://acme-v02.api.letsencrypt.org/directory
    email: ${LETSENCRYPT_EMAIL}
    privateKeySecretRef:
      name: letsencrypt-prod-key
    solvers:
      - dns01:
          cloudflare:
            apiTokenSecretRef:
              name: cloudflare-api-token
              key: api-token
EOF

# Create service and endslice
cat <<EOF | kubectl apply -f -
apiVersion: v1
kind: Service
metadata:
  name: tabernetes-agent
  namespace: default
spec:
  ports:
    - name: http
      protocol: TCP
      port: 8000
      targetPort: 8000
---
apiVersion: discovery.k8s.io/v1
kind: EndpointSlice
metadata:
  name: tabernetes-agent-host
  namespace: default
  labels:
    kubernetes.io/service-name: tabernetes-agent
addressType: IPv4
ports:
  - name: http
    protocol: TCP
    port: 8000
endpoints:
  - addresses:
      - 10.244.0.1   # Replace with your node's CNI/Flannel host IP reachable by Traefik
    conditions:
      ready: true
EOF


cat <<EOF | kubectl apply -f -
---
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: tabernetes-agent
  namespace: default
  annotations:
    cert-manager.io/cluster-issuer: letsencrypt-${LE_ENV}
spec:
  ingressClassName: traefik
  tls:
    - hosts:
        - ${TABERNETES_HOSTNAME}
      secretName: tabernetes-agent-tls-${LE_ENV}
  rules:
    - host: ${TABERNETES_HOSTNAME}
      http:
        paths:
          - path: /
            pathType: Prefix
            backend:
              service:
                name: tabernetes-agent
                port:
                  number: 8000

EOF

echo "Setup complete! It may take 1-2 minutes for Let's Encrypt to issue the certificate."

echo "Waiting for certificate/tabernetes-agent-tls-${LE_ENV} to become Ready..."
TIMEOUT=300
ELAPSED=0
until [ "$(kubectl get certificate tabernetes-agent-tls-${LE_ENV} -n default -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}' 2>/dev/null)" = "True" ]; do
  if [ "$ELAPSED" -ge "$TIMEOUT" ]; then
    echo "Timed out waiting for certificate/tabernetes-agent-tls-${LE_ENV}" >&2
    exit 1
  fi

  sleep 5
  ELAPSED=$((ELAPSED + 5))
done
echo "Certificate tabernetes-agent-tls-${LE_ENV} is Ready!"

echo "Restarting k3s service"
systemctl restart k3s.service

echo ""
echo "Ingress resources applied."
echo ""
echo "To switch to production:"
echo "Update .env with LETSENCRYPT_ENV=staging and execute a new deployment"
echo ""
echo "Troubleshooting:"
echo "  1. Verify certificate provisioning:"
echo "     kubectl get certificate -n tabernetes-agent-tls-${LE_ENV}"
echo "  2. If ports 80/443 are not responding:"
echo "  Restart k3s: systemctl restart k3s.service"
echo ""