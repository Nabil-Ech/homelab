# How Active Directory works (Client 1, step 5)

Notes on the AD domain built in step 5 and how the VPN uses it in step 6.
All the examples are from this lab.

---

## 1. The pieces

| Machine | Role |
|---|---|
| **SRV.DC** (`dc1`, 10.0.200.12) | The domain controller (DC). One Samba process that is three servers at once: a **directory** (LDAP database of users, groups, computers), a **KDC** (Kerberos ticket office) and a **DNS server** for the domain. |
| **SRV.FILES** (`files`, 10.0.200.10) | A **member server**: it has joined the domain and trusts the DC. It serves the shares. |
| **PCs** | **Clients**: they log in with Kerberos and open shares. |
| **FIREWALL** | Forwards the domain's DNS questions to the DC. In step 6 it also checks VPN passwords against the DC over LDAPS. |

The idea: **one place** (the DC) knows every account and password. Every other
machine asks the DC instead of keeping its own user list.

---

## 2. The names (the most confusing part)

One domain has three names, used by different protocols:

| Name | Example | Used by |
|---|---|---|
| DNS domain | `ad.acme.lab` | DNS: every machine in the domain gets a name under it |
| Kerberos realm | `AD.ACME.LAB` | Kerberos: same name, **always in uppercase** by convention |
| NetBIOS / short domain name | `ACME` | Old Windows style: `ACME\alice` |

And a machine has:
- a **hostname**: `dc1`
- an **FQDN** (fully qualified domain name) = hostname + domain: `dc1.ad.acme.lab`

A user has:
- a login name, `sAMAccountName`: `alice`
- a Kerberos name, the *principal*: `alice@AD.ACME.LAB`
- an LDAP name, the *DN*: `CN=alice,CN=Users,DC=ad,DC=acme,DC=lab`

They are all the same alice.

---

## 3. DNS: how a machine finds the DC

AD **depends on DNS**. Machines don't have the DC's IP written anywhere. They
find it by asking DNS.

### 3.1 The records the DC publishes

When it is provisioned, the DC creates the `ad.acme.lab` zone in its own DNS server and fills it:

```
dc1.ad.acme.lab.                      A    10.0.200.12        <- "dc1 is at this IP"
files.ad.acme.lab.                    A    10.0.200.10        <- the file server registered itself when it joined
_kerberos._udp.ad.acme.lab.           SRV  0 100 88  dc1.ad.acme.lab.   <- "the KDC is dc1, port 88"
_kerberos._tcp.ad.acme.lab.           SRV  0 100 88  dc1.ad.acme.lab.
_ldap._tcp.ad.acme.lab.               SRV  0 100 389 dc1.ad.acme.lab.   <- "the directory is dc1, port 389"
_ldap._tcp.dc._msdcs.ad.acme.lab.     SRV  0 100 389 dc1.ad.acme.lab.   <- what Windows asks for
_kpasswd._udp.ad.acme.lab.            SRV  0 100 464 dc1.ad.acme.lab.   <- password changes
```

An **SRV record** answers the question "which server provides service X in this
domain, and on which port?". The answer is a name, so you still need an A
record to get the IP.

### 3.2 Who answers: the firewall forwards, the DC answers

The PCs' DNS server is the firewall (they get it from DHCP). The firewall
(Unbound) **does not have these records**. You configured a **Query Forwarding**
rule: "for anything under `ad.acme.lab`, don't answer yourself: ask
10.0.200.12".

The firewall has no copy of the records. It passes the question on and brings back the answer:

```
PC.HR                      FIREWALL (Unbound)                     SRV.DC (Samba DNS)
  | "SRV _kerberos._udp.ad.acme.lab ?"
  |------------------------->|
  |                          | "ad.acme.lab -> forward to 10.0.200.12"
  |                          |------------------------------------->|
  |                          |   "dc1.ad.acme.lab port 88"          |
  |                          |<-------------------------------------|
  |  "dc1.ad.acme.lab port 88"   (also cached for next time)
  |<-------------------------|
  | "A dc1.ad.acme.lab ?"   -> same path -> "10.0.200.12"
```

