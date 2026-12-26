#!/usr/bin/env bash
# Checks every flow of DESIGN.md, allowed and blocked.  Usage: ./test.sh
cd "$(dirname "$0")"
LAB=$(awk '/^name:/{print $2; exit}' contlab.clab.yml)
FILES=10.0.200.10 WEB=10.0.200.11 FW_MGMT=10.0.99.1 SWITCH=10.0.99.2 FW_WAN=203.0.0.2
ACCESS_SW="10.0.99.3 10.0.99.4 10.0.99.5"   # SW-FLOOR1, SW-FLOOR2, SW-SERVERS
PRINTER=10.0.50.10 CAMERA=10.0.60.10 PUBLIC=10.0.100.10 PROXY=10.0.100.20 DC=10.0.200.12
SITE="curl -sfk -m5 --resolve www.acme.lab:443:"   # open https://www.acme.lab at a given IP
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
for z in $STAFF GUEST; do
    IP[$z]=$(ip_of PC.$z)
    [ -n "${IP[$z]}" ] || { echo "ERROR: PC.$z has no DHCP address (./lab.sh up?)"; exit 2; }
    GW[$z]=${IP[$z]%.*}.1
done
for n in SRV.FILES SRV.WEB ISP PRINTER CAMERA SRV.WEB.PUBLIC SRV.PROXY SRV.DC PC.REMOTE; do on "$n" true || { echo "ERROR: $n is not running"; exit 2; }; done

echo "-- every staff zone"
for z in $STAFF; do
    pass  "$z got ${IP[$z]} by DHCP"
    allow "$z -> own gateway DNS"        PC.$z nslookup google.com ${GW[$z]}
    allow "$z -> srv-files SMB"          PC.$z nc -z -w3 $FILES 445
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
for sw in $ACCESS_SW; do allow "IT -> access switch $sw SSH" PC.IT nc -z -w3 $sw 22; done

echo "-- servers"
allow "SRV -> firewall DNS"              SRV.WEB nslookup google.com 10.0.200.1
allow "SRV -> internet HTTPS"            SRV.WEB nc -z -w3 1.1.1.1 443

echo "-- blocked: admin access outside IT"
for z in USER FINANCE HR; do
    block "$z -> srv-files SSH"          PC.$z nc -z -w3 $FILES 22
    block "$z -> firewall GUI (MGMT)"    PC.$z nc -z -w3 $FW_MGMT 443
    block "$z -> firewall GUI (own gw)"  PC.$z nc -z -w3 ${GW[$z]} 443
    block "$z -> switch SSH"             PC.$z nc -z -w3 $SWITCH 22
    block "$z -> access switch SSH"      PC.$z nc -z -w3 10.0.99.3 22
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
allow "internet -> WAN 443 is the website" ISP sh -c "curl -skv -m5 https://$FW_WAN 2>&1 | grep -q 'subject: CN=www.acme.lab'"

echo "-- printer, camera and guest: allowed"
for z in $STAFF; do
    allow "$z -> printer 9100"           PC.$z nc -z -w3 $PRINTER 9100
done
allow "IT -> printer admin page"         PC.IT nc -z -w3 $PRINTER 80
allow "IT -> camera admin page"          PC.IT nc -z -w3 $CAMERA 80
allow "CAMERA -> firewall DNS"           CAMERA nslookup google.com 10.0.60.1
allow "CAMERA -> internet HTTPS"         CAMERA nc -z -w3 1.1.1.1 443
pass  "GUEST got ${IP[GUEST]} by DHCP"
allow "GUEST uses DNS 1.1.1.1 (DHCP)"    PC.GUEST grep -q "^nameserver 1.1.1.1" /etc/resolv.conf
allow "GUEST -> 1.1.1.1 DNS"             PC.GUEST nslookup google.com 1.1.1.1
allow "GUEST -> internet HTTP"           PC.GUEST nc -z -w3 1.1.1.1 80
allow "GUEST -> internet HTTPS"          PC.GUEST nc -z -w3 1.1.1.1 443

echo "-- blocked: printer, camera and guest"
for z in USER FINANCE HR; do
    block "$z -> printer admin page"     PC.$z nc -z -w3 $PRINTER 80
    block "$z -> camera admin page"      PC.$z nc -z -w3 $CAMERA 80
