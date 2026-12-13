# Acme homelab

One fictional company network ("Acme"), built stage by stage. Full plan: `ROADMAP.md` (Part A = shared core).

| Path | Content |
|---|---|
| `ROADMAP.md` | 12-month plan: options, skills, stages, portfolio, checklist before quitting |
| `CLAUDE.md` | Handover for Claude sessions |
| `docs/STACK.md` | What each tool is (Docker, Containerlab, QEMU, KVM, vrnetlab, Compose) and why this stack |
| `docs/FORTIGATE_PLAYGROUND.md` | 17 FortiGate exercises for the Stage 0b lab, with commands, tests and what to look for |
| `docs/COMPANY_250.md` | How a 250-person company network is organised (zones, topology, services) |
| `client1/` | Client 1 (Acme, 250 people), built step by step |
| `docs/CLIENTS.md` | Realistic client scenarios (office, multi-site, OT plant, utility) and the build plan |
| `docs/TROUBLESHOOTING.md` | Diagnostic commands: is it running, how to get into each node, where traffic dies |
| `stage0/` | Lab running: Containerlab with Linux (0a), then FortiGate (0b) |
| `vrnetlab/` | Image builder for VM-based nodes (FortiGate, OPNsense). Cloned, not ours (gitignored) |

Rules: every stage has a mission, a `test.sh` proof, and a NOTES.md (what / why / proof).