**Why forward rather than add host overrides on the firewall?** The DC
changes its own records: machines register themselves when they join
(`files.ad.acme.lab` appeared by itself), and a second DC would add its own
SRV records. Forwarding means the DC stays the only source of truth.

Compare with `www.acme.lab`: that one *is* a host override, because it is a
single fixed record and it doesn't belong to AD.

### 3.3 How does the firewall itself know `dc1.ad.acme.lab`?

The same way. OPNsense resolves names for itself through its own Unbound
(127.0.0.1). So when the firewall needs `dc1.ad.acme.lab` (step 6, the LDAP server setting),
its Unbound follows the forwarding rule, asks the DC, and gets 10.0.200.12.

Where does the name **dc1** come from? We chose it: `--host-name=dc1` at
provisioning (`images/dc/start.sh`). The VPN config uses that name because it
must match the name in the DC's certificate (section 8).

### 3.4 Try it

```sh
docker exec clab-acme-PC.HR dig +short SRV _kerberos._udp.ad.acme.lab   # 0 100 88 dc1.ad.acme.lab.
docker exec clab-acme-PC.HR dig +short dc1.ad.acme.lab                  # 10.0.200.12
docker exec clab-acme-PC.HR dig +short SRV _ldap._tcp.ad.acme.lab       # 0 100 389 dc1.ad.acme.lab.
```

---

## 4. `krb5.conf`: the three lines on every PC

```
[libdefaults]
    default_realm = AD.ACME.LAB
    dns_lookup_kdc = true
    dns_lookup_realm = false
```

- **`default_realm = AD.ACME.LAB`**: when you type `kinit alice`, Kerberos
  reads it as `alice@AD.ACME.LAB`. This is the one thing the PC must be told.
  On Windows, it's the domain name typed when the PC joins.
- **`dns_lookup_kdc = true`**: "to find the KDC of a realm, ask DNS for the SRV
  record `_kerberos._udp.<realm>`" (section 3.1). Without it you must write the
  KDC by hand:
  ```
  [realms]
      AD.ACME.LAB = { kdc = 10.0.200.12 }
  ```
  That works, but every PC needs editing whenever the DC changes or a second DC is added.
- **`dns_lookup_realm = false`**: this one goes the other way. To open
  `files.ad.acme.lab`, Kerberos must know which **realm** that server belongs to.
  - With `true`, it would ask DNS for a TXT record `_kerberos.files.ad.acme.lab` holding the realm name. AD doesn't publish those records, and an attacker who can fake DNS could use them.
  - With `false`, Kerberos takes the realm from the domain part of the name (`ad.acme.lab` → `AD.ACME.LAB`), or falls back to `default_realm`. It's the standard setting.

Summary: **the realm is configured, the KDC is found through DNS.**

---

## 5. Kerberos: logging in without sending the password

Kerberos answers one question: **who are you?** (authentication). It runs on
port 88 (TCP/UDP), on the DC.

### 5.1 The keys

- Every account has a **secret key derived from its password**. The DC knows it.
  The user knows it, because they know the password.
- Computers and services are accounts too. The file server is the account
  `FILES$`, and its key comes from a random password created at domain join and stored
  on both the DC and the file server.
- The special account **`krbtgt`** has a key that only the DC knows.

### 5.2 Login: getting a TGT (the "day pass")

`kinit alice` (or logging in on Windows):

1. **AS-REQ**: the PC sends "I'm alice", plus the current time **encrypted with
   alice's key**. This is called pre-authentication.
2. The DC decrypts the timestamp with alice's key from its database. If it decrypts
   and the time is close, the password was right. If not: **"Preauthentication failed"** (the error you saw).