done
for n in PRINTER CAMERA PC.GUEST; do
    block "$n -> srv-files SMB"          $n nc -z -w3 $FILES 445
    block "$n -> srv-web HTTP"           $n nc -z -w3 $WEB 80
    block "$n -> firewall GUI (MGMT)"    $n nc -z -w3 $FW_MGMT 443
    block "$n -> switch SSH"             $n nc -z -w3 $SWITCH 22
    block "$n -> USER PC"                $n ping -c1 -W2 ${IP[USER]}
done
block "PRINTER -> internet HTTPS"        PRINTER nc -z -w3 1.1.1.1 443
block "PRINTER -> camera admin page"     PRINTER nc -z -w3 $CAMERA 80
block "CAMERA -> printer 9100"           CAMERA nc -z -w3 $PRINTER 9100
block "GUEST -> printer 9100"            PC.GUEST nc -z -w3 $PRINTER 9100
block "GUEST -> camera admin page"       PC.GUEST nc -z -w3 $CAMERA 80
block "GUEST -> firewall GUI (own gw)"   PC.GUEST nc -z -w3 ${GW[GUEST]} 443
block "GUEST -> firewall DNS"            PC.GUEST nc -z -w3 ${GW[GUEST]} 53

echo "-- DMZ: allowed"
allow "INTERNET -> website HTTPS"        ISP ${SITE}$FW_WAN https://www.acme.lab
allow "INTERNET -> HTTP redirects to HTTPS" ISP sh -c "curl -sI -m5 http://$FW_WAN | grep -qi '^location: https://'"
for z in $STAFF GUEST; do
    allow "$z -> website HTTPS"          PC.$z ${SITE}$PROXY https://www.acme.lab
    allow "$z -> website HTTP (redirect)" PC.$z nc -z -w3 $PROXY 80
done
for z in $STAFF; do
    allow "$z -> website by name (DNS)"  PC.$z curl -sfk -m5 https://www.acme.lab
done
allow "PROXY -> public web HTTP"         SRV.PROXY nc -z -w3 $PUBLIC 80
allow "IT -> proxy SSH"                  PC.IT nc -z -w3 $PROXY 22
allow "IT -> public web SSH"             PC.IT nc -z -w3 $PUBLIC 22
for n in SRV.PROXY SRV.WEB.PUBLIC; do
    allow "$n -> firewall DNS"           $n nslookup google.com 10.0.100.1
    allow "$n -> internet HTTP"          $n nc -z -w3 1.1.1.1 80
    allow "$n -> internet HTTPS"         $n nc -z -w3 1.1.1.1 443
done

echo "-- DMZ: blocked"
block "INTERNET -> DMZ SSH"              ISP nc -z -w3 $FW_WAN 22
for z in $STAFF GUEST; do
    block "$z -> public web HTTP (must use the proxy)" PC.$z nc -z -w3 $PUBLIC 80
done
for z in USER FINANCE HR GUEST; do
    block "$z -> proxy SSH"              PC.$z nc -z -w3 $PROXY 22
    block "$z -> public web SSH"         PC.$z nc -z -w3 $PUBLIC 22
done
for n in SRV.PROXY SRV.WEB.PUBLIC; do
    block "$n -> srv-files SMB"          $n nc -z -w3 $FILES 445
    block "$n -> srv-web HTTP"           $n nc -z -w3 $WEB 80
    block "$n -> printer 9100"           $n nc -z -w3 $PRINTER 9100
    block "$n -> camera admin page"      $n nc -z -w3 $CAMERA 80
    block "$n -> USER PC"                $n ping -c1 -W2 ${IP[USER]}
    block "$n -> switch SSH"             $n nc -z -w3 $SWITCH 22
    block "$n -> firewall GUI (MGMT)"    $n nc -z -w3 $FW_MGMT 443
    block "$n -> firewall GUI (own gw)"  $n nc -z -w3 10.0.100.1 443
done

