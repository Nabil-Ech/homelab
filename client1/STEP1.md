# Step 1: the foundation

**Mission:** "Staff PCs get an address automatically, reach the internet and the file server. Nothing else."

Command reference for every node: `COMMANDS.md`.

## 0. What the client wants (requirements)

This is what you're building towards. Each requirement becomes flows in your matrix and checks in `test.sh`.

| # | Requirement (client's words) | So, in network terms |
|---|---|---|
| R1 | "A new PC must work when plugged in, without IT" | USERS get IP, gateway and DNS by **DHCP** |
| R2 | "Staff need the web" | USERS → Internet, **web only** (HTTP/HTTPS) + DNS |
| R3 | "Everyone uses the shared drive" | **YES: USERS → file server, but only on SMB.** Not SSH, not anything else on that server |
| R4 | "Servers must get security updates" | SERVERS → Internet, web only |
| R5 | "Nobody from the internet gets in" | Internet → inside: everything blocked |
| R6 | "If a server is hacked, it must not spread to the PCs" | SERVERS → USERS: blocked. (The file server *answers* PCs, it never *starts* a connection to them; stateful rules handle replies) |
| R7 | "Only IT manages the network" | USERS → firewall GUI/SSH: blocked (IT gets its own zone in Step 2) |
| R8 | "If someone tries something forbidden, we want to know" | blocked attempts are **logged** |

The **principle** behind all of it: **least privilege**. Default deny; open only what a business need justifies, and write the need next to each rule.

## 1. Topology

```
            real internet (through your PC)
                     │
               ┌─────┴─────┐
               │    isp    │  plays the internet provider (Linux router, does NAT)
               └─────┬─────┘
                     │ WAN link 203.0.113.0/30   (fw = .2, isp = .1)
               ┌─────┴─────┐
               │    fw     │  OPNsense: gateway of every VLAN, DHCP, DNS, firewall rules
               └─────┬─────┘
                     │ TRUNK: carries USERS + SERVERS, tagged
               ┌─────┴─────┐
               │   core    │  Arista cEOS: layer 2 only, no routing
               └──┬─────┬──┘
     access port  │     │  access port
          USERS   │     │   SERVERS
             ┌────┴─┐ ┌─┴─────────┐
             │ pc1  │ │ srv-files │  Samba file server
             └──────┘ └───────────┘
```

## 2. Concepts you need (and only these)

| Concept | Plain explanation |
|---|---|
| **VLAN** | One physical switch split into several separate switches. A PC in VLAN 10 can't even send an ARP to a PC in VLAN 20: to cross, traffic must go through a router, here the firewall, which applies its rules |
| **Access port** | Switch port for **one** device in **one** VLAN. The PC knows nothing about VLANs |
| **Trunk port** | Port carrying **several** VLANs on one cable. Each frame gets a **802.1Q tag** (the VLAN number) so the other end knows which VLAN it belongs to. Used between switch ↔ switch and switch ↔ firewall |
| **Router on a stick** | The firewall has **one** cable to the switch (the trunk) and one **VLAN interface** per VLAN on it, each with an IP: the **gateway** of that VLAN |
| **Gateway** | The address a PC sends to when the destination is outside its own subnet. Here always the firewall's VLAN interface (convention: `.1`) |
| **DHCP** | The PC shouts "I need an address", the firewall answers: IP, mask, gateway, DNS. In real companies, PCs are DHCP; servers are **static** (they must not move) |
| **DNS** | Turns names (`files.acme.local`) into IPs. The firewall answers DNS for the PCs and forwards internet names upstream |
| **NAT (outbound)** | Your internal 10.x addresses don't exist on the internet; the firewall rewrites them to its WAN IP on the way out |
| **Stateful rule** | You allow USERS → file server on TCP 445; the **reply** is allowed automatically. Rules are written for the side that **starts** the connection |
| **SMB (TCP 445)** | The Windows file-sharing protocol (`\\server\share`). Samba speaks it too |

## 3. Your design (write it in `client1/DESIGN.md`)

**a) IP plan.** Industry convention: **third octet = VLAN ID**, gateway = `.1`. Fill in:

| Zone | VLAN ID | Subnet | Gateway (fw) | DHCP range | Static IPs |
|---|---|---|---|---|---|
| USERS | ? | 10.1.?.0/24 | ? | ? | none |
| SERVERS | ? | 10.1.?.0/24 | ? | none (why?) | srv-files = ? |

Questions to answer in the file:
- Why don't servers use DHCP?
- How many PCs fit in a /24? Is that enough for 250 people in one USERS VLAN? (Think about it; we'll split later anyway.)

**b) Flow matrix for step 1.** One line per allowed flow. Everything not listed is denied.

| # | Source | Destination | Protocol / port | Why |
|---|---|---|---|---|
| 1 | USERS | fw (DNS) | ? | |
| 2 | USERS | srv-files | ? | |
| 3 | USERS | Internet | ? | |
| 4 | SERVERS | Internet | ? | (hint: updates) |
| … | | | | |

Then list **3 flows that must be blocked** (they become the "block" checks in `test.sh`).

**c) Switch ports.** Which `core` port is access (in which VLAN), which is trunk (which VLANs allowed)?

## 4. Then

Send me `DESIGN.md`. I review it like a client would. Then we build it together: you'll configure the switch (Cisco-like CLI) and OPNsense yourself, with me explaining each line.

## Done when
- [ ] `DESIGN.md` reviewed
- [ ] pc1 gets an IP by DHCP, resolves names, reaches the internet and `\\srv-files`
- [ ] the 3 forbidden flows are blocked, and logged on the firewall
- [ ] `test.sh` PASS saved in `results/`
- [ ] `NOTES.md`: what a trunk is, why the firewall routes, what you'd tell the client
