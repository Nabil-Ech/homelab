# Client 1: command manual per node

Checked on the real images (2026-12-09): OPNsense 26.1.6, Arista cEOS 4.37.0F, `nicolaka/netshoot`, `dockurr/samba`.
You write the topology and the configs; this is the reference. Container names are `clab-<lab name>-<node>`. Examples use lab name `acme1`.

---

## 0. Containerlab building blocks (for your `.clab.yml`)

| Node | kind | image | Its interfaces inside |
|---|---|---|---|
| isp, pc1 | `linux` | `nicolaka/netshoot` | `eth1`, `eth2`… (eth0 = management) |
| srv-files | `linux` | `dockurr/samba` | same |
| core | `arista_ceos` | `ceos:4.37.0F` | containerlab `eth1` = EOS `Ethernet1`, `eth2` = `Ethernet2`… (`Management0` = eth0) |
| fw | `generic_vm` | `vrnetlab/opnsense:26.1.6` | containerlab `eth1` = **`vtnet1` = WAN**, `eth2` = `vtnet2` (your trunk). `vtnet0` = management (called "LAN" in OPNsense) |

Syntax you'll need:

```yaml
name: acme1
topology:
  nodes:
    somenode:
      kind: linux
      image: nicolaka/netshoot
      exec:                       # shell commands run once, after the node starts
        - ip addr add 10.9.9.9/24 dev eth1
      env:                        # environment variables (srv-files uses these)
        KEY: value
  links:
    - endpoints: ["nodeA:eth1", "nodeB:eth1"]
```

Commands: `containerlab deploy -t acme1.clab.yml`, `containerlab inspect -t …`, `containerlab destroy -t … --cleanup`, `containerlab graph -t …`.

**Trap: every container gets a default route via eth0 (management).** If pc1 or srv-files keep it, their internet traffic goes straight out through Docker and **bypasses your firewall**. Delete it (`ip route del default`) before setting the real gateway. Not on isp: its eth0 *is* its way to the internet.

---

## 1. isp (Linux router + NAT): `docker exec -it clab-acme1-isp bash`

| Command | What it does |
|---|---|
| `ip addr add 203.0.113.1/30 dev eth1` | WAN side facing the firewall |
| `sysctl -w net.ipv4.ip_forward=1` | make it a router |
| `iptables -t nat -A POSTROUTING -o eth0 -j MASQUERADE` | NAT: everything leaving eth0 (towards your PC and the real internet) gets isp's eth0 address |
| `iptables -t nat -L -n -v` | show NAT rules + packet counters (do they increase?) |
| `ip route` | default via eth0 = the real internet. It needs **no** route to 10.1.x: the firewall already NATs them to 203.0.113.2 |
| `tcpdump -ni eth1` | watch what the firewall sends out |

---

## 2. fw (OPNsense)

**OPNsense has no config CLI like FortiOS/Cisco.** Three ways to configure it, all tested below on OPNsense 26.1.6 with an example zone (**VLAN 99, 10.99.99.0/24**: use your own values):

| Way | Use it for |
|---|---|
| **A. Console menu** (`ssh root@clab-acme1-fw` or `telnet clab-acme1-fw 5000`), root / opnsense | interfaces, VLANs, IPs, WAN gateway, first DHCP range, recovery |
| **B. REST API** (`curl`) | everything else: DHCP, routes, rules, logs, backups. This is "commands" and config as code |
| **C. Web GUI** `https://clab-acme1-fw` | seeing it all, renaming interfaces, learning. Every GUI page calls the same API |

Real vendor names you'll use in API calls: interfaces are `lan` (= management here), `wan`, `opt1`, `opt2`… (not your descriptions). Network keywords: `opt1` = OPT1's subnet, `opt1ip` = the firewall's address on OPT1.

**GUI access from your laptop:**
- Use **`https://172.20.20.2`** (or the `mgmt-ipv4` you pinned), not the name: `clab-<lab>-fw` also resolves to IPv6, and the GUI is only forwarded on IPv4.
- Once per fresh disk, set *System → Settings → Administration → Alternate Hostnames* = `172.20.20.2 clab-acme-fw`. Otherwise OPNsense says "*The HTTP_REFERER … does not match*" / DNS rebind attack, because it only knows itself as 10.0.0.15 and you arrive through port forwarding. Without GUI access: `ssh root@172.20.20.2`, then add `<althostnames>172.20.20.2 clab-acme-fw</althostnames>` inside `<webgui>` in `/conf/config.xml` and run `configctl webgui restart`.

