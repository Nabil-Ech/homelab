# Client 1 design (steps 1 to 6)

## 1. IP plan
Convention: third octet = VLAN ID, gateway = .1 (the firewall)

| Zone    | VLAN | Subnet        | Gateway         | DHCP        | Static                     |
|---------|------|---------------|-----------------|-------------|----------------------------|
| USERS   | 10   | 10.0.10.0/24  | 10.0.10.1       | .20 – .254  | none                       |
| FINANCE | 20   | 10.0.20.0/24  | 10.0.20.1       | .20 – .254  | none                       |
| HR      | 30   | 10.0.30.0/24  | 10.0.30.1       | .20 – .254  | none                       |
| IT      | 40   | 10.0.40.0/24  | 10.0.40.1       | .20 – .254  | none                       |
| PRINTER | 50   | 10.0.50.0/24  | 10.0.50.1       | none        | printer .10                |
| IOT     | 60   | 10.0.60.0/24  | 10.0.60.1       | none        | camera .10                 |
| GUEST   | 70   | 10.0.70.0/24  | 10.0.70.1       | .20 – .254  | none                       |
| MGMT    | 99   | 10.0.99.0/24  | 10.0.99.1       | none        | core switch .2             |
| DMZ     | 100  | 10.0.100.0/24 | 10.0.100.1      | none        | srv-web-public .10, proxy .20 |
| SERVERS | 200  | 10.0.200.0/24 | 10.0.200.1      | none        | srv-files .10, srv-web .11, dc .12 |
| VPN     | –    | 10.0.110.0/24 | 10.0.110.1      | OpenVPN pool| none                       |
| WAN     | –    | 203.0.0.0/24  | 203.0.0.1 (ISP) | –           | fw 203.0.0.2               |
| HOME (internet) | – | 204.0.0.0/24 | 204.0.0.1 (ISP) | – | remote PC .10           |

- Why servers don't use DHCP: clients and firewall rules point to the server's IP, so it must never change.
- A /24 holds 253 hosts. Enough for 250 people? ...
- GUEST gets the public DNS server 1.1.1.1 by DHCP, so visitors never use the company DNS.
- MGMT holds only the admin side of network equipment, no PCs. Admins work from the IT zone, through the firewall.

- DMZ holds the servers that strangers on the internet can reach. It can't start connections to the inside.
- Fixed-IP machines get their DNS server from the `dns:` block in the YAML (their own gateway). The printer has none, it doesn't need DNS.
- `www.acme.lab` is a host override in Unbound, pointing to the proxy. Guests use a public DNS server, so they don't get this name.

- AD domain `ad.acme.lab` (short name ACME) on SRV.DC. Users and groups come from `configs/ad-users.txt` and are rebuilt at every deploy.
- The firewall's DNS (Unbound) forwards `ad.acme.lab` to the DC, so staff PCs find the DC and the file server by name. SRV.FILES uses the DC as its DNS directly.
- File shares on SRV.FILES: `Shared` (every employee), `HR` (group HR only), `FINANCE` (group FINANCE only). Logins are checked by AD (Kerberos).

- PKI on the firewall (System → Trust): `acme_rootCA` signs only `acme_intCA`, which signs the server certificates (`dc1.ad.acme.lab`, `vpn.acme.lab`) and the client certificates (`alice`).
- The DC uses the `dc1.ad.acme.lab` certificate for LDAPS (`configs/dc-tls/`, cert + intermediate in `cert.pem`), instead of the self-signed one Samba makes at every deploy.
- Remote access VPN: OpenVPN on the WAN address, UDP 1194. A user needs both a client certificate signed by the Acme CA and their AD password. Strict user/CN matching: the username must equal the certificate's name.
- The firewall checks the password against AD over LDAPS (`dc1.ad.acme.lab:636`), logged in as the read-only account `svc-vpn`. Only accounts in `CN=Users` can log in. The DC is never exposed to the internet.
- Split tunnel: only 10.0.200.0/24 goes through the tunnel. The VPN pushes DNS 10.0.200.1 and the domain `ad.acme.lab`. The client profile is `configs/remote/alice.ovpn`.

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
| 11| Staff   | printer            | TCP 9100    | printing              |
| 12| IT      | printer, camera    | TCP 80      | device admin pages    |
| 13| IOT     | fw (own gateway)   | UDP/TCP 53  | DNS                   |
| 14| IOT     | Internet           | TCP 443     | camera cloud service  |
| 15| GUEST   | 1.1.1.1            | UDP/TCP 53  | public DNS            |
| 16| GUEST   | Internet           | TCP 80, 443 | web browsing          |
| 17| Internet| proxy (port forward from 203.0.0.2) | TCP 80, 443 | public website |
| 18| Staff, GUEST | proxy         | TCP 80, 443 | public website        |
| 19| IT      | proxy, srv-web-public | TCP 22   | server administration |
| 20| DMZ     | fw (own gateway)   | UDP/TCP 53  | DNS                   |
| 21| DMZ     | Internet           | TCP 80, 443 | security updates      |
| 22| Staff   | dc                 | TCP/UDP 88  | Kerberos login        |
| 23| Internet| fw 203.0.0.2       | UDP 1194    | remote access VPN     |
| 24| VPN     | srv-files          | TCP 445     | file shares           |
| 25| VPN     | dc                 | TCP/UDP 88  | Kerberos login        |
| 26| VPN     | fw 10.0.200.1      | UDP/TCP 53  | DNS                   |
| 27| fw      | dc                 | TCP 636     | VPN password check (LDAPS) |

