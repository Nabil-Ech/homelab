#!/bin/sh
# File server: join the AD domain, create the department folders, then serve them.
set -e
REALM=${REALM:-AD.ACME.LAB}
ADMIN_PASS=${ADMIN_PASS:-Acme-Admin1}   # needed once, to join the domain
IFACE=${IFACE:-eth1}
sed -i "s/^\(    interfaces = lo\) .*/\1 $IFACE/" /etc/samba/smb.conf

# 1. wait for our IP, then for the domain controller (found through DNS)
until ip -4 addr show "$IFACE" 2>/dev/null | grep -q inet; do sleep 1; done
until host -t SRV "_ldap._tcp.$REALM" >/dev/null 2>&1; do echo "waiting for the DC"; sleep 3; done

# 2. join the domain (creates our computer account and its secret password)
net ads testjoin >/dev/null 2>&1 || net ads join -U "Administrator%$ADMIN_PASS"

# 3. winbind: asks the DC who users and groups are
winbindd
until getent group hr >/dev/null 2>&1 && getent group finance >/dev/null 2>&1; do sleep 1; done

# 4. one folder per share; only that group can enter it (2770 = rwx for owner and group, nothing for others)
mkdir -p /srv/shares/shared /srv/shares/hr /srv/shares/finance
chgrp "domain users" /srv/shares/shared
chgrp hr             /srv/shares/hr
chgrp finance        /srv/shares/finance
chmod 2770 /srv/shares/shared /srv/shares/hr /srv/shares/finance

# 5. run SSH and the file server
/usr/sbin/sshd
exec smbd --foreground --no-process-group --debug-stdout