### 2.0 Keep the config across destroy/deploy (persistent disk)

By default the VM disk lives inside the container, so `destroy` wipes your config. The fix is the same trick as the FortiGate: **bind-mount a disk file from the host** onto the path where vrnetlab keeps the VM's writable disk (`/OPNsense-26.1.6-overlay.qcow2`). Tested 2026-12-10.

This needs our patched image: the stock launcher re-runs its first-boot script on every boot, and that script blanks every `/24` in config.xml. Patch: `patches/vrnetlab-opnsense-persist.patch`, already built into `vrnetlab/opnsense:26.1.6`.

| Step | Command / YAML |
|---|---|
| Once: create an empty disk file (empty = "fresh, run first-boot setup") | `mkdir -p client1/fw-disk && touch client1/fw-disk/fw.qcow2` |
| In the fw node of your `.clab.yml` | `binds:` → `- fw-disk/fw.qcow2:/OPNsense-26.1.6-overlay.qcow2` (path is relative to the YAML file) |
| First deploy | ~1m40 (first-boot setup + 1 reboot). The file grows to ~20 MB |
| Later deploys | ~30 s, config is still there (log says `persistent disk … found: skipping bootstrap`) |
| **Start / stop the lab** ⚠ | `./lab.sh up` / `./lab.sh down`, never `containerlab destroy` by hand while the firewall runs |
| Export the config now | `./lab.sh save` → `configs/fw.xml` (do it after each important change) |
| Start over from factory | destroy, then `: > client1/fw-disk/fw.qcow2` (empty the file) |

**What `lab.sh` does:** `down` exports the config to `configs/fw.xml`, powers the firewall off cleanly, then destroys. `up` reuses the disk if it was shut down cleanly; otherwise it moves the disk aside (`fw-disk/fw-killed-*.qcow2`), starts a fresh one and loads `configs/fw.xml`. If you changed the root password: `FW_PASS=... ./lab.sh down`.

**Switch:** containerlab keeps the switch's saved config in `clab-<lab>/switch/` and prefers it over an edited `switch.conf`. Add `enforce-startup-config: true` to the switch node to always load `switch.conf` (then `write memory` changes don't survive a redeploy: copy them into the file).

**Why the clean stop:** a plain `destroy` kills the VM like pulling the power cord. FreeBSD loses its last writes, the disk gets corrupted (tested: `/etc/group` broken, boot hangs). `docker stop -t 60` presses the virtual power button. OPNsense halts in ~11 s, but Docker's default wait is 10 s, hence `-t 60`.

`*.qcow2` is gitignored, so the disk never goes to Git. Your Git copy is `configs/fw.xml` (B2).


### A. Console menu

```
  1) Assign interfaces      2) Set interface IP address     8) Shell
 10) Firewall log          11) Reload all services
```

**Create a VLAN and assign it (option 1)**: answers in order:
| Question | Answer |
|---|---|
| Configure LAGGs now? | `n` |
| Configure VLANs now? | `y` |
| Parent interface | `vtnet2` (the trunk) |
| VLAN tag | `99` |
| Parent interface (next VLAN) | another `vtnet2` + tag… or **Enter** when done |
| WAN interface | `vtnet1` |
| LAN interface | `vtnet0` (management: never change it) |
| Optional interface 1 | `vtnet2_vlan99` (VLAN devices are named `<parent>_vlan<tag>`) |
| Optional interface 2… | next VLAN, or **Enter** |
| Proceed? | `y` |

The VLANs become OPT1, OPT2… in the order you list them. Write down which is which.