3. **AS-REP**: the DC sends back
   - a **TGT** (Ticket Granting Ticket), encrypted with the **krbtgt** key. The PC can't
     read or change it: it just carries it. Inside: "alice, groups HR..., valid 10 h, session key S".
   - the session key S, encrypted with alice's key, so only alice's PC can use it.

**The password never crosses the network.** It is only used locally, as a key.

`klist` now shows `krbtgt/AD.ACME.LAB@AD.ACME.LAB`.

### 5.3 Using a service: getting a service ticket

`smbclient //files.ad.acme.lab/HR --use-kerberos=required`:

4. **TGS-REQ**: the PC sends the TGT to the DC: "I want a ticket for
   `cifs/files.ad.acme.lab`". `cifs` = the SMB service, and this name is an *SPN* (service principal name).
5. The DC decrypts the TGT with its krbtgt key, which proves it issued it, and replies with a
   **service ticket** encrypted with the key of **FILES$**.
6. **AP-REQ**: the PC hands the service ticket to the file server.
7. The file server decrypts it with **its own key**. Only the DC knows that key too, so
   the ticket must come from the DC → it trusts "this is alice, in group HR". It never
   contacts the DC for this.

`klist` now also shows `cifs/files.ad.acme.lab@AD.ACME.LAB`.

```
PC ── AS-REQ (alice, time encrypted with her pw key) ──> DC
PC <── TGT (locked with krbtgt key) ───────────────────── DC
PC ── TGS-REQ (TGT, "cifs/files") ──────────────────────> DC
PC <── service ticket (locked with FILES$ key) ────────── DC
PC ── AP-REQ (service ticket) ──────────────────────────> FILES   (FILES decrypts it: trusted)
```

**Why two kinds of ticket?** The TGT (*Ticket Granting Ticket*) is only good for asking the DC
for more tickets. Think of it as the visitor badge from reception. Each service ticket is the key card
for one room: the file server, a printer, an intranet site. The password is typed once a day,
the TGT does the rest. That's *single sign-on*.

**Why the file server trusts a ticket without asking the DC:** when it joined the domain
(`net ads join`), the file server got its own account `FILES$` with a random password. Only the
DC and the file server know that key. The DC locks the ticket with it, alice carries it
but can't read or change it, and the file server unlocks it. If it opens, only the DC could
have made it.

### 5.4 Things to remember

- **Clocks must agree** (within 5 minutes by default), because the timestamps are part of the security.
- **Tickets expire** (10 h). `kdestroy` deletes them. That's why `test.sh` runs it before each check.
- **Kerberos only says who you are**. *What* you may open is decided by the
  service (section 7).
- **Attacks to know:**
  - **Pass-the-ticket**: steal a ticket from memory and reuse it until it expires.
  - **Kerberoasting**: any user can request a service ticket, then guess the service account's password offline. Long random passwords defeat it.
  - **Golden ticket**: if the krbtgt key leaks, the attacker can forge any TGT. That's why the DC is the most protected machine.
  - **Silver ticket**: if a service's key leaks, for example `FILES$` after someone gets root on the file server, the attacker can forge service tickets for that one service ("I'm the HR manager"). The DC never sees them, so it can't stop them.

---

## 6. LDAP: the directory (the phone book)

LDAP = **Lightweight Directory Access Protocol**. It's the protocol used to
**read and write the directory**, the DC's database of accounts. Kerberos
proves identity; LDAP answers "what do we know about this account?".

### 6.1 A tree of entries

```
DC=ad,DC=acme,DC=lab                       <- the domain (the "base DN")
├── CN=Users
│   ├── CN=alice      sAMAccountName=alice   memberOf=CN=HR,CN=Users,...
│   ├── CN=bob        sAMAccountName=bob     memberOf=CN=FINANCE,CN=Users,...
│   ├── CN=svc-vpn
│   ├── CN=HR         (a group)  member=CN=alice,...
│   └── CN=FINANCE    (a group)
├── CN=Computers
│   └── CN=FILES      (the file server's machine account FILES$)
└── OU=Domain Controllers
    └── CN=DC1
```

