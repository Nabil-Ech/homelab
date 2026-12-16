# Client 1 – Step 1 design

## 1. IP plan
Convention: third octet = VLAN ID, gateway = .1 (the firewall)

| Zone    | VLAN | Subnet         | Gateway         | DHCP        | Static                     |
|---------|------|----------------|-----------------|-------------|----------------------------|
| USERS   | 10   | 10.0.10.0/24   | 10.0.10.1       | .2 – .254   | none                       |
| SERVERS | 200  | 10.0.200.0/24  | 10.0.200.1      | none        | srv-files .10, srv-web .11 |
| WAN     | –    | 203.0.0.0/24   | 203.0.0.1 (ISP) | –           | fw 203.0.0.2               |

- Why servers don't use DHCP: clients and firewall rules point to the server's IP, so it must never change.
- A /24 holds 253 hosts. Enough for 250 people? ...

## 2. Flow matrix (everything not listed = denied + logged)

| # | Source  | Destination | Port        | Why               |
|---|---------|-------------|-------------|-------------------|
| 1 | USERS   | fw          | UDP/TCP 53  | DNS               |
| 2 | USERS   | srv-files   | TCP 445     | shared drive (SMB)|
| 3 | USERS   | srv-web     | TCP 80      | intranet          |
| 4 | USERS   | Internet    | TCP 80, 443 | web browsing      |
| 5 | SERVERS | fw          | UDP/TCP 53  | DNS               |
| 6 | SERVERS | Internet    | TCP 80, 443 | security updates  |

Must be blocked (tested):
- USERS → srv-files SSH 22 (only SMB allowed)
- USERS → fw GUI 443 / SSH 22 (only IT manages it)
- SERVERS → USERS any (a hacked server can't spread)

## 3. Switch ports

| Port | Mode   | VLAN   | Connected to |
|------|--------|--------|--------------|
| Et1  | trunk  | 10,200 | firewall     |
| Et2  | access | 10     | pc1          |
| Et18 | access | 200    | srv-files    |
| Et19 | access | 200    | srv-web      |
