#!/usr/bin/env bash

# VPS: linode instance 
# linode-cli linodes types
# • g6-standard-1 (Linode 2GB): 1 vCPU, 2 GB RAM, 50 GB storage
# • g6-standard-2 (Linode 4GB): 2 vCPUs, 4 GB RAM, 80 GB storage
# • g6-standard-4 (Linode 8GB): 4 vCPUs, 8 GB RAM, 160 GB storage
# • g6-standard-6 (Linode 16GB): 16 GB RAM
# • g6-standard-8 (Linode 32GB): 32 GB RAM
LINODE_TYPE=${LINODE_TYPE:-g6-standard-2}
LINODE_IMAGE=${LINODE_IMAGE:-linode/ubuntu24.04}
LINODE_NAME=${LINODE_NAME:-tabernetes}
LINODE_REGION=${LINODE_REGION:-us-east}

# check requirements (TODO: make it a function)
which linode-cli >/dev/null || { printf "WARNING: Mising command\nbrew install linode-cli\n" ; exit 1 ; }
which envsubst >/dev/null || { printf "WARNING: Mising command\nbrew install gettext\n" ; exit 1 ; }

# check if vps exists
if linode-cli --suppress-warnings linodes list | grep -q ${LINODE_NAME} >/dev/null; then
  echo
  echo "ERROR: VPS exists. Exiting script ..."
  echo
  exit 1
fi

if grep -q LINODE_ROOT_PASSWORD .envrc; then
  echo "LINODE_ROOT_PASSWORD already setup"
else
  echo "setup LINODE_ROOT_PASSWORD"
  LINODE_ROOT_PASSWORD="$(openssl rand -base64 24)"
  export LINODE_ROOT_PASSWORD
  echo "export LINODE_ROOT_PASSWORD=${LINODE_ROOT_PASSWORD}" >> .envrc
  direnv allow
fi

# cloudconfigvar="$(cat cloud-config.yaml | base64 -w 0)"
user_data_var="$(envsubst '${LINODE_NAME} ${USER} ${VM_USER} $SSH_CONFIG' < ./templates/cloud-config.tpl.yaml| base64 -w 0)"

linode-cli --suppress-warnings linodes create \
  --label "${LINODE_NAME}" \
  --region "${LINODE_REGION}" \
  --type "${LINODE_TYPE}" \
  --image "${LINODE_IMAGE}"  \
  --root_pass "${LINODE_ROOT_PASSWORD}" \
  --metadata.user_data "$user_data_var" \
  --no-defaults


printf "Waiting for instance to be ready ..." ; until  linode-cli --suppress-warnings linodes list | grep ${LINODE_NAME}  | grep -q "running"   ; do printf "."; sleep 2; done ; echo
LINODE_ID=$(linode-cli --suppress-warnings --text linodes list | grep ${LINODE_NAME} | awk '{print $1}')
sleep 2
LINODE_IP=$(linode-cli --suppress-warnings --text linodes ips-list  "$LINODE_ID"  | grep "$LINODE_ID" | grep ipv4 | awk '{print $1}')

echo "export LINODE_ID=${LINODE_ID}" >> .envrc
echo "export LINODE_IP=${LINODE_IP}" >> .envrc
direnv allow

printf "waiting for ssh to be up ..."
# ssh -o ConnectTimeout=30 -o UserKnownHostsFile=/tmp/known_hosts -o StrictHostKeyChecking=no "$LINODE_IP" uptime
until timeout 10 ssh -o BatchMode=yes -o UserKnownHostsFile=/tmp/known_hosts -o ConnectTimeout=2 -o StrictHostKeyChecking=accept-new "${LINODE_IP}" "true" 2>/dev/null; do
  printf "."
  sleep 2
done
echo "SSH is ready!"
