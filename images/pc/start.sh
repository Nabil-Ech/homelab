#!/bin/sh
while ! ip link show eth1 >/dev/null 2>&1; do sleep 1; done
ip route del default dev eth0 2>/dev/null
udhcpc -i eth1 -b
exec sleep infinity