Public website path: visitor → firewall (port forward) → proxy (HTTPS ends here, port 80 only redirects) → srv-web-public (HTTP, same VLAN, so the firewall doesn't see this part).

Must be blocked (tested):
- USERS, FINANCE, HR → servers SSH 22 (only IT administers them)
- USERS, FINANCE, HR → fw GUI 443 / SSH 22, and anything in MGMT
- Any staff zone → another staff zone (e.g. USERS → FINANCE, HR → FINANCE)
- SERVERS → any internal zone (a hacked server can't spread)
- USERS, FINANCE, HR → printer and camera admin pages
- PRINTER → anything (it only receives print jobs)
- IOT → any internal zone (a hacked camera can't spread)
- GUEST → any internal zone, the printer and the firewall itself
- DMZ → any internal zone and the firewall GUI (a hacked web server can't spread)
- Internet → DMZ on any other port, for example SSH
- Staff, GUEST → srv-web-public directly (they must use the proxy)
- Staff → dc on anything but Kerberos (LDAP, SSH, ...); GUEST and DMZ → dc entirely
- An employee → another department's share (enforced by the file server, not the firewall)
- MGMT → anything (network equipment doesn't start connections)
- Internet → the DC or the file server directly (only through the VPN)
- VPN logins with a wrong password, no client certificate, a certificate not signed by the Acme CA, or another user's certificate
- VPN → anything but rows 24–26: DC LDAP/LDAPS/SSH, server SSH, srv-web, staff PCs, MGMT

Known limit: FINANCE and HR use the same file server on the same port, so the firewall cannot separate their folders. That needs user accounts and permissions (step 5).

## 3. Switches (two-tier: collapsed core + access)

```
ISP ── FIREWALL ── eth3 ── SW-DMZ ── srv-web-public, proxy
          │ eth2 (trunk)
       SW-CORE ──(LACP, 2 cables)── SW-FLOOR1   USER, FINANCE, printer, guest
               ──(LACP, 2 cables)── SW-FLOOR2   HR, IT, camera
               ──(LACP, 2 cables)── SW-SERVERS  dc, srv-files, srv-web
```

- The switches are layer 2 only. The firewall is the gateway of every VLAN, so all traffic between zones goes through it.
- One site of 250 people: the core also does the distribution job (collapsed core). A separate distribution layer is for several buildings.
- Each access switch has 2 uplink cables bundled with LACP: one cable can fail without an outage. Each trunk only carries the VLANs of that switch + MGMT.
- SW-CORE is the spanning-tree root. Access ports have portfast + BPDU guard (a switch plugged into a desk port gets shut down).
- The DMZ has its own switch on its own firewall port: it never touches the internal switches.
- Switch management: SW-CORE 10.0.99.2, SW-FLOOR1 .3, SW-FLOOR2 .4, SW-SERVERS .5. SW-DMZ has none (no path from the DMZ to MGMT).

| Switch | Port | Mode | VLAN | Connected to |
|---|---|---|---|---|
| SW-CORE | Et1 | trunk | 10,20,30,40,50,60,70,99,200 | firewall eth2 |
| SW-CORE | Et2-3 (Po1) | trunk | 10,20,50,70,99 | SW-FLOOR1 |
| SW-CORE | Et4-5 (Po2) | trunk | 30,40,60,99 | SW-FLOOR2 |
| SW-CORE | Et6-7 (Po3) | trunk | 99,200 | SW-SERVERS |
| SW-FLOOR1 | Et3 / Et4 / Et5 / Et6 | access | 10 / 20 / 50 / 70 | PC.USER / PC.FINANCE / PRINTER / PC.GUEST |
| SW-FLOOR2 | Et3 / Et4 / Et5 | access | 30 / 40 / 60 | PC.HR / PC.IT / CAMERA |
| SW-SERVERS | Et3 / Et4 / Et5 | access | 200 | SRV.DC / SRV.FILES / SRV.WEB |
| SW-DMZ | Et1 | access | 100 | firewall eth3 (untagged) |
| SW-DMZ | Et2 / Et3 | access | 100 | SRV.WEB.PUBLIC / SRV.PROXY |