- **DN** (Distinguished Name) = the full path of an entry, written from the leaf up to the root:
  `CN=alice,CN=Users,DC=ad,DC=acme,DC=lab`.
- Each entry has **attributes**: `sAMAccountName`, `mail`, `memberOf`,
  `objectSid`, ...

### 6.2 The operations

- **Bind** = log in to the directory. Either:
  - a **simple bind**: DN + password, sent as is, so it **must** go inside TLS. Samba refuses it on plain 389 ("Transport encryption required");
  - or a **SASL/Kerberos bind**: with a ticket, no password sent.
- **Search** = "under this base DN, find entries matching this filter, return these attributes".
- Modify/add/delete: for admin tools.

```sh
# from the DC itself, as Administrator, encrypted (LDAPS port 636)
ldapsearch -H ldaps://dc1.ad.acme.lab -D "Administrator@ad.acme.lab" -w Acme-Admin1 \
  -b "DC=ad,DC=acme,DC=lab" "(sAMAccountName=alice)" memberOf
```

Ports: **389** LDAP (StartTLS or Kerberos-signed), **636** LDAPS (TLS from the
first byte), 3268/3269 Global Catalog (searches across a multi-domain forest).

### 6.3 Who uses LDAP in this lab

- **The file server (winbind)** asks the DC (over LDAP/RPC, protected with its
  machine account) "which groups is alice in, what's her SID?".
- **Our Linux PCs don't**: they only do Kerberos. Windows PCs do use LDAP at login, for group policies and finding the DC.
- **The firewall in step 6**, to check VPN logins (section 8).
- Admin tools: `samba-tool`, "AD Users and Computers" on Windows.

### 6.4 Kerberos vs LDAP in one line

- Kerberos = **ID card office**: proves who you are, gives tickets.
- LDAP = **records office**: stores and returns facts about you: groups, email, phone...

---

## 7. Authorization on the file server: who may open which share

Kerberos only told the file server "this is alice". The decision comes from:

1. **winbind** turns domain accounts into Linux users and groups. The `idmap rid` setting computes a
   fixed Linux uid/gid from each account's SID (e.g. group `hr` → gid 11103).
   `getent group hr` on the file server shows it.
2. **smb.conf** lists who may use each share: `[HR] valid users = @hr`.
3. **Linux permissions** on the folder: `/srv/shares/hr` is group `hr`, mode
   `2770`: owner and group read/write, others nothing, and the `2` (setgid) makes new files inherit the group.

alice opens HR: ticket OK → member of `@hr` → folder group `hr` → allowed.
alice opens FINANCE: ticket OK → not in `@finance` → **denied**.