**Give an interface its IP (option 2)**
| Question | Internal VLAN (e.g. OPT1) | WAN |
|---|---|---|
| Interface number | the OPT one | WAN |
| IPv4 via DHCP? | `n` | `n` |
| IPv4 address / bit count | `10.99.99.1` / `24` | `203.0.113.2` / `30` |
| Upstream gateway | **Enter** (none: it IS the gateway) | `203.0.113.1` |
| IPv6 questions | `n`, `n`, Enter | `n`, Enter |
| Enable DHCP server? (internal only) | `y`, range start / end (e.g. `.100` / `.200`) | n/a |
| HTTP instead of HTTPS? / new certificate? / restore GUI defaults? | `n` / `n` / `n` | same |

**Gotchas found while testing:**
1. **Add the management route (API, below) BEFORE giving the WAN its gateway**, or GUI/SSH die (replies leave through the WAN). Locked out? Serial console → `8` → `route add -net 172.20.20.0/24 10.0.0.2`.
2. After setting the WAN gateway, the default route is **not installed until you reload**: menu `11`, or API `routing/settings/reconfigure`. Check with `netstat -rn -f inet | grep default`.
3. Option 2's DHCP question sets the **range** but doesn't make Dnsmasq **listen** on the new interface: no lease until you add the interface (API below, or GUI Services → Dnsmasq DNS & DHCP → General → Interface).

### B. REST API

