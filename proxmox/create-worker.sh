#!/bin/bash
# Clones the template into a worker VM and starts it.
# Run it on the Proxmox host.
#
#   ./create-worker.sh <vm-id> <name> <ip/prefix> <gateway>
#   ./create-worker.sh 107 tenant-drone1 192.168.4.107/22 192.168.4.1
set -euo pipefail

[ $# -eq 4 ] || { echo "Usage: $0 <vm-id> <name> <ip/prefix> <gateway>" >&2; exit 1; }
ID="$1" NAME="$2" IP="$3" GW="$4"

TEMPLATE="${TEMPLATE:-9000}"
VM_USER="${VM_USER:-cat}"
MEMORY="${MEMORY:-5120}"
DISK="${DISK:-40G}"
# Public keys that may log in. Check what is in this file before you use it.
SSH_KEYS="${SSH_KEYS:-/root/.ssh/authorized_keys}"

qm clone "$TEMPLATE" "$ID" --name "$NAME" --full
qm set "$ID" --memory "$MEMORY" --ciuser "$VM_USER" --sshkeys "$SSH_KEYS" \
  --ipconfig0 "ip=$IP,gw=$GW" --nameserver "$GW"
qm disk resize "$ID" scsi0 "$DISK"
qm start "$ID"