Weak point (finding #5): root on the file server bypasses Linux permissions.

---

## 8. Step 6: how the firewall uses AD for VPN logins

The VPN user is outside, with no ticket and no access to the DC. The firewall
checks the password **for** them, so the DC is never exposed to the internet.

```
alice's laptop ──(OpenVPN: client cert + "alice"/password, all inside TLS)──> FIREWALL
FIREWALL ──(LDAPS 636, TLS)──> dc1.ad.acme.lab
   1. bind as svc-vpn                       (the firewall's own account)
   2. search (sAMAccountName=alice)  ->  DN = CN=alice,CN=Users,DC=ad,DC=acme,DC=lab
   3. bind as that DN with alice's password ->  success = password correct
   (optional) read memberOf -> only allow members of some group
FIREWALL ──> tunnel up, alice gets 10.0.110.x
```

- **Why the svc-vpn account?** Samba refuses anonymous searches, so the firewall
  must log in to find alice's DN. A dedicated account with no extra rights,
  not Administrator.
- **Why LDAPS?** In step 3 alice's password travels from the firewall to the DC. Without TLS it
  would be readable on the SERVERS VLAN.
- **Why the name `dc1.ad.acme.lab`?** TLS on the firewall checks two things about the DC's
  certificate:
  1. **chain**: dc1 cert ← signed by `acme_intCA` ← signed by `acme_rootCA`, which the firewall trusts;
  2. **name**: the name it connected to is in the certificate's SAN (`DNS:dc1.ad.acme.lab`).

  Connecting by IP would fail step 2.

### 8.1 The whole story: from home to the HR share

**Phase 1: the tunnel comes up.** alice talks only to the firewall. No DNS, no Kerberos.
1. The laptop connects to `203.0.0.2:1194`. That IP is in `alice.ovpn` (`remote 203.0.0.2 1194`).
2. TLS handshake: the laptop checks the firewall's `vpn` certificate, and the firewall checks alice's certificate.
3. `alice` + her password travel inside that encrypted channel.
4. The **firewall** checks the password with the DC over LDAPS (the diagram above). The laptop never sees this part.
5. Tunnel up. The firewall **pushes** settings to the laptop: address 10.0.110.2, route 10.0.200.0/24,
   DNS server 10.0.200.1, domain `ad.acme.lab`.
   "Pushed DNS" means: while connected, your DNS server is 10.0.200.1. Windows applies it by itself.
   Our Linux client runs `vpn-dns` to write it into `/etc/resolv.conf`.

**Phase 2: she works as if in the office.** Everything travels inside the tunnel.

6. She knows only **names**: `files.ad.acme.lab`, or just `files` thanks to the pushed domain. Nobody hands out IPs to employees.
7. `kinit alice`: DNS (SRV record) → `dc1.ad.acme.lab` → 10.0.200.12, then the DC gives her a **TGT** (port 88).
8. `smbclient //files.ad.acme.lab/HR`: DNS → 10.0.200.10. Then she uses the TGT to get a ticket for `cifs/files.ad.acme.lab` from the DC, and hands it to the file server on port 445.

DNS answers (IPs) and Kerberos answers (tickets) are **two separate exchanges**:
```
DNS (port 53):   alice ─> firewall 10.0.200.1 ─(forward)─> DC ─> firewall ─> alice   "files = 10.0.200.10"
Kerberos (88):   alice ─────────────────────────────────> DC                        TGT, then service ticket
SMB (445):       alice ─────────────────────────────────> file server               service ticket → HR share
```
She doesn't ask the DC directly for DNS: her DNS server is the firewall, and the VPN rules only allow port 88 to the DC.

**Why DNS at all, if we know the firewall's IP?** She doesn't want the firewall. She wants the DC and the
file server, by name. Kerberos needs names anyway:
- it finds the DC through an SRV record;
- tickets are made for a name (`cifs/files.ad.acme.lab`), so with `//10.0.200.10/HR` there is no ticket to ask for.

Her home DNS server has never heard of these names. Asking it would also leak them.

---

## 9. Ports (what the firewall rules are about)

| Port | Protocol | What |
|---|---|---|
| 53 TCP/UDP | DNS | finding the DC (on the firewall, forwarded) |
| 88 TCP/UDP | Kerberos | login, tickets |
| 389 TCP/UDP | LDAP | directory (plain / StartTLS / Kerberos-signed) |
| 636 TCP | LDAPS | directory over TLS (firewall → DC, step 6) |
| 445 TCP | SMB | file shares |
| 464 TCP/UDP | kpasswd | password changes |

---

## 10. Handy commands

```sh
kinit alice ; klist ; kdestroy                    # get, show, delete tickets (PC)
smbclient //files.ad.acme.lab/HR --use-kerberos=required -c ls
samba-tool user list ; samba-tool group listmembers HR   # on the DC
wbinfo -u ; wbinfo -g ; getent group hr           # on the file server (winbind view)
net ads testjoin                                  # file server: is the join still valid?
dig SRV _kerberos._udp.ad.acme.lab                # DNS discovery
```
