#!/usr/bin/env bash
# Step 1 checks: every flow of DESIGN.md, allowed and blocked.  Usage: ./test.sh
cd "$(dirname "$0")"
LAB=$(awk '/^name:/{print $2; exit}' contlab.clab.yml)
FILES=10.0.200.10 WEB=10.0.200.11 GW_USERS=10.0.10.1 GW_SRV=10.0.200.1
fail=0

on()    { local n=$1; shift; docker exec "clab-$LAB-$n" timeout 10 "$@" >/dev/null 2>&1; }
pass()  { echo "PASS  $1"; }
bad()   { echo "FAIL  $1"; fail=$((fail+1)); }
allow() { local d=$1; shift; if on "$@"; then pass "$d"; else bad "$d"; fi; }
block() { local d=$1; shift; if on "$@"; then bad "$d"; else pass "$d"; fi; }

# a blocked test only means something if the machines are up and addressed
for n in PC1 SRV.FILES SRV.WEB; do
    on "$n" true || { echo "ERROR: $n is not running (./lab.sh up)"; exit 2; }
done
PC=$(docker exec "clab-$LAB-PC1" ip -4 -o addr show eth1 | awk '{sub("/.*","",$4); print $4}')
[[ $PC == 10.0.10.* ]] || { echo "ERROR: PC1 has no DHCP address"; exit 2; }

echo "-- allowed"
pass  "R1 PC1 got $PC by DHCP"
allow "R2 users -> fw DNS"              PC1 nslookup google.com $GW_USERS
allow "R2 users -> internet 80"         PC1 nc -z -w3 1.1.1.1 80
allow "R2 users -> internet 443"        PC1 nc -z -w3 1.1.1.1 443
allow "R3 users -> srv-files SMB"       PC1 smbclient //$FILES/Shared -U samba%secret -c ls
allow "   users -> srv-web 80"          PC1 nc -z -w3 $WEB 80
allow "R4 servers -> fw DNS"            SRV.WEB nslookup google.com $GW_SRV
allow "R4 servers -> internet 443"      SRV.WEB nc -z -w3 1.1.1.1 443

echo "-- blocked"
allow "   (sshd is up on srv-files)"    SRV.FILES nc -z -w3 127.0.0.1 22
block "R3 users -> srv-files SSH"       PC1 nc -z -w3 $FILES 22
GIT=$(docker exec "clab-$LAB-ISP" dig +short @1.1.1.1 github.com | tail -1)
allow "   (github SSH answers the ISP)" ISP nc -z -w3 "$GIT" 22
block "R2 users -> internet SSH"        PC1 nc -z -w3 "$GIT" 22
allow "   (1.1.1.1 DNS answers the ISP)" ISP nc -z -w3 1.1.1.1 53
block "R2 users -> other DNS server"    PC1 nc -z -w3 1.1.1.1 53
block "R7 users -> fw GUI"              PC1 nc -z -w3 $GW_USERS 443
block "R7 users -> fw GUI (other IP)"   PC1 nc -z -w3 $GW_SRV 443
block "R7 users -> fw SSH"              PC1 nc -z -w3 $GW_USERS 22
block "R6 servers -> PC1 ping"          SRV.WEB ping -c1 -W2 "$PC"
block "R5 internet -> fw GUI"           ISP nc -z -w3 203.0.0.2 443

echo
if [ $fail = 0 ]; then echo "ALL PASS"; else echo "$fail FAILED"; exit 1; fi
