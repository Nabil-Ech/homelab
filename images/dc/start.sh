#!/bin/sh
# Samba AD domain controller: create the domain and its users, then run it.
set -e
REALM=${REALM:-AD.ACME.LAB}             # the domain's DNS name
DOMAIN=${DOMAIN:-ACME}                  # short (NetBIOS) name, as in ACME\alice
ADMIN_PASS=${ADMIN_PASS:-Acme-Admin1}   # password of the domain Administrator
FORWARDER=${FORWARDER:-}                # DNS server for names outside the domain
IFACE=${IFACE:-eth1}
USERS=/config/ad-users.txt

# 1. wait until containerlab has given eth1 its IP
until ip -4 addr show "$IFACE" 2>/dev/null | grep -q inet; do sleep 1; done
IP=$(ip -4 -o addr show "$IFACE" | awk '{sub("/.*","",$4); print $4; exit}')

# 2. create the domain, only on the first start
if [ ! -f /var/lib/samba/private/sam.ldb ]; then
    rm -f /etc/samba/smb.conf
    samba-tool domain provision --server-role=dc --use-rfc2307 \
        --realm="$REALM" --domain="$DOMAIN" --host-name=dc1 --host-ip="$IP" \
        --dns-backend=SAMBA_INTERNAL --adminpass="$ADMIN_PASS" \
        --option="interfaces=lo $IFACE" --option="bind interfaces only=yes" \
        ${FORWARDER:+--option="dns forwarder=$FORWARDER"}
    cp /var/lib/samba/private/krb5.conf /etc/krb5.conf

    # 3. one group per department, one account per employee
    if [ -f "$USERS" ]; then
        grep -vE '^[[:space:]]*(#|$)' "$USERS" | while read -r user group pass; do
            samba-tool group show "$group" >/dev/null 2>&1 || samba-tool group add "$group"
            samba-tool user add "$user" "$pass"
            samba-tool group addmembers "$group" "$user"
        done
    fi
fi

# 4. a DC is its own DNS server (Docker mounts resolv.conf, so overwrite it in place)
printf 'search %s\nnameserver 127.0.0.1\n' "$(echo "$REALM" | tr 'A-Z' 'a-z')" > /etc/resolv.conf

# 5. run SSH and the domain controller
/usr/sbin/sshd
exec samba --foreground --no-process-group --debug-stdout
