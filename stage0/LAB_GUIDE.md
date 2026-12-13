# Stage 0a: build it yourself

**Mission:** "I need a reproducible lab: a user PC reaches a web server through a router."
**Rule:** write the files yourself. `0a-linux.clab.yml` is the **answer key**: only look at it if you're stuck.
Background on the tools: `../docs/STACK.md`. When something doesn't work: `../docs/TROUBLESHOOTING.md`.

---

## 1. The topology (draw this on paper first)

```
        USERS zone                                   SERVERS zone
       10.0.10.0/24                                  10.0.20.0/24

  ┌────────────┐  cable 1   ┌──────────────────┐  cable 2  ┌────────────┐
  │    pc1     │eth1    eth1│        fw        │eth2   eth1│    srv1    │
  │ 10.0.10.10 ├────────────┤ 10.0.10.1        │           │ 10.0.20.10 │
  │  (alpine)  │            │        10.0.20.1 ├───────────┤  (nginx)   │
  └─────┬──────┘            └────────┬─────────┘           └─────┬──────┘
        │eth0                        │eth0                       │eth0
  ──────┴────────────────────────────┴───────────────────────────┴──────
          management network "clab" 172.20.20.0/24 (made by Containerlab)
```

### IP plan

| Node | Interface | IP | Gateway / route | Role |
|---|---|---|---|---|
| pc1 | eth1 | 10.0.10.10/24 | 10.0.20.0/24 via 10.0.10.1 | user PC |
| fw | eth1 | 10.0.10.1/24 | (directly connected) | gateway of USERS |
| fw | eth2 | 10.0.20.1/24 | (directly connected) | gateway of SERVERS |
| srv1 | eth1 | 10.0.20.10/24 | 10.0.10.0/24 via 10.0.20.1 | web server (port 80) |

**Questions to answer before building:**
- Why does srv1 need a route back to 10.0.10.0/24?
- What must `fw` do so that it **forwards** packets between interfaces instead of dropping them?
- Why don't we touch eth0?

---

## 2. Where each thing is configured

| What | Where | How |
|---|---|---|
| Which nodes exist, which image | `*.clab.yml` → `nodes:` | `kind: linux`, `image: alpine:3.20` |
| The cables | `*.clab.yml` → `links:` | `endpoints: ["pc1:eth1", "fw:eth1"]` |
| IPs and routes of Linux nodes | `*.clab.yml` → `exec:` under each node | `ip addr add …`, `ip route add …` |
| Turning a Linux box into a router | `exec:` on fw | `sysctl -w net.ipv4.ip_forward=1` |
| Web server | nothing: the `nginx:alpine` image serves on port 80 by itself | |
| FortiGate (Stage 0b) | `configs/fw1.conf` (applied at boot) + CLI over SSH + web GUI | see §7 |
| Docker / QEMU / KVM | nothing to configure | Containerlab and vrnetlab drive them |

`exec:` commands run **once, at deploy**. Anything you type by hand inside a node is lost at `destroy`. Only what's in the YAML survives. That's what "lab as code" means.

---

## 3. Write the file

Create `stage0/my-0a.clab.yml`. Build it in this order:

```yaml
name: acme0a          # keep this name: test.sh looks for clab-acme0a-<node>

topology:
  nodes:
    pc1:
      kind: linux
      image: alpine:3.20
      # exec: ...      <- step 3: IP + route
    fw:
      # ...            <- step 1: kind, image
      # exec: ...      <- step 3: forwarding + 2 IPs
    srv1:
      # ...            <- image nginx:alpine
      # exec: ...

  links:
    # step 2: two cables, as in the drawing
```

Useful syntax:
```yaml
      exec:
        - ip addr add 10.0.10.10/24 dev eth1
        - ip route add 10.0.20.0/24 via 10.0.10.1
```

---

## 4. Run it

Run these from `~/homelab/stage0`. No sudo is needed: you're in the `clab_admins` group.

