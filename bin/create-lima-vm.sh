#!/usr/bin/env bash

set -euo pipefail

VM_NAME=${VM_NAME:-nixos}
VM_USER=${VM_USER:-$USER}
GH_KEY_NAME=${GH_KEY_NAME:-id_ed25519}
INSTANCE_NAME=${INSTANCE_NAME:-tabernetes}
VM_MEMORY=8
LIMAVM_ARGS=${LIMAVM_ARGS:-}
LINODE_NAME=${LINODE_NAME:-tabernetes}

# Project directory mount:
#   - default (deploy-only VM): nothing from the host is mounted (--mount-none).
#   - LIMA_DEV_MOUNT=yes (local development, `make limavm-dev`): mount ONLY this
#     project directory, read-only, so the VM runs `nix run .#deploy-vps` against
#     your working copy.
if [[ "${LIMA_DEV_MOUNT:-no}" == "yes" ]]; then
  MOUNT_ARGS=(--mount-only "$PWD")
else
  MOUNT_ARGS=(--mount-none)
fi

echo "inside create-lima-vm.sh with LINODE_IP: ${LINODE_IP:?LINODE_IP is not set - run make vps first}"
echo "Project mount: ${MOUNT_ARGS[*]}"

# when using a macbook pro with more than 32GB of RAM, create the vm with 16GB
if [[ "$(uname)" == "Darwin" ]] && [[ "$(system_profiler SPHardwareDataType | awk -F': ' '/Model Name/ {print $2}')" == MacBook* ]] && (( $(sysctl -n hw.memsize) > 34359738368 )); then
  VM_MEMORY=16
fi

if ! limactl list --quiet | grep -Fxq "$VM_NAME"; then
  echo "Creating Lima VM: $VM_NAME..."
  [[ "$(uname)" == "Darwin" ]] && [[ "$(sysctl -n hw.model)" == MacBook* ]] && (( $(sysctl -n hw.memsize) > 34359738368 )) && VM_MEMORY=16
  time limactl start "${MOUNT_ARGS[@]}" --tty=false --disk=20 $LIMAVM_ARGS --memory=$VM_MEMORY --vm-type=qemu --arch=x86_64  --name=$VM_NAME --set='.user.name="'$VM_USER'"' github:nixos-lima
  # tail -f $HOME/.lima/${VM_NAME}/serial*.log
else
  echo "Lima VM '$VM_NAME' already exists."
  echo "Cleanup instructions:"
  echo "limactl stop -f $VM_NAME ; limactl delete $VM_NAME"
  exit 1
fi

echo "Wait for vm to be running"
until [ "$(limactl list --log-level=error "$VM_NAME" --format '{{.Status}}')" = "Running" ]; do
  sleep 2
  printf .
done
echo
until limactl shell "$VM_NAME" true >/dev/null 2>&1; do
  sleep 1
done
echo "$VM_NAME is ready!"

# this part requires linode instance up and running

echo "Setup ssh"
limavm_homedir=$(limactl shell $VM_NAME pwd)
limactl copy $HOME/.ssh/${GH_KEY_NAME} $VM_NAME:$limavm_homedir/.ssh/id_ed25519

# known_hosts
ssh-keyscan github.com |  limactl shell $VM_NAME sh -c ' cat > ~/.ssh/known_hosts && chmod 600 ~/.ssh/known_hosts'
ssh-keyscan "$LINODE_IP" 2>/dev/null | awk -v host="$LINODE_NAME" -v ip="$LINODE_IP" '{$1=host","ip; print}' |  limactl shell $VM_NAME sh -c 'cat >> ~/.ssh/known_hosts && chmod 600 ~/.ssh/known_hosts'

if [[ "$TERM_PROGRAM" == "ghostty" ]]; then
    # export TERM=xterm-256color
    infocmp -x xterm-ghostty | limactl shell $VM_NAME tic -x -
fi

echo "Generate first time config ..."
limactl shell $VM_NAME sudo nixos-generate-config
# read -n 1 -s -r -p "Press any key to continue..."
echo "DONE"