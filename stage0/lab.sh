#!/usr/bin/env bash
# Stage 0b driver: licensed FortiGate + config as code.
#
#   ./lab.sh up      fresh licensed disk -> deploy -> push configs/fw1.conf -> ready  (~1 min)
#   ./lab.sh push    re-push configs/fw1.conf to the running FortiGate               (seconds)
#   ./lab.sh test    run ./test.sh acme0b
#   ./lab.sh status  nodes + FortiGate licence
#   ./lab.sh down    destroy the lab (the baseline disk is never touched)
#
# Source of truth = configs/fw1.conf (in Git). Licence = backup/fw1-BASELINE-licensed.qcow2 (never modified).
set -euo pipefail
cd "$(dirname "$0")"

TOPO=0b-linux-fw1.clab.yml
LAB=acme0b
FW=clab-$LAB-fw                               # SSH user/host options come from Containerlab's ssh config
BASELINE=backup/fw1-BASELINE-licensed.qcow2   # licence + mgmt + your SSH key, no lab config
DISK=fw-disk/fw1.qcow2                        # working copy, bind-mounted as the VM disk
CONF=configs/fw1.conf
SSH="ssh -o BatchMode=yes -o ConnectTimeout=5 -o LogLevel=ERROR" # key only, no password prompt, no banner noise

wait_fw() { # booted = vrnetlab's launcher finished its bootstrap (container "healthy") + valid licence
  echo -n "waiting for the FortiGate to boot "
  for _ in $(seq 1 90); do
    if [ "$(docker inspect -f '{{.State.Health.Status}}' "$FW" 2>/dev/null)" = healthy ] \
       && $SSH "$FW" "get system status" 2>/dev/null | grep -q "License Status: Valid"; then
      echo " ready"; return 0
    fi
    echo -n "."; sleep 5
  done
  echo " TIMEOUT (look at: docker logs $FW)"; return 1
}

push() { # FortiOS reads the file as if typed on its CLI; it prints errors but doesn't fail the session
  echo "pushing $CONF -> $FW"
  out=$($SSH "$FW" < "$CONF" 2>&1) || true
  if grep -qiE "command fail|parse error|unknown action|entry not found|node_check_object fail" <<<"$out"; then
    grep -iE -B4 "command fail|parse error|unknown action|entry not found|node_check_object fail" <<<"$out"
    echo "PUSH FAILED: fix $CONF and run ./lab.sh push"; return 1
  fi
  echo "push ok"
}

case "${1:-}" in
  up)
    [ -f "$BASELINE" ] || { echo "missing $BASELINE"; exit 1; }
    containerlab destroy -t "$TOPO" --cleanup >/dev/null 2>&1 || true   # never copy a disk under a running VM
    mkdir -p fw-disk && cp "$BASELINE" "$DISK"                          # licence back, yesterday's config gone
    containerlab deploy -t "$TOPO"
    wait_fw
    push
    # FortiOS keeps initialising for a while after SSH answers: wait until it answers on port2
    echo -n "waiting for the data plane "
    for _ in $(seq 1 45); do
      docker exec "clab-$LAB-pc1" ping -c1 -W1 10.0.10.1 >/dev/null 2>&1 && { echo " ready"; break; }
      echo -n "."; sleep 2
    done
    echo "lab ready. Test it yourself, or run: ./lab.sh test"
    ;;
  push)   push ;;
  test)   ./test.sh "$LAB" ;;
  status) containerlab inspect -t "$TOPO"; $SSH "$FW" "get system status" | grep -E "Serial|License Status" ;;
  down)   containerlab destroy -t "$TOPO" --cleanup ;;
  *)      sed -n '2,9p' "$0"; exit 1 ;;
esac
