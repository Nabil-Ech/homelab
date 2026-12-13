# Stage 0: how it works

## 1. The layers (bottom to top)

```
 FortiOS / Alpine / nginx            <- the network devices you configure (what you learn)
 vrnetlab                            <- puts a VM (FortiGate) inside a Docker container
 Containerlab                        <- reads the .clab.yml: creates nodes + cables
 Docker                              <- runs each node as an isolated container
 Linux kernel: namespaces, veth, KVM <- the real mechanisms underneath
```

- **Linux network namespace:** each container gets its own interfaces, routing table and firewall, as if it were a separate machine.
- **veth pair:** a virtual cable with two ends. Whatever goes in one end comes out the other. Containerlab creates one veth pair per line in `links:`.
- **KVM:** the hypervisor built into the Linux kernel. QEMU uses it to run the FortiGate VM at near-native speed.
- **Docker:** starts containers from images (alpine, nginx, vr-fortios).
- **Containerlab:** builds the lab from the YAML file. It creates a management network (`clab`, 172.20.20.0/24 by default) where every node gets `eth0`. It starts the containers, wires the `eth1`, `eth2`… interfaces with veth pairs, then runs each node's `exec` commands.
- **vrnetlab:** a container that runs QEMU, with the FortiGate VM inside it. It connects the container's `ethN` to the VM's `port(N+1)`. A Python launcher logs into the VM over its serial console, sets the admin account and the management IP, then applies your startup config.

## 2. What was done on this machine

1. **Checked the machine:**
   - Docker 29 is installed and you're in the `docker` group.
   - **Docker Compose is missing.**
   - **Containerlab is missing.**
   - `/dev/kvm` is usable.
   - 31 GB RAM.
   - **Disk is 100% full (70 GB in the Trash).**
2. **Cloned `srl-labs/vrnetlab`** into `~/homelab/vrnetlab`, then read the FortiGate and OPNsense READMEs and Makefiles. That's where these facts come from:
   - The disk image must be named `fortios-vX.Y.Z.qcow2`. Running `make` builds the Docker image `vrnetlab/vr-fortios:X.Y.Z`.
   - Containerlab's `eth1` becomes FortiGate `port2`. `port1` is the management port.
   - FortiOS 7.4.12 is a tested version.
   - OPNsense also works, through `kind: generic_vm`.
3. **Created the `~/homelab` Git repo** with the files below, and made one commit.

| File | Role |
|---|---|
| `stage0/0a-linux.clab.yml` | Lab with 3 Linux containers: pc1, a Linux router, srv1 |
| ~~`stage0/0b-fortigate.clab.yml`~~ | Deleted on purpose: you write `my-0b.clab.yml` yourself (see `LAB_GUIDE.md` §7) |
| `stage0/configs/fw1.conf` | The FortiGate config applied at boot |
| `stage0/test.sh` | The automated proof (PASS/FAIL) |
| `.gitignore` | Keeps vrnetlab, disk images, licences and run folders out of Git |

## 3. Stage 0a, line by line

```yaml
name: acme0a                 # lab name -> containers are called clab-acme0a-<node>
topology:
  nodes:
    fw:
      kind: linux            # a plain Linux container
      image: alpine:3.20     # 8 MB Linux image
      exec:
        - sysctl -w net.ipv4.ip_forward=1     # allow forwarding packets between interfaces = act as a ROUTER
        - ip addr add 10.0.10.1/24 dev eth1   # gateway of the USERS subnet
        - ip addr add 10.0.20.1/24 dev eth2   # gateway of the SERVERS subnet
    pc1:
      exec:
        - ip addr add 10.0.10.10/24 dev eth1
        - ip route add 10.0.20.0/24 via 10.0.10.1   # to reach the servers, go through fw
    srv1:
      image: nginx:alpine    # starts a web server on port 80 automatically
      exec:
        - ip addr add 10.0.20.10/24 dev eth1
        - ip route add 10.0.10.0/24 via 10.0.20.1   # RETURN route: without it, replies are lost
  links:
    - endpoints: ["pc1:eth1", "fw:eth1"]    # cable 1
    - endpoints: ["fw:eth2", "srv1:eth1"]   # cable 2
```

**Why a specific route and not a default route:** `eth0` (management) already holds the default route to the internet. Replacing it would cut access to the container. In Stage 1 the firewall becomes the real default gateway and the management traffic moves into its own VRF.

**Path of `ping 10.0.20.10` from pc1:**
1. pc1 looks up its routing table: 10.0.20.0/24 goes via 10.0.10.1 on eth1. It sends an ARP request for 10.0.10.1 and gets fw's MAC address.
2. fw receives the packet on eth1. `ip_forward=1` lets it forward. 10.0.20.0/24 is directly connected on eth2, so it sends an ARP request for 10.0.20.10 and forwards the packet.
3. srv1 replies. Its route 10.0.10.0/24 via 10.0.20.1 sends the reply back through fw to pc1.

**Break it (`ip link set eth2 down` on fw):** the connected route 10.0.20.0/24 disappears from fw, so pc1→srv1 fails. pc1→10.0.10.1 still works because eth1 is still up.

## 4. Stage 0b: what changes with the FortiGate

- `kind: fortinet_fortigate`: Containerlab starts the vrnetlab image. QEMU/KVM boots FortiOS (2–5 minutes). The launcher logs in on the serial console, sets admin/admin and the management IP on port1, then applies `fw1.conf`.
- `fw1.conf`:
  - `config system interface` → port2 = USERS 10.0.10.1/24, port3 = SERVERS 10.0.20.1/24.
  - `set allowaccess ping` = the firewall **itself** answers ping on that interface. This is management access *to* the firewall, not traffic *through* it.
  - `config firewall policy` → policy 1: from port2 to port3, any address, only the PING and HTTP services, accept, log everything.
  - Implicit rule (policy 0, invisible): **everything else is denied**.
- **The key concept here, stateful filtering:** pc1→srv1 is allowed by policy 1. srv1's reply goes back without any rule because the firewall recognises a known session in its session table. But **srv1 starting a ping to pc1** is a new session with no policy, so it's blocked. That's what the fourth check in `test.sh` verifies.
- **Licence:** FortiOS 7.2 and later needs a licence. The free permanent trial is activated from the GUI with a FortiCloud account. It's limited to 1 CPU, 2 GB RAM and low encryption only, and possibly a few interfaces, policies and routes (to test).

## 5. The commands

| Command | What it does |
|---|---|
| `df -h /` | Shows free space on the disk |
| `gio trash --empty` | Empties the Trash (deletes permanently) |
| `bash -c "$(curl -sL https://get.containerlab.dev)"` | Downloads Containerlab's install script, which downloads the `.deb` package and installs it with `sudo apt` |
| `sudo apt install docker-compose-v2 qemu-utils` | Docker Compose plugin (`docker compose`) for Wazuh later. `qemu-img` to convert disk images (OPNsense) |
| `containerlab deploy -t X.clab.yml` | Builds the lab. Needs root because it creates namespaces and veth pairs |
| `containerlab inspect -t X.clab.yml` | Lists the nodes, their state and management IPs |
| `containerlab destroy -t X.clab.yml` | Deletes the containers and the cables |
| `docker exec <container> <cmd>` | Runs a command inside a node (that's how `test.sh` "logs in" to pc1) |
| `make` (in vrnetlab/fortinet/fortigate) | Copies the qcow2 and the Python launcher into a build folder and runs `docker build` → image `vrnetlab/vr-fortios:X.Y.Z` |
| `./test.sh acme0a` | Runs ping and HTTP checks with `docker exec` and compares each result with what's expected |