| Command | What it does |
|---|---|
| `containerlab deploy -t my-0a.clab.yml` | Creates the `clab` management network, starts the 3 containers, plugs in the veth cables, runs `exec:` |
| `containerlab inspect -t my-0a.clab.yml` | Table of nodes: name, image, state, management IP |
| `containerlab graph -t my-0a.clab.yml` | Draws your topology in a browser (http://localhost:50080). Ctrl+C to stop |
| `docker exec -it clab-acme0a-pc1 sh` | Opens a shell on pc1. `exit` to leave |
| `./test.sh acme0a` | Automated proof: 3 checks, PASS/FAIL |
| `containerlab destroy -t my-0a.clab.yml --cleanup` | Removes containers and cables; `--cleanup` also deletes the `clab-acme0a/` run folder |
| `containerlab deploy -t my-0a.clab.yml --reconfigure` | destroy + deploy in one go (use it after a reboot) |

---

## 5. Look around (inside the nodes)

On pc1 (`docker exec -it clab-acme0a-pc1 sh`):
```sh
ip addr                    # eth0 = management, eth1 = your lab cable
ip route                   # default via eth0, plus your 10.0.20.0/24 via 10.0.10.1
ping -c2 10.0.10.1         # 1 hop: the gateway
ping -c2 10.0.20.10        # through the router
wget -qO- 10.0.20.10       # HTTP: should print the nginx welcome page
traceroute 10.0.20.10      # shows the hop through 10.0.10.1
ip neigh                   # ARP table: the MAC learned for 10.0.10.1
```

Watch packets cross the router. On fw:
```sh
apk add tcpdump            # installs tcpdump (internet via eth0)
tcpdump -ni eth2 icmp      # then ping srv1 from pc1 in another terminal
```

---

## 6. Break it (predict first, then check)

For each one, **write your prediction**, run it, check, then fix it (or redeploy).

| # | Break | Where | Prediction to make |
|---|---|---|---|
| 1 | `sysctl -w net.ipv4.ip_forward=0` | fw | Can pc1 still ping 10.0.10.1? And 10.0.20.10? |
| 2 | `ip route del 10.0.10.0/24` | srv1 | Does the ping *reach* srv1? (tcpdump on srv1 eth1) Why no reply? |
| 3 | `ip link set eth2 down` | fw | Which checks of `test.sh` fail, which still pass? |
| 4 | Change pc1's IP to 10.0.11.10/24 | pc1 | What happens to ARP for 10.0.10.1? |
| 5 | `docker restart clab-acme0a-pc1` | host | Look at `ip addr` on pc1: where did eth1 go? |

Break #5 is exactly what happened to your first lab: the cables only exist because of `deploy`.

**Proof of reproducibility:** `destroy`, then `deploy`, then `./test.sh acme0a` → all PASS.

---

## 7. Stage 0b (later, once the FortiGate image is built)

Write `stage0/my-0b.clab.yml` yourself: copy your working `my-0a.clab.yml`, set `name: acme0b`, rename `fw` to `fw1`, then change what the table below says. Same drawing, only the firewall changes:

| Linux fw | FortiGate fw1 |
|---|---|
| `kind: linux` | `kind: fortinet_fortigate`, `image: vrnetlab/vr-fortios:7.4.x` |
| eth1 / eth2 | port2 / port3 (eth0 = port1 = management) |
| IPs in `exec:` | IPs in `configs/fw1.conf` → `config system interface` |
| forwards **everything** (`ip_forward=1`) | forwards **only what a policy allows** (`config firewall policy`), and denies everything else |

### The FortiGate workflow: config as code (`./lab.sh`)

```
configs/fw1.conf  (Git, the ONLY thing you edit)
backup/fw1-BASELINE-licensed.qcow2  (licence + mgmt + SSH key, never modified)

./lab.sh up     copy baseline -> fw-disk/fw1.qcow2, deploy, wait for boot, push fw1.conf, wait, test   (~1 min)
./lab.sh push   re-push fw1.conf to the running FortiGate (seconds)
./lab.sh test   ./test.sh acme0b
./lab.sh status nodes + licence
./lab.sh down   destroy (the baseline is never touched)
```

- **Edit → push → test:** change `fw1.conf`, run `./lab.sh push`, then `./lab.sh test`.
- **Start clean:** `./lab.sh up`. Everything not in `fw1.conf` disappears (FortiOS `set` never deletes an object you removed from the file, so a fresh disk is the clean way).
- **Typos are caught:** FortiOS prints `Command parse error` and `lab.sh` stops with `PUSH FAILED`.
- **Learning a new feature:** try it live first (CLI: `ssh clab-acme0b-fw`, no password thanks to your SSH key; GUI: `https://clab-acme0b-fw`, admin/admin), then copy the result into the file: `ssh clab-acme0b-fw "show firewall policy"`.
- **Never** restart the fw container by hand, and **never** modify or delete `backup/fw1-BASELINE-licensed.qcow2`.

Boot takes about 1 minute. Follow it with `docker logs -f clab-acme0b-fw`.

---

## 8. Done when
- [ ] `my-0a.clab.yml` written without copying the answer key
- [ ] `./test.sh acme0a` → 3 PASS
- [ ] the 5 breaks predicted, observed, and explained
- [ ] destroy → deploy → test passes again
- [ ] `NOTES.md`: 10 lines covering what you built, why each line is in the YAML, and what each break taught you
