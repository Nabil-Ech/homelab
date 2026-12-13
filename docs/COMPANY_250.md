# How a 250-person company network works

Reference for Client 1 ("Acme", 250 people). Read it once now, come back when a step needs it.

## 1. Network zones don't follow the org chart

Beginners make one VLAN per department. Real networks segment by **trust level and device type**. Departments matter only where their **data** is sensitive.

| Department | People | Sensitive? | Network impact |
|---|---|---|---|
| Executive / management | 5-10 | strategy, M&A | usually USERS |
| **Finance / accounting** | 10-15 | **yes**: bank access, payroll, ERP finance | often **its own VLAN**; only they reach banking/payroll |
| **HR** | 3-8 | **yes**: personal data (GDPR) | often **its own VLAN** |
| Sales / marketing | 30-50 | customer data (CRM, usually cloud) | USERS |
| Operations / logistics / production | 80-150 | production systems | USERS (+ OT if there's a factory) |
| R&D / engineering | 20-40 | **intellectual property** | often its own VLAN |
| **IT** | **3-6 people for 250 users** | admin rights everywhere | **own admin VLAN**: the only one allowed to manage devices |

## 2. The zones they actually have

| Zone / VLAN | What's in it | Typical rule |
|---|---|---|
| USERS | wired PCs and laptops | → Internet, → servers on needed ports only |
| FINANCE / HR | their PCs | like USERS + their apps; nobody else gets in |
| VOICE | IP phones (or none with Teams) | → phone system only, QoS priority |
| WIFI-CORP | company laptops on Wi-Fi (802.1X login) | like USERS |
| GUEST | visitors | → Internet only, isolated |
| PRINTERS | printers, copiers | users → print ports; printers → nothing |
| SERVERS | AD/DNS, file server, ERP | only the ports each service needs |
| DMZ | public web, mail relay, VPN | Internet → 443 in; DMZ → internal **denied** |
| MGMT | admin interfaces of switches, firewall, APs | only IT's admin VLAN reaches it |
| IOT / BUILDING | CCTV, badge readers, HVAC, meeting-room screens | isolated; the forgotten weak spot |
| BACKUP | backup server/storage | very restricted (ransomware) |
| OT (if a factory) | PLCs, HMI, SCADA | no direct path from IT (see CLIENTS.md, Client 3) |
| VPN | remote workers | like USERS, after MFA |

Plus cloud services: Microsoft 365 (mail, Teams, SharePoint), cloud CRM.

## 3. Physical topology (one main site)

```
                    ISP 1        ISP 2
                       \          /
                   ┌────┴────────┴────┐
                   │  FIREWALL (HA)   │──── DMZ
                   └────────┬─────────┘
                            │ trunk (all VLANs): the firewall routes between them
                   ┌────────┴─────────┐
                   │   CORE SWITCH    │──── SERVER ROOM
                   └─┬──────┬──────┬──┘
                     │      │      │  trunks
              ┌──────┴┐  ┌──┴────┐ ┌┴────────┐
              │Floor 1│  │Floor 2│ │Warehouse│   access switches (PoE)
              └───────┘  └───────┘ └─────────┘
               PCs, APs, phones, printers, cameras
```

- **Access layer:** one switch per floor/area. PoE powers phones, APs and cameras.
- **Core:** central switch stack. At 250 people core and distribution are merged ("collapsed core").
- **Firewall:** 2 units in HA in real life (1 in the lab).
- **Our choice: the firewall routes between all VLANs** ("router on a stick"). Every inter-VLAN flow is filtered and logged. The alternative, the core switch routing trusted VLANs, is faster but only filtered by switch ACLs. Know both, explain the trade-off to clients.

## 4. Services, and how the lab imitates them

| Service | Real product | Lab |
|---|---|---|
| Identity (logins, groups) | Active Directory / Entra ID | Samba AD |
| DNS / DHCP | Windows Server or the firewall | OPNsense (Unbound + DHCP) |
| File shares | Windows file server | Samba (`dockurr/samba`): speaks the same SMB protocol as Windows |
| ERP | SAP Business One, Sage, Odoo | **Odoo**: a real open-source ERP |
| Email | Microsoft 365 / Exchange | a real mail server container (Postfix + Dovecot) |
| Backup | Veeam | restic / Borg backup server |
| Logs / monitoring | syslog, SIEM, Zabbix | syslog collector, later Wazuh |
| Network access control | 802.1X + RADIUS | FreeRADIUS |

The firewall doesn't care whether a server is "real": it sees IPs, protocols and ports. A Samba container on TCP 445 is, for the network, a Windows file server.
