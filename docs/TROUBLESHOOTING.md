# Troubleshooting toolbox

How to see what's running, get into each node, and find where traffic dies.
Examples use lab `acme0a`. Containers are named `clab-<lab>-<node>`, e.g. `clab-acme0a-pc1`.

---

## 0. The method: go bottom-up, one layer at a time

When "pc1 can't reach srv1", don't guess. Check each layer in order and stop at the first one that fails:

| # | Question | Tool |
|---|---|---|
| 1 | Is the node running? | `containerlab inspect`, `docker ps` |
| 2 | Is the cable there and the interface UP? | `ip link` (inside the node) |
| 3 | Does the interface have the right IP? | `ip addr` |
| 4 | Does it know the neighbour's MAC (ARP)? | `ip neigh` |
| 5 | Does it have a route to the destination **and back**? | `ip route` (on every hop) |
| 6 | Does the router forward / does the firewall allow it? | `ip_forward`, firewall policy, `diagnose debug flow` |
| 7 | Is the service listening? | `netstat -tlnp`, `wget` |
| 8 | Where exactly do packets disappear? | `tcpdump` on each hop, one hop after the other |

**Golden trick:** run `tcpdump` on each hop along the path. The last place you **see** the packet is just before the problem.

---

## 1. Is it running? (host side)

### Containerlab
| Command | Shows |
|---|---|
| `containerlab inspect -t my-0a.clab.yml` | Nodes of that lab: name, image, **state**, management IP |
| `containerlab inspect --all` | Every running lab on the machine |
| `containerlab inspect -t my-0a.clab.yml --details` | Full detail (JSON): ports, labels, interfaces |
| `containerlab graph -t my-0a.clab.yml` | Topology drawn in the browser (http://localhost:50080) |
| `containerlab deploy -t my-0a.clab.yml --log-level debug` | Deploy with every step printed: use it when deploy fails |
| `containerlab deploy -t my-0a.clab.yml --reconfigure` | Rebuild from scratch (fixes lost cables after a restart or reboot) |

### Docker
| Command | Shows |
|---|---|
| `docker ps` | Running containers (name, image, uptime) |
| `docker ps -a` | Also stopped or crashed ones (`Exited (1)` = crashed) |
| `docker logs clab-acme0a-srv1` | What the container printed (nginx errors, FortiGate boot) |
| `docker logs -f clab-acme0b-fw1` | Follow live (Ctrl+C to stop). **Use it to watch FortiGate boot** |
| `docker stats` | Live CPU / RAM per container (Ctrl+C) |
| `docker inspect clab-acme0a-pc1` | Everything about a container (JSON): IPs, mounts, state |
| `docker inspect -f '{{.State.Status}}' clab-acme0a-pc1` | Just its state: running / exited |
| `docker images` | Images on disk (alpine, nginx, vr-fortios…) |
| `docker network ls` | Docker networks (`clab` = the management network) |
| `docker network inspect clab` | Which container has which management IP |
| `docker system df` | Disk used by images and containers |

### Docker Compose (later, Wazuh): run inside the folder holding `docker-compose.yml`
| Command | Does |
|---|---|
| `docker compose config` | Checks the YAML and prints it resolved: **first thing to run when it won't start** |
| `docker compose up -d` | Starts all services in the background |
| `docker compose ps` | State of each service |
| `docker compose logs -f <service>` | Logs of one service |
| `docker compose exec <service> sh` | Shell inside a service |
| `docker compose restart <service>` | Restarts one service |
| `docker compose down` | Stops and removes everything (add `-v` to also delete the data volumes) |

### Host-level view of the lab network
| Command | Shows |
|---|---|
| `ip link \| grep -i veth` | The host ends of the management cables |
| `sudo ip netns list` | Containerlab registers each node's network namespace here |
| `sudo ip netns exec clab-acme0a-fw ip addr` | Runs a host tool **inside** a node's network: works even if the image has no tools |
| `cat /etc/hosts \| grep clab` | Containerlab adds node names here, so `ping clab-acme0a-srv1` works from the host |

---

## 2. How to get into each node

| Node | CLI | GUI / other |
|---|---|---|
| **pc1** (Alpine) | `docker exec -it clab-acme0a-pc1 sh` | none |
| **fw** (Alpine router, 0a) | `docker exec -it clab-acme0a-fw sh` | none |
| **srv1** (nginx) | `docker exec -it clab-acme0a-srv1 sh` | Web page: from your PC, `curl http://clab-acme0a-srv1` or open that URL in Firefox (via management `eth0`) |
| **fw1** (FortiGate, 0b) | `ssh admin@clab-acme0b-fw1` (password `admin`) | GUI: `https://clab-acme0b-fw1` (accept the certificate warning) |
| fw1 **serial console** | `telnet clab-acme0b-fw1 5000` (quit: Ctrl+] then `quit`) | Works even if the network config is broken. It's the "console cable" |

