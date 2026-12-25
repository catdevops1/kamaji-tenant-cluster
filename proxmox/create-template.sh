#!/bin/bash
# Builds an Ubuntu 24.04 VM template from the official cloud image.
# Run it once, on the Proxmox host.
#
#   ./create-template.sh [vm-id]
set -euo pipefail

ID="${1:-9000}"
STORAGE="${STORAGE:-local-lvm}"
BRIDGE="${BRIDGE:-vmbr0}"
URL="https://cloud-images.ubuntu.com/noble/current"
IMG="noble-server-cloudimg-amd64.img"

cd /var/lib/vz/template/iso
wget -N "$URL/$IMG"
wget -qO- "$URL/SHA256SUMS" | grep "$IMG\$" | sha256sum -c

qm create "$ID" --name ubuntu-2404 --memory 4096 --cores 2 --cpu host --ostype l26 \
  --net0 "virtio,bridge=$BRIDGE" --scsihw virtio-scsi-single --serial0 socket --vga serial0
qm set "$ID" --scsi0 "$STORAGE:0,import-from=$PWD/$IMG,discard=on"
qm set "$ID" --ide2 "$STORAGE:cloudinit" --boot order=scsi0
qm template "$ID"
