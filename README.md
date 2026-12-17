# Acme homelab

A network security lab that runs on one laptop. It builds the network of a fictional 250-person company, "Acme", step by step: segmentation, firewall rules, and tests that prove what is allowed and what is blocked.

**Tools:** Containerlab, OPNsense (firewall), Arista cEOS (switch), Docker containers for the PCs and servers.

## Current state: step 1

```
internet (ISP) -- OPNsense firewall -- Arista switch -- VLAN 10  users   (PC1)
                                                     -- VLAN 200 servers (files, web)
```

- The firewall routes between the VLANs and provides DHCP, DNS and NAT
- Users reach only the file share, the intranet and the web
- Servers cannot start connections to users
- Everything else is blocked and logged

Next: Finance, HR, IT and management zones. Full list of steps in [client1/README.md](client1/README.md).

## Run it

You need to supply the OPNsense and cEOS images yourself: they are not in this repo.

```bash
./images/build.sh      # build the PC, web and file server images
cd client1
./lab.sh up            # deploy
./test.sh              # check every allowed and blocked flow
./lab.sh down          # save the firewall config and stop
```

## Content

| Path | Content |
|---|---|
| `client1/` | The lab: design, topology, configs, tests |
| `images/` | Dockerfiles for the PC, web server and file server |
| `patches/` | vrnetlab patch that keeps the OPNsense disk between deploys |
| `docs/` | Notes on the tools, company networks and troubleshooting |

Lab only: the passwords and keys in the configs are throwaway values.
