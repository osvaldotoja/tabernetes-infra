#!/bin/sh

# installed via cloud-init:
# sudo apt update && sudo apt install -y ufw

ufw default deny incoming
ufw default allow outgoing
# for coredns
ufw default allow routed

# Allow essential public services (SSH, HTTP/HTTPS):
ufw allow 22/tcp
ufw allow 80/tcp
ufw allow 443/tcp

# k8s API access from home
# ufw allow from <my-home-ip> to any port 6443 proto tcp

# https://www.ssdnodes.com/learn/harden-a-single-node-k3s-cluster
# Allow K3s internal pod and service networks:
# 10.42.0.0/16 is the default pod network
ufw allow from 10.42.0.0/16 to any
# 10.43.0.0/16 is the default service network
ufw allow from 10.43.0.0/16 to any
# cluster cidr
ufw allow from 10.244.0.0/16 to any
# service and cluster-dns cidr
ufw allow from 10.96.0.0/16 to any


# Enable the firewall and verify:
ufw --force enable
ufw status verbose