**One-time: create an API key.** GUI → System → Access → Users → edit `root` → *API keys* → **+**. Your browser downloads `apikey.txt` (`key=…` / `secret=…`). Move it to `~/homelab/client1/apikey.txt` (gitignored: it's a password).

```bash
# load the key and make a shortcut (run in each new terminal)
set -a; . ~/homelab/client1/apikey.txt; set +a
API="curl -sk -u $key:$secret -H Content-Type:application/json"
FW=https://clab-acme1-fw
$API $FW/api/core/firmware/status | head -c 100      # test: prints JSON = key works
```

Pattern: **change → apply**. A change is saved but does nothing until you call the matching `reconfigure`/`apply`.

| Task | Command |
|---|---|
| Management return route (do it first) | `$API -d '{"route":{"network":"172.20.20.0/24","gateway":"LAN_DHCP","descr":"mgmt return path"}}' $FW/api/routes/routes/addroute` |
| …apply | `$API -X POST -d '{}' $FW/api/routes/routes/reconfigure` |
| Install the default route after the WAN wizard | `$API -X POST -d '{}' $FW/api/routing/settings/reconfigure` |
| List gateways (WAN_GW Online?) | `$API $FW/api/routing/settings/search_gateway` |
| DHCP: listen on management + OPT1 (+ OPT2…) | `$API -d '{"dnsmasq":{"interface":"lan,opt1"}}' $FW/api/dnsmasq/settings/set` |
| …apply | `$API -X POST -d '{}' $FW/api/dnsmasq/service/reconfigure` |
| DHCP leases (who got which IP) | `$API $FW/api/dnsmasq/leases/search` |
| **Add a firewall rule** (example: OPT1 → firewall DNS, logged) | `$API -d '{"rule":{"enabled":"1","action":"pass","interface":"opt1","direction":"in","ipprotocol":"inet","protocol":"TCP/UDP","source_net":"opt1","destination_net":"opt1ip","destination_port":"53","log":"1","description":"R2 USERS -> fw DNS"}}' $FW/api/firewall/filter/add_rule` |
| Other values | `action`: `pass` / `block` / `reject`. `protocol`: `TCP`, `UDP`, `TCP/UDP`, `ICMP`, `any`. `source_net`/`destination_net`: `any`, `opt1`, `opt1ip`, or an IP/subnet like `10.99.98.10/32`. `destination_port`: `443`, `80`, `445`… |
| …apply the rules | `$API -X POST -d '{}' $FW/api/firewall/filter/apply` |
| List rules (with their uuid) | `$API $FW/api/firewall/filter/search_rule` |
| Delete a rule | `$API -X POST -d '{}' $FW/api/firewall/filter/del_rule/<uuid>`, then apply |
| Enable/disable a rule | `$API -X POST -d '{}' $FW/api/firewall/filter/toggle_rule/<uuid>`, then apply |
| Firewall log (last 200 lines, JSON) | `$API "$FW/api/diagnostics/firewall/log/?limit=200"` |
| **Backup = config as code** | `$API $FW/api/core/backup/download/this -o configs/fw.xml` (commit it to Git) |

Rule order: rules on an interface are checked **top to bottom, first match wins**, then the **default deny** (logged as "Default deny / state violation rule"). DHCP is allowed automatically on interfaces where Dnsmasq serves DHCP. Rules go on the interface where traffic **enters** (USERS → internet = a rule on USERS).

### B2. Push a whole config file (save → redeploy → push)

The whole OPNsense config is **one XML file: `/conf/config.xml`**. Interfaces, VLANs, IPs, DHCP, rules, routes and users are all in it. The GUI, the console menu and the API all just edit this file and then reload the services. So "pushing a config" means: **copy the file in, then tell OPNsense to reload.** (This is the FortiGate `lab.sh push` equivalent.) Tested on 26.1.6.

Containerlab can't load it at boot (`generic_vm` has no `startup-config` for OPNsense). Without the persistent disk (§2.0), `destroy` wipes it. Even with the persistent disk, keep a copy in Git: it gives you history and a way back if the disk breaks. The workflow is:

1. **Build it once** (console + API, sections A and B).
2. **Save it**: `scp root@clab-acme1-fw:/conf/config.xml configs/fw.xml`. Commit `configs/fw.xml`.
3. After each `destroy` / `deploy`: **push it back**:

| Step | Command (from the host) |
|---|---|
| Copy the file in | `scp configs/fw.xml root@clab-acme1-fw:/conf/config.xml` (password `opnsense`) |
| Apply everything (interfaces, VLANs, IPs, routes, DHCP, DNS, rules) | `ssh root@clab-acme1-fw /usr/local/etc/rc.reload_all` (~30 s; GUI/SSH may drop briefly) |
| Apply only firewall rules (after editing just `<filter>`) | `ssh root@clab-acme1-fw configctl filter reload` → prints `OK` |
| Last resort | `ssh root@clab-acme1-fw reboot` (boots from the new file) |
| Check | `ssh root@clab-acme1-fw hostname`; `ssh root@clab-acme1-fw pfctl -sr` |

To skip the password each time, run once per deploy: `ssh-copy-id root@clab-acme1-fw`.

You can **edit the XML by hand** too. Each rule is a `<rule>` block in `<filter>`, in order, so first match wins:

```xml
<rule>
  <type>block</type>                 <!-- pass / block / reject -->
  <interface>opt1</interface>        <!-- where traffic ENTERS -->
  <ipprotocol>inet</ipprotocol>
  <protocol>tcp</protocol>
  <descr>R6 SERVERS -> USERS blocked</descr>
  <log>1</log>
  <source><network>opt2</network></source>
  <destination><network>opt1</network></destination>
</rule>
```

Hand-editing is easy to get wrong. Safer: make the change in the GUI or API, then `scp` the file out and `git diff` to see what changed. That's how you learn the XML.

⚠ `config.xml` contains the root password hash and API key hashes. That's fine for a lab repo with lab passwords, but never commit a real client's file.

### C. GUI-only

| Task | Where |
|---|---|
| Rename OPT1 → USERS (description) | Interfaces → [OPT1] → Description. Do it: the logs become readable |
| First-login wizard | Skip it (we configure by console/API) |
| Live log view | Firewall → Log Files → Live View |
| WAN "Block private / bogon networks" | Interfaces → [WAN]. Both on by default; 203.0.113.0/24 counts as bogon. Fine for outbound; untick for inbound tests (Step 4) |

### Shell (menu `8`) diagnostics

Root's shell is csh: wrap commands using `2>&1` or `|&` in `sh -c '…'`.

| Command | Shows |
|---|---|
| `ifconfig vtnet2_vlan99` | VLAN interface: IP, `vlan: 99 … parent interface: vtnet2` |
| `netstat -rn -f inet` | routes: default via 203.0.113.1, 172.20.20.0/24 via 10.0.0.2 |
| `pfctl -sr \| grep vtnet2_vlan99` | the real pf rules generated for that interface |
| `pfctl -ss \| grep 10.99.99.` | state table: live connections |
| `tcpdump -ni vtnet2_vlan99` / `tcpdump -ni vtnet1` | packets on the VLAN / on the WAN |
| `grep 10.99.99.144 /var/log/filter/latest.log` | raw firewall log |
| `ping -S 10.99.99.1 203.0.113.1` | ping from a chosen interface address |


---

## 3. core (Arista cEOS, Cisco-like): `docker exec -it clab-acme1-core Cli`  (or `ssh admin@clab-acme1-core`, password `admin`)

```
enable
configure
vlan 10
   name USERS
interface Ethernet1
   description TRUNK-to-fw
   switchport mode trunk
   switchport trunk allowed vlan 10,20
interface Ethernet2
   description pc1
   switchport mode access
   switchport access vlan 10
end
write memory
```

| Command | What it shows |
|---|---|
| `show vlan brief` | VLANs and which ports are in them |
| `show interfaces trunk` | trunk ports and the VLANs they carry |
| `show interfaces status` | each port: connected?, VLAN, description |
| `show mac address-table` | which MAC was learned on which port/VLAN: proof the switch sees the PC |
| `show running-config` / `show running-config interfaces Ethernet1` | the config |
| `write memory` | saves to `clab-acme1/core/flash/startup-config` (kept until `destroy --cleanup`) |

Containerlab can load a switch config at deploy: `startup-config: configs/core.cfg` under the node. That's your config-as-code for the switch.
Note: `Ethernet1` only exists once a cable is plugged into containerlab `eth1`.

---

## 4. pc1 (staff PC): `docker exec -it clab-acme1-pc1 bash`

| Command | What it does |
|---|---|
| `ip route del default` | remove the management shortcut (see trap §0) |
| `udhcpc -i eth1` | ask for an address by DHCP. Installs IP + gateway. It can't rewrite DNS in a container (`mv: can't rename '/etc/resolv.conf…': Resource busy`, harmless) |
| `echo "nameserver 10.1.X.1" > /etc/resolv.conf` | so set DNS = the firewall by hand |
| `ip addr show eth1` / `ip route` / `cat /etc/resolv.conf` | what DHCP gave you |
| `ping -c2 10.1.X.1` | your gateway (fw) |
| `dig acme.com` / `dig @10.1.X.1 acme.com` | DNS through the firewall |
| `curl -sI https://example.com` | internet through fw → isp |
| `traceroute -n 1.1.1.1` | the path: fw, isp, your PC… |
| `nc -zv 10.1.Y.10 445` | is the file server's SMB port reachable? |
| `apk add samba-client` | installs `smbclient` (downloads through your firewall: a test in itself) |
| `smbclient -L //10.1.Y.10 -U samba%secret` | list the shares |
| `smbclient //10.1.Y.10/Shared -U samba%secret -c 'ls'` | open the share and list files |
| `nmap -Pn -p 22,80,139,445 10.1.Y.10` | which ports does the firewall let through? |

---

## 5. srv-files (Samba file server): `docker exec -it clab-acme1-srv-files sh`

The image configures itself from environment variables (defaults shown):
| env | Default | Meaning |
|---|---|---|
| `NAME` | `Shared` | share name: `\\server\Shared` |
| `USER` / `PASS` | `samba` / `secret` | SMB login |
| `RW` | `true` | read-write share |
Files live in `/shared`. Ports: TCP 445 (SMB), 139 (old NetBIOS).

| Command | What it does |
|---|---|
| `ip addr add …/24 dev eth1`, `ip route del default`, `ip route add default via …` | static IP + gateway = the firewall (servers are never DHCP) |
| `echo hello > /shared/test.txt` | put a file in the share |
| `netstat -tlnp` | is Samba listening on 445? |
| `tail -f /var/log/samba/*` | who connects |

---

## 6. Where to look when it doesn't work (bottom-up)
1. Cable: `containerlab inspect`, `show interfaces status` on core.
2. VLAN: `show vlan brief`, `show interfaces trunk`, `show mac address-table`.
3. IP: `ip addr` / `ifconfig vlan0.X`, ping the gateway.
4. Routing: `ip route` (is the default via eth0 still there?), `netstat -rn` on fw.
5. Firewall: Live View. Is the packet blocked? Which rule?
6. NAT: `iptables -t nat -L -n -v` on isp, Firewall → NAT on fw.
7. Service: `netstat -tlnp` on the server.
