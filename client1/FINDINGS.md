# Findings for the final report (step 10)

| # | Found | Finding | Risk | Fix | Status |
|---|---|---|---|---|---|
| 1 | Steps 2, 3 | The firewall login page opens from every staff zone, GUEST and the camera through its WAN address (https://203.0.0.2). The web rules allow every destination that is not private, and the WAN address is public. | High: any staff PC, any visitor or a hacked camera can try to log in to the firewall | Added the WAN network 203.0.0.0/24 to the Private_Networks alias | Fixed in step 4, retested 2026-12-19 |
| 2 | Step 2 | IT can reach every port in SERVERS and MGMT, not only the admin ports | Medium: one compromised IT PC exposes all servers and network equipment | Limit IT to the ports it needs (SSH, HTTPS) | Accepted for now |
| 3 | Step 4 | The floating rule for the public website accepts any staff or GUEST network on any of those interfaces, so it overrides the built-in anti-spoofing. Tested: PC.USER sent packets with a fake HR address (10.0.30.200) and they reached 10.0.100.10:80. The same packets to srv-web, which uses one rule per zone, were blocked. | Low: the replies go to the HR network, so the attacker can't complete a connection. False logs and flooding remain possible. | Replace the floating rule with one rule per zone | Accepted for now: the website is public anyway |
