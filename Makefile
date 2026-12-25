SHELL := /bin/bash
.ONESHELL:

all: help

define with_direnv
	direnv allow >/dev/null 2>&1
	eval "$$(direnv export bash)"
endef

check: ## 00. requisites
	@printf "Checking linode auth ... "
	@linode-cli  --suppress-warnings account view >/dev/null && echo "OK" || echo "Failed"
	@printf "Checking cloudflare auth ... "
	@curl --silent -X GET "https://api.cloudflare.com/client/v4/user/tokens/verify" -H "Authorization: Bearer ${CLOUDFLARE_API_TOKEN}"  --fail-with-body >/dev/null && echo "OK" || echo "Failed"
	@echo "Auth OK"

vps: ## 01. create linode instance
	./bin/create-vps.sh

connect-vps: ## ssh to vps
	ssh -o UserKnownHostsFile=/tmp/known_hosts -o StrictHostKeyChecking=no "${LINODE_IP}"

limavm: ## 03. create lima vm (deploy only, nothing mounted)
	$(call with_direnv)
	./bin/create-lima-vm.sh

limavm-dev: ## 03. create lima vm with this project dir mounted (local development)
	$(call with_direnv)
	LIMA_DEV_MOUNT=yes ./bin/create-lima-vm.sh

nixos-rebuild: ## 04. apply limavm nixos config
	./bin/nixos-rebuild.sh
.PHONY: deploy deploy-dev
deploy: ## deploy from the GitHub flake, run inside the lima vm
	$(call with_direnv)
	./bin/nix-run-deploys-vps.sh github

deploy-dev: ## deploy from the local checkout (needs `make limavm-dev`)
	$(call with_direnv)
	./bin/nix-run-deploys-vps.sh dev

connect-limavm: ## open shell in lima vm
	@limactl shell $${VM_NAME:-deploy-vm}


cleanup-limavm: ## delete lima vm
	limactl stop -f $${VM_NAME:-deploy-vm} ; limactl delete $${VM_NAME:-deploy-vm}

cleanup-dns: ## cleanup dns
	/usr/bin/ssh -t -o UserKnownHostsFile=/tmp/known_hosts -o StrictHostKeyChecking=no "${LINODE_IP}" 'sudo kubectl delete -n external-dns dnsendpoints tabernetesdnsrecord'
	echo "wait for record deletion to be triggered ... 1 min ..."
	sleep 60

cleanup-vps: ## cleanup linode and config files
	linode-cli  --suppress-warnings linodes delete "${LINODE_ID}"
	rm -fr /tmp/known_hosts
	sed -i.bak '/LINODE_/d' .envrc && rm -f .envrc.bak
	direnv allow
# 	rm -f .envrc.bck

status: ## list linode instances
	@linode-cli --suppress-warnings linodes list --text  | grep -q  ${LINODE_NAME} && echo "Linode instance is available" || echo "Linode instance does not exists"
	@# Setting --log-level flag to error hides INFO and WARN messages while still showing critical failures.
	@limactl list --log-level=error | grep -q  ${VM_NAME} && echo "Limavm is available" || echo "Limavm does not exists"

# 	linode-cli linodes list | grep ${LINODE_ID}
# 	limactl list ${VM_NAME}

.PHONY: help
help:
	@#grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) | sort | awk 'BEGIN {FS = ":.*?## "}; {printf "\033[36m%-30s\033[0m %s\n", $$1, $$2}'
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "\033[36m%-30s\033[0m %s\n", $$1, $$2}'


