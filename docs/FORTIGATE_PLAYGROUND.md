# FortiGate playground (Stage 0b lab)

Things to try on your FortiGate, with the commands. Everything fits the lab you have:

```
pc1 10.0.10.10 ──eth1── port2 [ FortiGate 10.0.10.1 | 10.0.20.1 ] port3 ──eth1── srv1 10.0.20.10 (nginx)
                         port1 = management 172.20.20.2 (SSH / GUI / internet)
```

## How to work

| Action | Command |
|---|---|
| Fresh firewall from the file | `./lab.sh up` |
| Apply `configs/fw1.conf` | `./lab.sh push` (no reboot, changes are live) |
| FortiGate CLI | `ssh clab-acme0b-fw` (your SSH key, no password) |
| FortiGate GUI | `https://clab-acme0b-fw`, admin / admin (Firefox) |
| Shell on pc1 / srv1 | `docker exec -it clab-acme0b-pc1 sh` / `docker exec -it clab-acme0b-srv1 sh` |
| nginx access log (who connected to srv1) | `docker logs -f clab-acme0b-srv1` |

**Method for each exercise:** try it on the CLI first, then test it from pc1/srv1. When it works, copy it into `fw1.conf` (or a copy of it) and `./lab.sh push`. To undo everything: `./lab.sh up`.

**Trial limits:** max **3 interfaces, 3 firewall policies, 3 static routes**, low encryption, no FortiGuard updates. The management default route may already use one route. Hitting the limit is an exercise in itself (§12).

**CLI basics:**

| Keyword | Meaning |
|---|---|
| `config … / edit … / set … / next / end` | Enter a section, open an object, set values, save the object, leave |
| `show <section>` | Your settings (non-default only). `show full-configuration <section>` = everything |
| `get <section>` | Current state and values |
| `diagnose …` | Troubleshooting tools |
| `execute …` | One-off actions (ping, backup, reboot) |
| `?` / `Tab` | Help / autocomplete at any point |
| `abort` | Leave an `edit` without saving |
| `unset <param>` | Back to the default value |
| `delete <id>` | Delete an object (inside `config`) |

---

## 1. Look around (read-only)

```
get system status                       # version, serial, licence, mode
get system performance status           # CPU, memory, sessions
get system interface physical           # ports, IPs, link up/down
show system interface port2             # your config for port2
get router info routing-table all       # routing table (C = connected, S = static)
get system arp                          # ARP table (who the firewall knows on L2)
show firewall policy                    # the rule base
diagnose sys top 2 20                   # processes, like Linux top (q to quit)
get hardware nic port2                  # NIC details and counters
```

**Look for:** port1 = management, port2/port3 = your lab. Connected routes appear automatically for each interface IP.

---

## 2. See the traffic: sniffer

Built into FortiOS, like tcpdump:
```
diagnose sniffer packet any 'icmp' 4 20
```
- `any` = all interfaces
- `'icmp'` = BPF filter, same syntax as tcpdump (`'host 10.0.20.10 and port 80'`)
- `4` = verbosity: show the interface name for each packet
- `20` = stop after 20 packets (Ctrl+C to stop earlier)

**Try:** run it, then `ping -c3 10.0.20.10` on pc1. You see each echo request **in** on port2 and **out** on port3, and the reply back. Change the filter to `'port 80'` and run `wget -qO- 10.0.20.10` on pc1: you see the TCP handshake.

---

## 3. Why was a packet allowed or dropped: debug flow

The most useful FortiGate tool. It traces one packet through the firewall's decisions.
```
diagnose debug reset
diagnose debug flow filter addr 10.0.20.10
diagnose debug flow show function-name enable
diagnose debug flow trace start 10
diagnose debug enable
     ... ping or wget from pc1 ...
diagnose debug disable
```

**Look for:** `find a route ... via port3`, then `Allowed by Policy-1` or `Denied by forward policy check (policy 0)`. Policy 0 = the implicit deny.

**Try:** run it for an allowed flow (pc1 → srv1 HTTP), then for a blocked one (srv1 → pc1 ping). Compare the messages.

---

## 4. Stateful firewall: the session table

```
diagnose sys session filter clear
diagnose sys session filter dst 10.0.20.10
diagnose sys session list
```
**Try:** on pc1, `ping 10.0.20.10` (leave it running). On the FortiGate, list the sessions: one ICMP session with `policy_id=1`, packet counters going up, and an `expire` timer.

**Then:** stop the ping, wait, list again. The session times out and disappears. That table is why replies need no rule of their own.

**Break it:** `diagnose sys session clear` with the filter still set to `dst 10.0.20.10` kills those sessions. **Always set a filter first**, otherwise it also kills your own SSH session.

---

## 5. Objects instead of "all"

