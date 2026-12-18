# Findings for the final report (step 10)

| # | Found | Finding | Risk | Fix | Status |
|---|---|---|---|---|---|
| 1 | Steps 2, 3 | The firewall login page opens from every staff zone, GUEST and the camera through its WAN address (https://203.0.0.2). The web rules allow every destination that is not private, and the WAN address is public. | High: any staff PC, any visitor or a hacked camera can try to log in to the firewall | Add 203.0.0.2/32 to the Private_Networks alias, then retest | Open |
| 2 | Step 2 | IT can reach every port in SERVERS and MGMT, not only the admin ports | Medium: one compromised IT PC exposes all servers and network equipment | Limit IT to the ports it needs (SSH, HTTPS) | Accepted for now |
