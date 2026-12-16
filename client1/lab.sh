#!/usr/bin/env bash
# Client 1 lab: the firewall gets its previous config back on every deploy.
#   ./lab.sh up      deploy (clean disk -> reuse it; killed disk -> fresh disk + configs/fw.xml)
#   ./lab.sh save    export the running firewall config to configs/fw.xml
#   ./lab.sh down    save + clean firewall power-off + destroy
#   ./lab.sh status
# Never run "containerlab destroy" by hand: it kills the VM and corrupts its disk.
set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")"

TOPO=${TOPO:-contlab.clab.yml}
LAB=$(awk '/^name:/{print $2; exit}' "$TOPO")
FWNODE=$(awk '/^    [^ #][^:]*:[[:space:]]*$/{n=$1; sub(":","",n)} /image:[[:space:]]*vrnetlab\/opnsense/{print n; exit}' "$TOPO")
[ -n "$FWNODE" ] || { echo "[lab] ERROR: no vrnetlab/opnsense node in $TOPO" >&2; exit 1; }
FW=clab-$LAB-$FWNODE
DISK=fw-disk/fw.qcow2
CLEAN=fw-disk/.clean          # exists only after a clean power-off
XML=configs/fw.xml
export FW_PASS=${FW_PASS:-opnsense}   # lab default; run FW_PASS=... ./lab.sh if you changed it

say() { echo "[lab] $*"; }
die() { echo "[lab] ERROR: $*" >&2; exit 1; }
exists()  { docker inspect "$FW" >/dev/null 2>&1; }
running() { [ "$(docker inspect -f '{{.State.Running}}' "$FW" 2>/dev/null)" = true ]; }

# ssh to the firewall, password supplied through a small askpass helper
ASKPASS=$(mktemp); trap 'rm -f "$ASKPASS"' EXIT
printf '#!/bin/sh\necho "$FW_PASS"\n' > "$ASKPASS"; chmod 700 "$ASKPASS"
fwssh() {
    local ip; ip=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "$FW")
    SSH_ASKPASS=$ASKPASS SSH_ASKPASS_REQUIRE=force ssh -o StrictHostKeyChecking=no \
        -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o ConnectTimeout=8 \
        -o NumberOfPasswordPrompts=1 "root@$ip" "$@"
}

wait_healthy() {
    say "waiting for the firewall (~30 s, or ~2 min on a fresh disk)"
    for _ in $(seq 60); do
        [ "$(docker inspect -f '{{.State.Health.Status}}' "$FW")" = healthy ] && return 0
        sleep 5
    done
    return 1
}

wait_ssh() {
    for _ in $(seq 40); do fwssh true 2>/dev/null </dev/null && return 0; sleep 5; done
    return 1
}

save() {
    running || { say "firewall is not running"; return 1; }
    local tmp=$XML.tmp
    mkdir -p configs
    if fwssh cat /conf/config.xml > "$tmp" </dev/null && grep -q '</opnsense>' "$tmp"; then
        if [ -f "$XML" ] && ! cmp -s "$XML" "$tmp"; then cp "$XML" "$XML.prev"; fi
        mv "$tmp" "$XML"
        say "config saved to $XML"
    else
        rm -f "$tmp"; return 1
    fi
}

restore() {
    say "loading $XML into the firewall, then rebooting it"
    wait_ssh || die "no SSH to the firewall, config NOT restored"
    fwssh 'cat > /conf/config.xml.new' < "$XML"
    local want got
    want=$(wc -c < "$XML"); got=$(fwssh 'wc -c < /conf/config.xml.new' </dev/null | tr -d ' ')
    [ "$want" = "$got" ] || die "copy incomplete, config NOT restored"
    fwssh 'mv /conf/config.xml.new /conf/config.xml && sync' </dev/null
    fwssh reboot </dev/null >/dev/null 2>&1 || true
    sleep 20
    wait_ssh || die "no SSH after the restore: check the GUI or console"
    say "previous config restored"
}

up() {
    exists && die "the lab is already deployed: run ./lab.sh down first"
    if grep -E '^[^#]*udhcpc' "$TOPO" >/dev/null; then
        die "remove udhcpc from exec: in $TOPO. It blocks the deploy; run it by hand in pc1"
    fi
    mkdir -p fw-disk
    local need_restore=0
    if [ -s "$DISK" ] && [ ! -f "$CLEAN" ]; then
        local old; old=fw-disk/fw-killed-$(date +%Y%m%d-%H%M%S).qcow2
        say "the firewall was not shut down cleanly: its disk can't be trusted, moved to $old"
        mv "$DISK" "$old"
    fi
    if [ ! -s "$DISK" ]; then
        : > "$DISK"
        if [ -f "$XML" ]; then need_restore=1; else say "no saved config yet: factory-fresh firewall"; fi
    fi
    rm -f "$CLEAN"            # from now on the disk is in use
    containerlab deploy -t "$TOPO"
    wait_healthy || die "firewall did not boot: docker logs $FW"
    if [ "$need_restore" = 1 ]; then restore; fi
    say "ready: https://$FW (root)"
}

down() {
    exists || die "the lab is not deployed"
    if running; then
        save || say "WARNING: could not export the config, $XML keeps the older version"
        say "powering off the firewall cleanly"
        docker stop -t 100 "$FW" >/dev/null
        if docker logs --tail 5 "$FW" 2>&1 | grep -q 'VM stopped=True'; then
            touch "$CLEAN"
        else
            say "WARNING: power-off was not clean, next 'up' will use $XML"
        fi
    fi
    containerlab destroy -t "$TOPO"
}

case "${1:-}" in
    up) up ;;
    down) down ;;
    save) save || die "could not read the config over SSH (firewall booted? password changed? mgmt route missing?)" ;;
    status) docker ps -a --filter "name=clab-$LAB-" --format 'table {{.Names}}\t{{.Status}}' ;;
    *) sed -n '2,7p' "$0"; exit 1 ;;
esac