Real rule bases never use `all` everywhere. Create named objects:
```
config firewall address
    edit "pc1"
        set subnet 10.0.10.10 255.255.255.255
    next
    edit "srv1"
        set subnet 10.0.20.10 255.255.255.255
    next
    edit "NET-USERS"
        set subnet 10.0.10.0 255.255.255.0
    next
end
config firewall addrgrp
    edit "GRP-WEB-SERVERS"
        set member "srv1"
    next
end
config firewall policy
    edit 1
        set srcaddr "NET-USERS"
        set dstaddr "GRP-WEB-SERVERS"
    next
end
```
**Test:** everything still works. Then add a second host on pc1 (`ip addr add 10.0.10.20/24 dev eth1`) and test from it with `ping -I 10.0.10.20 10.0.20.10`. Change `srcaddr` to `"pc1"` only: which source still works?

---

## 6. Services: allow exactly what's needed

```
show firewall service custom HTTP        # what "HTTP" really is: TCP/80
config firewall service custom
    edit "TCP-8080"
        set tcp-portrange 8080
    next
end
```
**Try:** policy 1 with `set service "HTTP"` only. Then `ping` fails, `wget` works. Then `set service "PING" "HTTPS"`: ping works, but `wget http://…` fails. srv1 doesn't serve HTTPS, so the HTTPS test fails for another reason. Use debug flow to tell "denied by policy" from "no answer".

**Lesson:** a FAIL can mean "blocked" or "nothing listening". Debug flow and the sniffer tell you which.

---

## 7. Deny rules, order and logging

```
config firewall policy
    edit 2
        set name "BLOCK-PC1-WEB"
        set srcintf "port2"
        set dstintf "port3"
        set srcaddr "pc1"            # needs the object from §5
        set dstaddr "all"
        set action deny
        set schedule "always"
        set service "HTTP"
        set logtraffic all
    next
end
show firewall policy                 # order = top to bottom, NOT the ID
```
**Try:** with policy 2 below policy 1, pc1 still gets HTTP (first match wins). Move it up:
```
config firewall policy
    move 2 before 1
end
```
Now pc1's HTTP is blocked, and its ping still works.

**Log the implicit deny too:**
```
config log setting
    set fwpolicy-implicit-log enable
end
```

---

## 8. Read the logs

```
execute log filter reset
execute log filter category 0        # 0 = traffic logs
execute log display                  # newest first
```
If nothing shows up, enable memory logging (a VM with no log disk):
```
config log memory setting
    set status enable
end
```
**Look for:** `action="accept"` / `"deny"`, `policyid=`, source, destination, service, bytes sent and received. Also check the GUI: **Log & Report → Forward Traffic**, which is easier to read.

---

## 9. Source NAT (hide pc1 behind the firewall)

