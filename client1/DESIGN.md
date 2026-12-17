# Client 1 design (steps 1 and 2)

## 1. IP plan
Convention: third octet = VLAN ID, gateway = .1 (the firewall)

| Zone    | VLAN | Subnet        | Gateway         | DHCP        | Static                     |
|---------|------|---------------|-----------------|-------------|----------------------------|
| USERS   | 10   | 10.0.10.0/24  | 10.0.10.1       | .20 – .254  | none                       |
| FINANCE | 20   | 10.0.20.0/24  | 10.0.20.1       | .20 – .254  | none                       |
| HR      | 30   | 10.0.30.0/24  | 10.0.30.1       | .20 – .254  | none                       |
| IT      | 40   | 10.0.40.0/24  | 10.0.40.1       | .20 – .254  | none                       |
| MGMT    | 99   | 10.0.99.0/24  | 10.0.99.1       | none        | core switch .2             |
| SERVERS | 200  | 10.0.200.0/24 | 10.0.200.1      | none        | srv-files .10, srv-web .11 |
| WAN     | –    | 203.0.0.0/24  | 203.0.0.1 (ISP) | –           | fw 203.0.0.2               |

- Why servers don't use DHCP: clients and firewall rules point to the server's IP, so it must never change.
- A /24 holds 253 hosts. Enough for 250 people? ...
- MGMT holds only the admin side of network equipment, no PCs. Admins work from the IT zone, through the firewall.

## 2. Flow matrix (everything not listed = denied + logged)

"Staff" = USERS, FINANCE, HR and IT.

| # | Source  | Destination        | Port        | Why                   |
|---|---------|--------------------|-------------|-----------------------|
| 1 | Staff   | fw (own gateway)   | UDP/TCP 53  | DNS                   |
| 2 | Staff   | fw (own gateway)   | ICMP        | check the gateway     |
| 3 | Staff   | srv-files          | TCP 445     | shared drive (SMB)    |
| 4 | Staff   | srv-web            | TCP 80      | intranet              |
| 5 | Staff   | Internet           | TCP 80, 443 | web browsing          |
| 6 | SERVERS | fw (own gateway)   | UDP/TCP 53  | DNS                   |
| 7 | SERVERS | Internet           | TCP 80, 443 | security updates      |
| 8 | IT      | srv-files, srv-web | TCP 22      | server administration |
| 9 | IT      | fw 10.0.99.1       | TCP 443, 22 | firewall GUI and SSH  |
| 10| IT      | switch 10.0.99.2   | TCP 22      | switch administration |

Must be blocked (tested):
- USERS, FINANCE, HR → servers SSH 22 (only IT administers them)
- USERS, FINANCE, HR → fw GUI 443 / SSH 22, and anything in MGMT
- Any staff zone → another staff zone (e.g. USERS → FINANCE, HR → FINANCE)
- SERVERS → any internal zone (a hacked server can't spread)
- MGMT → anything (network equipment doesn't start connections)

Known limit: FINANCE and HR use the same file server on the same port, so the firewall cannot separate their folders. That needs user accounts and permissions (step 5).

## 3. Switch ports

| Port | Mode   | VLAN                 | Connected to |
|------|--------|----------------------|--------------|
| Et1  | trunk  | 10,20,30,40,99,200   | firewall     |
| Et2  | access | 10                   | PC.USER      |
| Et3  | access | 20                   | PC.FINANCE   |
| Et4  | access | 30                   | PC.HR        |
| Et5  | access | 40                   | PC.IT        |
| Et18 | access | 200                  | SRV.FILES    |
| Et19 | access | 200                  | SRV.WEB      |
