#!/usr/bin/env bash

set -euo pipefail

VM_NAME=${VM_NAME:-nixos}
GH_KEY_NAME=${GH_KEY_NAME:-id_ed25519}
INSTANCE_NAME=${INSTANCE_NAME:-tabernetes}



echo "Updating configuration.nix ..."
envsubst < templates/configuration.tpl.nix| limactl shell $VM_NAME sudo tee /etc/nixos/configuration.nix > /dev/null
echo

echo "Executing sudo nixos-rebuild switch ..."
time limactl shell $VM_NAME sh -c 'sudo nixos-rebuild switch --install-bootloader -I nixos-config=/etc/nixos/configuration.nix'
echo

# limactl shell $VM_NAME sh -c 'getent passwd "'$VM_USER'" | cut -d: -f6'
# /home/deploy.guest

# workaround for having duplicate home directories for same user
if limactl shell $VM_NAME sh -c '[ ! -f /home/'$VM_USER'/.ssh/known_hosts ]'; then
    limavm_homedir=$(limactl shell $VM_NAME sh -c 'echo $HOME')
    limactl shell $VM_NAME sudo cp -r $limavm_homedir/.ssh /home/$VM_USER/
    # fix ownership
    limactl shell $VM_NAME sudo chown -R $VM_USER:users /home/$VM_USER/
    # verify both features are active
    limactl shell $VM_NAME nix config show experimental-features
fi

# read -n 1 -s -r -p "Press any key to continue..."
echo "DONE"