```
config firewall policy
    edit 1
        set nat enable
    next
end
```
**Test:** run `docker logs -f clab-acme0b-srv1`, then `wget -qO- 10.0.20.10` from pc1.
- Before: nginx logs the client as **10.0.10.10** (pc1's real IP).
- After: it logs **10.0.20.1**, the firewall's port3 IP.

**Then the key experiment:** on srv1, delete the return route (`ip route del 10.0.10.0/24`). With NAT, HTTP **still works**, because srv1 only ever replies to 10.0.20.1, which is on its own subnet. Without NAT it breaks. That's why internet access always uses source NAT.

---

## 10. Destination NAT / port forwarding (VIP)

Publish srv1's web server on a "public" address on the USERS side: `10.0.10.100:8080` → `10.0.20.10:80`.
```
config firewall vip
    edit "VIP-WEB"
        set extintf "port2"
        set extip 10.0.10.100
        set mappedip "10.0.20.10"
        set portforward enable
        set extport 8080
        set mappedport 80
    next
end
config firewall policy
    edit 1
        set dstaddr "VIP-WEB"
        set service "ALL"
    next
end
```
**Test:** from pc1, `wget -qO- http://10.0.10.100:8080`.
- pc1 never talks to 10.0.20.10. The firewall answers ARP for 10.0.10.100 (`ip neigh` on pc1 shows the FortiGate's MAC), then rewrites the destination.
- Sniff on the FortiGate (`'port 8080 or port 80'`): in on port2 to `.100:8080`, out on port3 to `.10:80`.

This is exactly Stage 1's "web server published in the DMZ".

---

## 11. Static routes

```
config router static
    edit 1
        set dst 192.168.99.0 255.255.255.0
        set blackhole enable          # drop silently
    next
end
get router info routing-table all
```
**Try:**
1. On pc1, `ip route add 192.168.99.0/24 via 10.0.10.1`, then ping 192.168.99.1. It's dropped by the firewall, and debug flow shows the blackhole.
2. Change to `unset blackhole`, `set gateway 10.0.20.10`, `set device port3`. Now the FortiGate forwards it to srv1, which you can see with `tcpdump -ni eth1 icmp` on srv1 after `apk add tcpdump`.

**Look for:** route `S` in the table, its distance `[10/0]`, and what happens when the gateway is unreachable (`ip link set eth1 down` on srv1).

---

## 12. Find the trial limits (Stage 0b's open question)

Add policies 2, 3 and 4, and routes 2, 3 and 4, each time with `show` and `get router info routing-table all`.
- **Look for:** the exact error message on the 4th, and whether the management route counts.
- **Then the most important test for Stage 1:** do VLAN subinterfaces count as interfaces?
  ```
  config system interface
      edit "USERS-V10"
          set vdom "root"
          set interface "port2"
          set vlanid 10
          set ip 10.10.10.1 255.255.255.0
      next
  end
  ```
  Create a second and third VLAN. Does it refuse? Write the answers in your NOTES.md: they decide Stage 1's design.

---

## 13. Admin access hardening

```
config system interface
    edit "port2"
        set allowaccess ping           # never https/ssh/http on a user-facing port
    next
end
config system admin
    edit "admin"
        set trusthost1 172.20.20.0 255.255.255.0   # admin login only from the management network
    next
end
config system global
    set hostname "ACME-FW1"
    set admintimeout 15                # minutes
end
```
**Try:**
1. Add `https ssh` to port2's `allowaccess`. Then, from pc1: `apk add curl` and `curl -k https://10.0.10.1`. A user can now reach the admin GUI, which is a classic audit finding. Remove it again.
2. Create a read-only admin:
   ```
   config system accprofile
       edit "READ-ONLY"
           set sysgrp read
           set netgrp read
           set fwgrp read
           set loggrp read
       next
   end
   config system admin
       edit "auditor"
           set accprofile "READ-ONLY"
           set password Audit2026!
       next
   end
   ```
   Log in as auditor and try to change something.

**Careful with `trusthost`:** if you lock yourself out, use `./lab.sh up`.

---

## 14. Bandwidth limit (traffic shaping)

Make a big file on srv1, then limit it:
```
docker exec clab-acme0b-srv1 sh -c 'dd if=/dev/zero of=/usr/share/nginx/html/big bs=1M count=50'
```
```
config firewall shaper traffic-shaper
    edit "LIMIT-2M"
        set maximum-bandwidth 2000       # kbps
        set per-policy enable
    next
end
config firewall shaping-policy        # in 7.4 shaping is a separate policy table, not part of the firewall policy
    edit 1
        set name "SHAPE-USERS-TO-SERVERS"
        set service "ALL"
        set srcintf "port2"
        set dstintf "port3"
        set srcaddr "all"
        set dstaddr "all"
        set traffic-shaper "LIMIT-2M"           # upload direction (pc1 -> srv1)
        set traffic-shaper-reverse "LIMIT-2M"   # download direction (srv1 -> pc1): this is the one wget feels
    next
end
```
**Test:** on pc1, `wget -O /dev/null http://10.0.20.10/big`. Compare the speed before and after.

---

## 15. Schedules (rules that depend on time)

```
config firewall schedule recurring
    edit "OFFICE-HOURS"
        set day monday tuesday wednesday thursday friday
        set start 08:00
        set end 18:00
    next
end
config firewall policy
    edit 1
        set schedule "OFFICE-HOURS"
    next
end
```
**Try:** check the FortiGate's clock (`execute time`), set the window so it excludes now, and watch traffic stop.

---

## 16. Backups and configuration as code

```
ssh clab-acme0b-fw "show" > /tmp/fw1-full.conf          # whole config, from your PC
ssh clab-acme0b-fw "show firewall policy"               # one section, ready to paste into fw1.conf
execute revision list config                            # on the FortiGate: saved revisions
```
**Try:** make a change in the GUI, then export that section with `show` and add it to `fw1.conf`. That's the GUI → code loop.

---

## 17. Diagnostics worth knowing

| Command | Use |
|---|---|
| `execute ping 10.0.20.10` / `execute traceroute 8.8.8.8` | Ping or trace **from** the firewall |
| `execute ping-options source 10.0.10.1` | Choose the source IP of the next `execute ping` |
| `diagnose ip arp list` | ARP with more detail |
| `get system session status` | Number of sessions |
| `diagnose firewall iprope list 100004` | The compiled forward policy table (what the kernel actually uses) |
| `diagnose debug crashlog read` | Crash and licence log (that's where we found "error 61") |
| `diagnose debug config-error-log read` | Errors from the last config load |
| `diagnose test update info` | FortiGuard and licence connection state (shows the VM UUID) |
| `get system fortiguard-service status` | Signature and licence status |

---

## Later, with other stages
These need more than this lab, so they belong to later stages:

| Topic | Needs | Stage |
|---|---|---|
| Zones (USERS, SERVERS, DMZ, MGMT), internet access with NAT | More interfaces / VLANs, an ISP node | 1 |
| Antivirus, IPS, web filter, SSL deep inspection | Security profiles (FortiGuard is limited on the trial) | 2 |
| IPsec site-to-site, BGP, SD-WAN | A second firewall (VyOS/strongSwan), 2 ISPs | 3 |
| LDAP/RADIUS users, user-based policies, MFA VPN | Samba AD, FreeRADIUS | 4 |
| Syslog to a SIEM | Wazuh | 6 |
| Ansible (`fortinet.fortios`) | Automation node | 7 |
