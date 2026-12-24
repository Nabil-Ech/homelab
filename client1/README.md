# Client 1: Acme, 250 people, one site

**Brief (the client's words):** "We're 250 people. Our network grew without a plan: everybody can reach everything. We want it segmented and secured, without breaking how people work."

Background: `../docs/COMPANY_250.md`. Design choice: **the firewall (OPNsense) routes between all VLANs**. The switch (Arista cEOS) only carries them.

## Steps (one at a time; each step ends with test.sh PASS + notes)

| Step | You add | New concepts |
|---|---|---|
| **1** | Internet, firewall, core switch, USERS, SERVERS (file server) | VLAN, access/trunk port, router on a stick, gateway, DHCP, DNS, NAT, stateful rules, SMB |
| 2 | FINANCE, HR, IT + MGMT | per-department rules, admin access, switch management |
| 3 | PRINTERS, IOT (camera), GUEST | untrusted devices, isolation |
| 4 | DMZ + public website | what a DMZ is, port forwarding (DNAT), reverse proxy |
| 5 | Identity: Samba AD | logins, Kerberos/LDAP ports |
| 6 | Remote access VPN (OpenVPN) | PKI and certificates, mTLS, VPN logins checked against AD over LDAPS, split tunnel |
| 7 | ERP (Odoo) + BACKUP | application flows, ransomware-proof backup zone |
| 8 | Access switch on a 2nd floor | trunks between switches, spanning tree |
| 9 | Logs + monitoring | syslog, SNMP, what to watch |
| 10 | Audit: attack from GUEST/USERS, write the report | the client deliverable |

Resources: OPNsense 2 GB + cEOS 1 GB per switch + small containers.
