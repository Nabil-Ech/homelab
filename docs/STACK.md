# The lab stack, explained simply

## The picture

```
 ┌──────────────── your Ubuntu PC ───────────────────────────────────────┐
 │  Linux kernel  (+ KVM = the kernel's built-in hypervisor)             │
 │                                                                       │
 │   Containerlab reads a YAML file and builds this:                     │
 │                                                                       │
 │   [pc1 container] ──cable── [fw1 container] ──cable── [srv1 container]│
 │     Alpine Linux              │                      nginx            │
 │                               └─ inside: QEMU runs the FortiGate VM   │
 └───────────────────────────────────────────────────────────────────────┘
```

| Tool | One-line job | Do you configure it? |
|---|---|---|
| **Docker** | Runs small isolated Linux "boxes" (containers) | No, Containerlab drives it |
| **Containerlab** | Creates the boxes **and the cables between them** from a YAML file | **Yes**: `*.clab.yml` |
| **QEMU** | A program that pretends to be a whole PC, so a full OS (with its own kernel) can boot | No, vrnetlab sets it up |
| **KVM** | Part of the Linux kernel that makes QEMU fast (uses the CPU's VT-x) | No, it just needs `/dev/kvm` |
| **vrnetlab** | Packs a VM (QEMU + disk) into a Docker image so Containerlab can use it | Only `make` once per image |
| **FortiGate (FortiOS)** | The firewall, delivered by Fortinet as a VM disk (`.qcow2`) | **Yes**: `configs/fw1.conf`, CLI, GUI |
| **Docker Compose** | Starts a group of containers that make up one *application* | Later (Wazuh, Stage 6) |

---

## Container vs VM: the one idea to remember

- A **container** shares your PC's Linux kernel. It's tiny (a few MB) and starts in under a second, but it can **only run Linux**.
- A **VM** brings **its own kernel**, on fake hardware made by QEMU. It's heavy (GB of RAM, minutes to boot), but it can run **any OS**: FortiOS, Windows…

**Rule:** use a container if the thing runs on Linux, and a VM only if it needs its own kernel.

---

## Each tool

### Docker
- **Image** = a template (`alpine:3.20`, `nginx:alpine`). **Container** = a running copy of the image.
- Each container gets its own network stack: interfaces, routing table, firewall. To the network, it looks like a separate machine.
- `docker exec -it <name> sh` opens a shell "on" that machine.

### Containerlab
- An orchestrator, **not** a hypervisor. It reads `*.clab.yml`:
  - `nodes:` → asks Docker to start each container.
  - `links:` → creates one **veth pair** (a virtual Ethernet cable) per line and plugs one end into each node (`eth1`, `eth2`…).
  - `exec:` → runs your commands inside the node after it starts (set IPs, routes).
- Every node also gets `eth0` on a management network (`clab`, 172.20.20.0/24). That's how you reach the nodes from your PC.
- **Cables and `exec:` only happen during `deploy`.** If Docker restarts a container, the cables are gone. Fix: `containerlab deploy --reconfigure`.
- Alternatives: **GNS3 / EVE-NG** do the same with a drag-and-drop GUI, but mostly with full VMs, a separate VM or OS to install, and project files that are hard to keep in Git. Containerlab = **lab as code**: the YAML *is* the lab.

### QEMU and qcow2
- QEMU = software that emulates a whole computer (CPU, RAM, disk, network cards).
- **qcow2** = QEMU's virtual-disk file. Fortinet ships FortiGate-VM as `fortios.qcow2`: a hard disk with FortiOS already installed.
- `qemu-img` (package `qemu-utils`) inspects and converts these disk files.

### KVM
- A module of the Linux kernel. It lets QEMU run the VM's code directly on your CPU (VT-x), so it's fast instead of emulated.
- **KVM makes your Ubuntu a hypervisor.** That's why there's no need for VMware or VirtualBox: they would duplicate it and often conflict with it.

### vrnetlab: how a VM becomes a "container"
1. Fortinet gives you `fortios.qcow2` (the VM's disk).
2. `make` in `vrnetlab/fortinet/fortigate/` builds a Docker image containing a small Linux, QEMU, the qcow2 and a Python launcher → `vrnetlab/vr-fortios:X.Y.Z`.
3. Containerlab starts that image like any other node.

```
┌─ host ── Linux kernel #1 (+KVM) ───────────────────────────────┐
│  ┌─ container clab-acme0b-fw1 (no kernel of its own) ────────┐ │
│  │  process: qemu-system-x86_64  (normal program, kernel #1) │ │
│  │     └─ virtual PC ─ FortiOS ── kernel #2 (its own)        │ │
│  │          port1   port2   port3                            │ │
│  │  eth0 ────┘       │       │      QEMU connects each       │ │
│  │  eth1 ────────────┘       │      container ethN to a      │ │
│  │  eth2 ────────────────────┘      VM port(N+1)             │ │
│  └───────────────────────────────────────────────────────────┘ │
└────────────────────────────────────────────────────────────────┘
```
- FortiOS does **not** run on the Linux kernel. Only QEMU does, and FortiOS runs on QEMU's fake hardware.
- The container exists only so Containerlab can plug cables into it and treat it like any other node.
- That's the origin of **`ethN` = `port(N+1)`**: eth0 = port1 (management), eth1 = port2, eth2 = port3.

### Docker Compose
- One YAML file (`docker-compose.yml`) listing the containers of an *application*. `docker compose up -d` starts them all.
- It can't draw point-to-point cables (every container just joins a shared network). That's why it's used for Wazuh, not for the network lab.

---

## Why this stack, and not…

| Alternative | Why not here |
|---|---|
| Everything as VMs (VirtualBox, VMware, virt-manager) | 0.5–2 GB RAM and about a minute of boot per node. 15 nodes = out of RAM. Cables are clicked by hand, nothing in Git |
| Another hypervisor | KVM is already in your kernel |
| EVE-NG / GNS3 | They work, but they're heavier, GUI-first and hard to version. Containerlab is the modern "network as code" approach |
| **Containerlab + containers + a VM only where needed** | Light, fast, the whole lab is a text file, one command to rebuild |