echo "-- identity (AD): each employee logs in with their own account"
pw()  { awk -v u="$1" '$1==u {print $3}' configs/ad-users.txt; }
# command that logs in as $1 (Kerberos), then opens share $2 on the file server
smb() { echo "kdestroy 2>/dev/null; echo '$(pw "$1")' | kinit $1 && smbclient //files.ad.acme.lab/$2 --use-kerberos=required -c ls"; }
allow "HR: alice gets a Kerberos ticket" PC.HR sh -c "kdestroy 2>/dev/null; echo '$(pw alice)' | kinit alice"
allow "HR: alice -> HR share"            PC.HR sh -c "$(smb alice HR)"
allow "HR: alice -> Shared share"        PC.HR sh -c "$(smb alice Shared)"
block "HR: alice -> FINANCE share"       PC.HR sh -c "$(smb alice FINANCE)"
allow "FINANCE: bob -> FINANCE share"    PC.FINANCE sh -c "$(smb bob FINANCE)"
block "FINANCE: bob -> HR share"         PC.FINANCE sh -c "$(smb bob HR)"
allow "USER: alice can log in from any staff PC" PC.USER sh -c "$(smb alice Shared)"
allow "IT: bob can log in from any staff PC"     PC.IT sh -c "$(smb bob Shared)"
block "wrong password"                   PC.HR sh -c "kdestroy 2>/dev/null; echo Wrong-Pass1 | kinit alice"
block "old shared login samba/secret"    PC.HR sh -c "kdestroy 2>/dev/null; smbclient //files.ad.acme.lab/Shared -U samba%secret -c ls"
block "no login at all"                  PC.HR sh -c "kdestroy 2>/dev/null; smbclient //files.ad.acme.lab/Shared -N -c ls"
block "GUEST -> DC Kerberos"             PC.GUEST nc -z -w3 $DC 88
block "USER -> DC LDAP"                  PC.USER nc -z -w3 $DC 389
block "USER -> DC SSH"                   PC.USER nc -z -w3 $DC 22
allow "IT -> DC SSH"                     PC.IT nc -z -w3 $DC 22
block "DC -> USER PC"                    SRV.DC ping -c1 -W2 ${IP[USER]}
block "DMZ -> DC Kerberos"               SRV.WEB.PUBLIC nc -z -w3 $DC 88

echo "-- fixed-IP machines resolve names with their own DNS setting"
for n in SRV.FILES SRV.WEB SRV.WEB.PUBLIC SRV.PROXY SRV.DC CAMERA; do
    allow "$n resolves google.com"       $n nslookup google.com
done

echo "-- blocked: firewall GUI through its WAN address (finding #1)"
for n in PC.USER PC.FINANCE PC.HR PC.IT PC.GUEST CAMERA SRV.WEB.PUBLIC SRV.PROXY; do
    block "$n -> firewall GUI (WAN address)" $n nc -z -w3 $FW_WAN 443
done

