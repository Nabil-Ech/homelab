#!/usr/bin/env bash
# Checks every flow of DESIGN.md, allowed and blocked.  Usage: ./test.sh
cd "$(dirname "$0")"
LAB=$(awk '/^name:/{print $2; exit}' contlab.clab.yml)
FILES=10.0.200.10 WEB=10.0.200.11 FW_MGMT=10.0.99.1 SWITCH=10.0.99.2
STAFF="USER FINANCE HR IT"
fail=0

on()    { local n=$1; shift; docker exec "clab-$LAB-$n" timeout 10 "$@" >/dev/null 2>&1; }
pass()  { echo "PASS  $1"; }
bad()   { echo "FAIL  $1"; fail=$((fail+1)); }
allow() { local d=$1; shift; if on "$@"; then pass "$d"; else bad "$d"; fi; }
block() { local d=$1; shift; if on "$@"; then bad "$d"; else pass "$d"; fi; }
ip_of() { docker exec "clab-$LAB-$1" ip -4 -o addr show eth1 2>/dev/null | awk '{sub("/.*","",$4); print $4}'; }

# blocked tests only mean something if every machine is up and addressed
declare -A IP GW
for z in $STAFF; do
    IP[$z]=$(ip_of PC.$z)
    [ -n "${IP[$z]}" ] || { echo "ERROR: PC.$z has no DHCP address (./lab.sh up?)"; exit 2; }
    GW[$z]=${IP[$z]%.*}.1
done
for n in SRV.FILES SRV.WEB ISP; do on "$n" true || { echo "ERROR: $n is not running"; exit 2; }; done

echo "-- every staff zone"
for z in $STAFF; do
    pass  "$z got ${IP[$z]} by DHCP"
    allow "$z -> own gateway DNS"        PC.$z nslookup google.com ${GW[$z]}
    allow "$z -> srv-files SMB"          PC.$z smbclient //$FILES/Shared -U samba%secret -c ls
    allow "$z -> srv-web HTTP"           PC.$z nc -z -w3 $WEB 80
    allow "$z -> internet HTTP"          PC.$z nc -z -w3 1.1.1.1 80
    allow "$z -> internet HTTPS"         PC.$z nc -z -w3 1.1.1.1 443
done

echo "-- IT administration"
allow "IT -> srv-files SSH"              PC.IT nc -z -w3 $FILES 22
allow "IT -> srv-web SSH"                PC.IT nc -z -w3 $WEB 22
allow "IT -> firewall GUI (MGMT)"        PC.IT nc -z -w3 $FW_MGMT 443
allow "IT -> firewall SSH (MGMT)"        PC.IT nc -z -w3 $FW_MGMT 22
allow "IT -> switch SSH"                 PC.IT nc -z -w3 $SWITCH 22

echo "-- servers"
allow "SRV -> firewall DNS"              SRV.WEB nslookup google.com 10.0.200.1
allow "SRV -> internet HTTPS"            SRV.WEB nc -z -w3 1.1.1.1 443

echo "-- blocked: admin access outside IT"
for z in USER FINANCE HR; do
    block "$z -> srv-files SSH"          PC.$z nc -z -w3 $FILES 22
    block "$z -> firewall GUI (MGMT)"    PC.$z nc -z -w3 $FW_MGMT 443
    block "$z -> firewall GUI (own gw)"  PC.$z nc -z -w3 ${GW[$z]} 443
    block "$z -> switch SSH"             PC.$z nc -z -w3 $SWITCH 22
done
block "IT -> firewall GUI (own gw)"      PC.IT nc -z -w3 ${GW[IT]} 443

echo "-- blocked: zones can't reach each other's PCs"
allow "   (IT can ping a server)"        PC.IT ping -c1 -W2 $FILES
block "USER -> FINANCE PC"               PC.USER ping -c1 -W2 ${IP[FINANCE]}
block "FINANCE -> HR PC"                 PC.FINANCE ping -c1 -W2 ${IP[HR]}
block "HR -> FINANCE PC"                 PC.HR ping -c1 -W2 ${IP[FINANCE]}
block "IT -> USER PC"                    PC.IT ping -c1 -W2 ${IP[USER]}
block "SRV -> IT PC"                     SRV.WEB ping -c1 -W2 ${IP[IT]}
block "SRV -> switch SSH"                SRV.WEB nc -z -w3 $SWITCH 22

echo "-- blocked: outside services"
GIT=$(docker exec "clab-$LAB-ISP" dig +short @1.1.1.1 github.com | tail -1)
allow "   (github SSH answers the ISP)"  ISP nc -z -w3 "$GIT" 22
block "USER -> internet SSH"             PC.USER nc -z -w3 "$GIT" 22
allow "   (1.1.1.1 DNS answers the ISP)" ISP nc -z -w3 1.1.1.1 53
block "USER -> other DNS server"         PC.USER nc -z -w3 1.1.1.1 53
block "internet -> firewall GUI"         ISP nc -z -w3 203.0.0.2 443

echo
if [ $fail = 0 ]; then echo "ALL PASS"; else echo "$fail FAILED"; exit 1; fi
