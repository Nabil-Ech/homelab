#!/bin/sh
# Samba AD domain controller: create the domain and its users, then run it.
set -e
REALM=${REALM:-AD.ACME.LAB}             # the domain's DNS name
DOMAIN=${DOMAIN:-ACME}                  # short (NetBIOS) name, as in ACME\alice
ADMIN_PASS=${ADMIN_PASS:-Acme-Admin1}   # password of the domain Administrator
FORWARDER=${FORWARDER:-}                # DNS server for names outside the domain
IFACE=${IFACE:-eth1}
USERS=/config/ad-users.txt
TLS=/config/tls                        # optional: cert.pem, key.pem, ca.pem signed by your own CA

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

# 4. LDAPS certificate: use the one signed by your CA if given, else Samba's self-signed one
if [ -f "$TLS/cert.pem" ] && [ -f "$TLS/key.pem" ] && [ -f "$TLS/ca.pem" ]; then
    D=/var/lib/samba/private/acme-tls
    mkdir -p "$D"
    cp "$TLS/cert.pem" "$TLS/key.pem" "$TLS/ca.pem" "$D/"
    chmod 600 "$D/key.pem"                 # Samba refuses a private key that others can read
    if ! grep -q acme-tls /etc/samba/smb.conf; then
        printf '\ttls certfile = %s/cert.pem\n\ttls keyfile = %s/key.pem\n\ttls cafile = %s/ca.pem\n' "$D" "$D" "$D" > /tmp/tls.conf
        sed -i '/^\[global\]/r /tmp/tls.conf' /etc/samba/smb.conf   # insert after [global]
    fi
fi

# 5. a DC is its own DNS server (Docker mounts resolv.conf, so overwrite it in place)
printf 'search %s\nnameserver 127.0.0.1\n' "$(echo "$REALM" | tr 'A-Z' 'a-z')" > /etc/resolv.conf

# 6. run SSH and the domain controller
/usr/sbin/sshd
exec samba --foreground --no-process-group --debug-stdout
