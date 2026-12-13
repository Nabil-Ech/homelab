#!/usr/bin/env bash
# Proof of Stage 0. Usage: ./test.sh acme0a | acme0b
# Every run is also saved in results/<lab>_<date>.log (commit the PASS one as proof).
cd "$(dirname "$0")"                       # run from anywhere: always write into stage0/results
lab=${1:-acme0a}; pc=clab-$lab-pc1; srv=clab-$lab-srv1; ok=0; ko=0
mkdir -p results; out=results/${lab}_$(date +%F_%H%M%S).log

check() { # $1 = description, $2 = expected (pass|block), rest = command
  local d=$1 exp=$2; shift 2
  if "$@" >/dev/null 2>&1; then got=pass; else got=block; fi
  if [ "$got" = "$exp" ]; then echo "PASS  $d ($got)"; ok=$((ok+1)); else echo "FAIL  $d (expected $exp, got $got)"; ko=$((ko+1)); fi
}

run() {
  echo "# lab=$lab  date=$(date -Is)  host=$(hostname)  git=$(git rev-parse --short HEAD 2>/dev/null)"
  check "pc1 -> gateway ping"      pass docker exec $pc ping -c2 -W2 10.0.10.1
  check "pc1 -> srv1 ping"         pass docker exec $pc ping -c2 -W2 10.0.20.10
  check "pc1 -> srv1 HTTP"         pass docker exec $pc wget -qO- -T3 http://10.0.20.10
  if [ "$lab" = "acme0b" ]; then
    # the FortiGate only has a USERS->SERVERS policy: the reverse must be blocked
    check "srv1 -> pc1 ping (no policy)" block docker exec $srv ping -c2 -W2 10.0.10.10
  fi
  echo "---- $ok passed, $ko failed"
  echo "# evidence: routing table of each node"
  for n in $(docker ps --format '{{.Names}}' | grep "^clab-$lab-"); do
    if [ "$lab" = "acme0b" ] && [ "$n" = "clab-$lab-fw" ]; then
      # FortiGate: the container's Linux routes mean nothing, ask FortiOS itself
      echo "## $n (FortiOS)"; ssh -o BatchMode=yes -o ConnectTimeout=5 -o LogLevel=ERROR $n "get router info routing-table all" 2>&1 | grep -E "^[CSO*]|via|connected"
    else
      echo "## $n"; docker exec $n ip route 2>&1
    fi
  done
  [ $ko -eq 0 ]
}

run 2>&1 | tee "$out"                      # tee = show on screen AND write to the file
status=${PIPESTATUS[0]}                    # exit code of run (not of tee)
echo "saved: stage0/$out"
exit $status
