#!/bin/sh
/usr/sbin/sshd
exec /sbin/tini -- /usr/bin/samba.sh