echo "-- switching: core + access layer"
cli() { docker exec "clab-$LAB-$1" Cli -p 15 -c "enable
$2" 2>/dev/null; }
for sw in SW.FLOOR1 SW.FLOOR2 SW.SERVERS; do
    [ "$(cli $sw 'show lacp peer' | grep -c 'Bundled')" -ge 2 ] && pass "$sw uplink: 2 cables bundled by LACP" || bad "$sw uplink: 2 cables bundled by LACP"
done
cli SW.CORE "show spanning-tree" | grep -q "This bridge is the root" && pass "SW-CORE is the spanning-tree root" || bad "SW-CORE is the spanning-tree root"
# cut one of the two uplink cables of floor 1: traffic must keep flowing over the other one
for p in 1 2; do
    cli SW.FLOOR1 $'configure\ninterface Ethernet'$p$'\nshutdown' >/dev/null
    sleep 2
    if cli SW.FLOOR1 "show interfaces Ethernet$p status" | grep -q disabled; then
        allow "floor 1 uplink cable $p cut: USER still reaches the firewall" PC.USER nslookup google.com ${GW[USER]}
    else
        bad "floor 1 uplink cable $p cut: could not shut the port"
    fi
    cli SW.FLOOR1 $'configure\ninterface Ethernet'$p$'\nno shutdown' >/dev/null
    sleep 2
done
block "DMZ is not on the core switch"   SW.CORE sh -c "Cli -c 'show vlan' | grep -q '^100 '"

echo "-- remote access VPN (PC.REMOTE = a home PC on the internet)"
REMOTE="docker exec clab-$LAB-PC.REMOTE"
# connect with user $1, password $2, profile $3; true if the tunnel is up within 15 s
vpn_up() {
    $REMOTE sh -c "printf '%s\n%s\n' '$1' '$2' > /tmp/vpn.pw; chmod 600 /tmp/vpn.pw
        openvpn --config $3 --auth-user-pass /tmp/vpn.pw --auth-retry none \
                --script-security 2 --up /usr/local/bin/vpn-dns --down /usr/local/bin/vpn-dns \
                --daemon --log /tmp/vpn.log --writepid /tmp/vpn.pid >/dev/null 2>&1
        for i in \$(seq 15); do
            grep -q 'Initialization Sequence Completed' /tmp/vpn.log && exit 0
            grep -q AUTH_FAILED /tmp/vpn.log && exit 1
            sleep 1
        done; exit 1"
}
# disconnect (also kills a refused attempt that is still retrying)
vpn_down() { $REMOTE sh -c 'kill $(cat /tmp/vpn.pid 2>/dev/null) 2>/dev/null; rm -f /tmp/vpn.pw /tmp/vpn.pid
                            for i in $(seq 20); do ip link show tun0 >/dev/null 2>&1 || break; sleep 0.5; done'; }
vpn() { if vpn_up "$2" "$3" "$4"; then pass "$1"; else bad "$1"; fi; vpn_down; }
novpn() { if vpn_up "$2" "$3" "$4"; then bad "$1"; else pass "$1"; fi; vpn_down; }
# two broken profiles: alice's without her certificate, and one with a certificate not signed by the Acme CA
$REMOTE sh -c 'sed "/<cert>/,/<\/cert>/d;/<key>/,/<\/key>/d" /vpn/alice.ovpn > /tmp/nocert.ovpn
    openssl req -x509 -newkey rsa:2048 -nodes -subj /CN=alice -days 1 -keyout /tmp/fake.key -out /tmp/fake.crt 2>/dev/null
    { cat /tmp/nocert.ovpn; echo "<cert>"; cat /tmp/fake.crt; echo "</cert>"; echo "<key>"; cat /tmp/fake.key; echo "</key>"; } > /tmp/fake.ovpn'
vpn_down
block "home PC -> DC directly (no VPN)"  PC.REMOTE nc -z -w3 $DC 88
novpn "VPN: alice, wrong password"       alice Wrong-Pass1 /vpn/alice.ovpn
novpn "VPN: bob's login with alice's certificate" bob "$(pw bob)" /vpn/alice.ovpn
novpn "VPN: alice, no certificate"       alice "$(pw alice)" /tmp/nocert.ovpn
novpn "VPN: alice, certificate not from the Acme CA" alice "$(pw alice)" /tmp/fake.ovpn
if vpn_up alice "$(pw alice)" /vpn/alice.ovpn; then
    pass  "VPN: alice connects (certificate + AD password)"
    allow "VPN: got a 10.0.110.x address"    PC.REMOTE sh -c "ip -4 addr show tun0 | grep -q 'inet 10.0.110.'"
    allow "VPN: split tunnel (route to servers only)" PC.REMOTE sh -c "ip route | grep -q '10.0.200.0/24 via 10.0.110.1' && ! ip route | grep -q '^default.*tun0'"
    allow "VPN: internet still goes direct"  PC.REMOTE sh -c "ip route get 1.1.1.1 | grep -q eth1"
    allow "VPN: DNS pushed, finds the file server" PC.REMOTE nslookup files
    allow "VPN: alice -> HR share"           PC.REMOTE sh -c "$(smb alice HR)"
    block "VPN: alice -> FINANCE share"      PC.REMOTE sh -c "$(smb alice FINANCE)"
    block "VPN -> DC LDAP"                   PC.REMOTE nc -z -w3 $DC 389
    block "VPN -> DC LDAPS"                  PC.REMOTE nc -z -w3 $DC 636
    block "VPN -> DC SSH"                    PC.REMOTE nc -z -w3 $DC 22
    block "VPN -> srv-files SSH"             PC.REMOTE nc -z -w3 $FILES 22
    block "VPN -> srv-web HTTP"              PC.REMOTE nc -z -w3 $WEB 80
    # routes the VPN doesn't push, added by hand: the firewall must still block them
    $REMOTE sh -c "ip route add 10.0.10.0/24 via 10.0.110.1; ip route add 10.0.99.0/24 via 10.0.110.1"
    block "VPN -> USER PC (route added by hand)"  PC.REMOTE ping -c1 -W2 ${IP[USER]}
    block "VPN -> firewall GUI (route added by hand)" PC.REMOTE nc -z -w3 $FW_MGMT 443
    $REMOTE sh -c "ip route del 10.0.10.0/24; ip route del 10.0.99.0/24"
else
    bad   "VPN: alice connects (certificate + AD password)"
fi
vpn_down
block "VPN closed: DNS back to home setting" PC.REMOTE nslookup files

echo
if [ $fail = 0 ]; then echo "ALL PASS"; else echo "$fail FAILED"; exit 1; fi
