# Client scenarios: realistic networks to build

Instead of isolated exercises, each scenario is a **fictional client** with a brief. Real freelance work produces four documents, and so does each step here:

1. **Brief**: what the client wants, in their words
2. **Design**: diagram + zones (+ IP plan)
3. **Flow matrix**: who may talk to whom, on which port, and why. Everything else is denied
4. **Config + proof**: firewall config (as code) + `test.sh` (allowed flows PASS, forbidden flows blocked) + saved evidence

Those four documents are a portfolio piece.

---

## Client 1: Small office (accounting firm, 25 people)
*The most common freelance client: no IT team, one firewall, "make it secure".*

> **Being built as a 250-person company:** see `client1/README.md` and `docs/COMPANY_250.md`. The 25-person version below is the starting idea.

```
            Internet (ISP)
                 │
            ┌────┴────┐
            │   FW    │  edge firewall
            └┬───┬───┬┘
   ┌─────────┘   │   └─────────┐
 USERS VLAN10   SERVERS VLAN20  GUEST VLAN30      DMZ
 PCs, printers  file srv, AD/DNS  visitors Wi-Fi  client portal (web)
```

| From → To | Allowed | Why |
|---|---|---|
| USERS → SERVERS | SMB 445, DNS 53, LDAP/Kerberos | staff use the file server and log in |
| USERS → Internet | HTTP/HTTPS, DNS via the internal DNS only | browsing; stops staff bypassing the DNS filter |
| GUEST → Internet | HTTP/HTTPS only | guests get internet and nothing internal |
| GUEST → anything internal | **deny** | the classic audit finding |
| Internet → DMZ | HTTPS 443 (VIP) | clients upload documents |
| DMZ → SERVERS | **deny** (one DB port at most) | a hacked web server must not reach the file server |
| IT admin PC → FW mgmt | HTTPS/SSH | nobody else administers the firewall |

**Practises:** VLANs, inter-zone policies, SNAT, VIP, DHCP per zone, DNS, guest isolation, admin hardening.

---

## Client 2: Multi-site company (HQ + 2 shops/branches)
*Retail, logistics, medical clinics.*

```
   Branch A ──IPsec──┐
                     ├── HQ FW ── HQ LAN (ERP, AD, file server)
   Branch B ──IPsec──┘      │
        (each branch has    └── Internet
         its own internet)
```

| Rule | Why |
|---|---|
| Branch → HQ ERP/AD through the tunnel only | central apps |
| Branch → Internet locally (no hairpin through HQ) | performance |
| Branch A ↔ Branch B **deny** | one shop gets ransomware, the other stays clean |
| POS/card-payment VLAN → payment provider only | PCI-DSS |

**Practises:** IPsec site-to-site, routing over tunnels (static, then OSPF/BGP), segmentation per site, then remote-access VPN for home workers.

---

## Client 3: Manufacturing plant (IT + OT), the Option 1 target
*Factories, food, pharma, water. Purdue model + IEC 62443 "zones and conduits".*

```
 Level 4-5  ENTERPRISE IT     office PCs, email, ERP          ─┐
                                    │                           │ IT firewall
 Level 3.5  IT/OT DMZ         historian replica, jump host,    ─┤
                              patch/AV server, file transfer    │ OT firewall
                                    │                          ─┘
 Level 3    SITE OPERATIONS   SCADA server, historian, engineering workstation
                                    │
 Level 2    SUPERVISORY       HMI panels (operators)
                                    │
 Level 1    CONTROL           PLCs (Modbus TCP 502, S7 102, EtherNet/IP 44818)
 Level 0    PROCESS           sensors, motors, valves
```

| From → To | Allowed | Why |
|---|---|---|
| IT → OT (any level) | **deny, always** | rule #1 of OT security: no direct path |
| IT → DMZ historian replica | HTTPS (read) | managers see production data without touching OT |
| OT historian → DMZ replica | push only, one port | data flows **out**, never in |
| Engineer (IT) → DMZ jump host | RDP/SSH, MFA | the only way into OT, logged |
| Jump host → engineering workstation | RDP | then the engineer works from inside |
| Eng. workstation → PLCs | Modbus/S7 (programming) | only this machine may write to PLCs |
| HMI → PLCs | Modbus read/write, its own PLCs only | operators control their line |
| SCADA → PLCs | Modbus **read** | monitoring |
| PLC → anything | **deny** (PLCs never start connections) | a PLC talking out is an alarm |
| Vendor (Internet) → jump host | VPN, **time-limited schedule**, approval | vendor remote access is the classic attack path |
| Anything in OT → Internet | **deny** | |

**Practises:**
- double-firewall DMZ (two vendors: FortiGate for IT, OPNsense for OT)
- industrial protocols, schedules, logging, jump-host design
- an IEC 62443 zone/conduit document

**Attack demo:** from a "hacked" office PC, try to write a PLC register. It must fail and be logged. Then remove one rule and show the attack working. That before/after is the portfolio piece.

---

## Client 4: Utility with remote sites (water / energy)
*A central control room plus many small unmanned sites (pumping stations, substations).*

```
 Control room (SCADA) ══ WAN / VPN ══╦══ Pump station 1 (RTU/PLC + small FW)
                                     ╠══ Pump station 2
                                     ╚══ Reservoir 3
```

**Rules:**
- Only SCADA may poll the RTUs (Modbus / DNP3 / IEC-104).
- Sites can't reach each other.
- There's no internet at the sites.
- Maintenance laptops on site go into a separate port/VLAN.

**Practises:** hub-and-spoke VPN, many small identical firewall configs (config as code and Ansible pay off here), industrial protocols over a WAN.

---

## Build plan: one client that grows

Acme becomes a manufacturer and grows step by step:

| Step | What you add | Covers |
|---|---|---|
| 1 | Office: USERS / SERVERS / GUEST + internet edge | Client 1 |
| 2 | DMZ with a public web server (VIP) | Client 1 |
| 3 | A branch office over IPsec | Client 2 |
| 4 | The plant: OT firewall, IT/OT DMZ, SCADA, HMI, PLC | Client 3 |
| 5 | Remote vendor access (schedule + jump host) | Client 3 |
| 6 | Attack from IT, prove the block, write the 62443 zone doc | Client 3 |
| 7 | Remote pump station | Client 4 |

## Software (overall)

| Role | Tools |
|---|---|
| Firewalls | FortiGate (IT edge), OPNsense or VyOS (OT firewall, branch) |
| IT services | Alpine/Debian containers, dnsmasq or bind (DNS/DHCP), Samba (file server/AD), nginx (web) |
| VPN peer | strongSwan |
| OT | OpenPLC (soft PLC, Modbus), FUXA or ScadaBR (HMI/SCADA), pymodbus (read/attack scripts) |
| Visibility | Wireshark, Zeek or Suricata (understand Modbus), a syslog collector |