Notes:
- Alpine has `sh`, not `bash`. Leave a shell with `exit` or Ctrl+D.
- Run one command without entering: `docker exec clab-acme0a-pc1 ip route`.
- Missing tool inside Alpine? Install it: `apk add tcpdump curl bind-tools iperf3` (it uses the internet through `eth0`).

---

## 3. Inside a Linux node (pc1, fw, srv1)

| Layer | Command | What to look for |
|---|---|---|
| Link | `ip link` | `state UP` on eth1/eth2. Missing interface = cable not created (redeploy) |
| IP | `ip addr` | Correct IP and mask on the right interface |
| ARP | `ip neigh` | `REACHABLE` / `STALE` = OK. `FAILED` / `INCOMPLETE` = no answer from that IP at L2 |
| Route | `ip route` | A route for the destination **network**; check the return route on the other side too |
| Route test | `ip route get 10.0.20.10` | Which interface and gateway the kernel would use |
| Forwarding | `cat /proc/sys/net/ipv4/ip_forward` | Must be `1` on a router |
| Reachability | `ping -c3 10.0.20.10` | Reply = L3 OK both ways |
| Path | `traceroute 10.0.20.10` | Each hop. Where it stops = the problem hop |
| Service | `wget -qO- -T3 http://10.0.20.10` | HTML = the web server answers |
| Port test | `nc -zv 10.0.20.10 80` | `open` / `refused` (nothing listening) / timeout (filtered or no route) |
| Listening ports | `netstat -tlnp` | On srv1, you should see `:80` owned by nginx |
| Capture | `tcpdump -ni eth1` | Live packets. Filters: `icmp`, `port 80`, `host 10.0.10.10`, `arp` |
| Linux firewall (later) | `iptables -L -n -v` / `nft list ruleset` | Rules and their hit counters |

### Wireshark on a lab cable (from your PC)
```
sudo ip netns exec clab-acme0a-fw tcpdump -U -nni eth1 -w - | wireshark -k -i -
```
This captures fw's eth1 inside the node's namespace and streams it live into Wireshark on your desktop. Install it first with `sudo apt install wireshark`.

---

## 4. FortiGate (Stage 0b)

| Purpose | Command (FortiOS CLI) |
|---|---|
| Version, licence, mode | `get system status` |
| Interfaces: IP, up/down | `get system interface physical` |
| Routing table | `get router info routing-table all` |
| ARP table | `get system arp` |
| Your config | `show system interface` / `show firewall policy` (`show full-configuration` = with defaults) |
| Ping **from** the firewall | `execute ping 10.0.20.10` |
| Capture | `diagnose sniffer packet any 'icmp' 4` (Ctrl+C to stop) |
| Sessions (stateful table) | `diagnose sys session list` |
| CPU / RAM | `get system performance status` |
| Traffic logs | `execute log filter category traffic` then `execute log display` |
| Licence state | `get system status` (look at the License line), `diagnose debug vm-print-license` |

**`debug flow`, the most useful FortiGate tool.** It tells you *why* a packet was accepted or dropped (route, policy ID, "denied by forward policy check"…):
```
diagnose debug reset
diagnose debug flow filter addr 10.0.20.10
diagnose debug flow show function-name enable
diagnose debug flow trace start 10
diagnose debug enable
   ... now ping from pc1 ...
diagnose debug disable
```

Boot problems: `docker logs -f clab-acme0b-fw1` (the vrnetlab launcher prints each step), or the serial console on port 5000.

---

## 5. Common symptoms → likely cause

| Symptom | Likely cause | Check |
|---|---|---|
| `deploy` error: `yaml: line N` | Indentation (tab, or wrong number of spaces) | Line N; use 2 spaces, never tabs |
| `deploy` error: image not found | Wrong image name or tag | `docker images` |
| Node `exited` in `inspect` | Container crashed | `docker logs <name>` |
| No eth1 inside the node | Cables not created (restart / reboot) | `deploy --reconfigure` |
| Ping gateway OK, far side fails | Router not forwarding, or no route | `ip_forward`, `ip route` on fw |
| Ping reaches srv1 (seen in tcpdump) but no reply | No **return** route on srv1 | `ip route` on srv1 |
| `ip neigh` shows FAILED | Wrong IP or subnet, or the link is down | `ip addr` on both ends |
| Ping OK, HTTP fails | Service down, or firewall allows ICMP only | `netstat -tlnp` on srv1, firewall policy |
| FortiGate: ping through fails | No policy, or wrong interface in the policy | `diagnose debug flow` |
| FortiGate: can't ping the firewall itself | `allowaccess ping` missing on that port | `show system interface` |
| Everything slow or the PC freezes | RAM full (two heavy labs at once) | `docker stats`, `free -h` |
