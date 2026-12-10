# Your Switch Config Deserves a Pull Request

Test SONiC configuration changes in a pull request, before they reach a real switch.

Every PR that touches `configs/` spins up a two-switch SONiC-VS lab with [containerlab](https://containerlab.dev),
loads the proposed config into each switch, and checks that:

1. the BGP session between the switches comes up,
2. each switch learns the other's loopback through BGP,
3. traffic flows loopback to loopback.

If any check fails, the PR goes red and nothing is deployed.

```
 sw1 (AS 65001)  Ethernet0 10.0.0.0/31  <---->  10.0.0.1/31 Ethernet0  sw2 (AS 65002)
 Loopback0 10.255.0.1/32                                   Loopback0 10.255.0.2/32
```

This document is the deep dive: what runs, in what order, why each piece exists, and
exactly what a green check does and doesn't prove. If you just want to run it, jump to
[Run it yourself](#run-it-yourself).

---

## Table of contents

- [Why this exists](#why-this-exists)
- [End-to-end architecture](#end-to-end-architecture)
- [What happens on every PR, step by step](#what-happens-on-every-pr-step-by-step)
- [Inside one SONiC-VS node](#inside-one-sonic-vs-node)
- [A real bug this pipeline hit, and how it was found](#a-real-bug-this-pipeline-hit-and-how-it-was-found)
- [Repository layout](#repository-layout)
- [Run it yourself](#run-it-yourself)
- [What this does and does not prove](#what-this-does-and-does-not-prove)
- [Further reading / prior art](#further-reading--prior-art)
- [Open gaps and ideas](#open-gaps-and-ideas)

---

## Why this exists

Switch configuration has historically lived outside the discipline that server-side
software takes for granted: version control, code review, and a CI pipeline that
actually exercises the change before it ships. A typo in a BGP neighbor's AS number is
a one-character diff that a human reviewer can easily wave through at the end of a long
day — and on real hardware it is an outage, not a compile error.

This repo is a minimal, working answer to "what would it take to give a switch config
the same pull-request workflow as application code?" It uses:

- **[SONiC](https://sonic-net.github.io/SONiC/)**, the open-source, disaggregated
  network operating system co-developed by Microsoft and now an open community project
  under the Linux Foundation, running on almost every major switch vendor's silicon.
- **[SONiC-VS](https://github.com/sonic-net/sonic-buildimage/tree/master/platform/vs)**,
  SONiC's own virtual-switch platform: the full control plane (`bgpd`, `zebra`,
  `orchagent`, `syncd`, …) built and running as ordinary Linux processes, with a
  software ASIC standing in for real forwarding silicon.
- **[containerlab](https://containerlab.dev)**, which wires SONiC-VS containers
  together into a topology using regular Docker networking, with a `sonic-vs` node
  kind built in.
- **GitHub Actions**, because the whole control plane is x86_64 Linux containers —
  no special lab hardware required, just a CI runner.

The approach is not novel in isolation — containerlab-as-digital-twin and
Batfish-style pre-merge validation are established patterns in the NetDevOps/network-as-code
world (see [Further reading](#further-reading--prior-art)) — but most public examples
pair a generic container router (FRR, Cumulus, Arista cEOS) with Ansible. This repo
pairs **SONiC itself** with the exact JSON (`CONFIG_DB`) format a real SONiC switch
loads, so the config under test is byte-for-byte what would ship to hardware.

## End-to-end architecture

```
┌─────────────────────────────────────────────────────────────────────────────────┐
│  Engineer                                                                        │
│  edits configs/sw1.json or configs/sw2.json, opens a PR                          │
└───────────────────────────────────────┬─────────────────────────────────────────┘
                                         │ pull_request
                                         ▼
┌─────────────────────────────────────────────────────────────────────────────────┐
│  GitHub Actions  (.github/workflows/validate.yml, ubuntu-latest runner)          │
│                                                                                   │
│   1. actions/checkout                                                           │
│   2. install containerlab                                                       │
│   3. restore/populate cached docker-sonic-vs.gz  (actions/cache)                 │
│   4. scripts/get-image.sh   → docker load docker-sonic-vs:latest                │
│   5. scripts/up.sh          → containerlab deploy, wait, config load, re-render │
│   6. scripts/check.sh       → BGP / route / ping assertions, exit 0 or 1         │
│   7. (on failure) dump `show ip bgp summary` from both nodes                    │
│   8. scripts/down.sh        → containerlab destroy, always runs                 │
└───────────────────────────────────────┬─────────────────────────────────────────┘
                                         │ containerlab deploy -t topology.clab.yml
                                         ▼
┌────────────────────────────────┐              ┌────────────────────────────────┐
│  clab-sonic-pr-sw1              │              │  clab-sonic-pr-sw2              │
│  (docker-sonic-vs container)     │◄────eth1────►│  (docker-sonic-vs container)     │
│                                  │  = Ethernet0  │                                  │
│  supervisord runs, in one PID    │              │  supervisord runs, in one PID    │
│  namespace:                      │              │  namespace:                      │
│   - redis-server (CONFIG_DB,     │              │   - redis-server                 │
│     APPL_DB, STATE_DB, …)        │              │   - zebra, bgpd  (FRR)           │
│   - zebra, bgpd  (FRR)           │              │   - bgpcfgd                      │
│   - bgpcfgd                      │              │   - orchagent, fpmsyncd, syncd   │
│   - orchagent, fpmsyncd, syncd   │              │                                  │
│                                  │              │                                  │
│  configs/ bind-mounted at        │              │  configs/ bind-mounted at        │
│  /config (read-only)             │              │  /config (read-only)             │
└──────────────────────────────────┘              └──────────────────────────────────┘
```

Two things make this cheap enough to run on every PR: **each SONiC-VS node is one
container**, about 1 GB of RAM and no special privileges beyond what containerlab
itself needs — so a free GitHub-hosted runner can host the whole 2-node topology.
On real hardware these would be eight-plus separate containers (`database`, `swss`,
`syncd`, `bgp`, `lldp`, `teamd`, `pmon`, `snmp`, …) each with its own lifecycle; the
`-vs` platform collapses them into one container with `supervisord` as PID 1, which
is what makes it light enough for CI but also what Demo 2 (`docs/RUNSHEET.md`)
uses to show where that shortcut leaks.

## What happens on every PR, step by step

| # | Step | File | What it actually does |
|---|---|---|---|
| 1 | Validate JSON | `scripts/up.sh` | `jq empty configs/*.json` — fail fast on a syntax error before spending 2+ minutes on a lab that would never load the file. |
| 2 | Deploy topology | `scripts/up.sh` → `containerlab deploy` | Reads `topology.clab.yml`, starts both `docker-sonic-vs` containers, wires `sw1:eth1 <-> sw2:eth1` as a direct veth pair (SONiC sees this as `Ethernet0` on each side), bind-mounts `configs/` read-only at `/config`. |
| 3 | Wait for SONiC | `scripts/up.sh` | Polls `STATE_DB` (`redis-cli -n 6 hget "PORT_TABLE|Ethernet0" state`) until the port reports `ok`, and `supervisorctl status bgpcfgd` until `RUNNING` — SONiC-VS takes tens of seconds to finish booting its control-plane daemons. |
| 4 | Load the proposed config | `scripts/up.sh` → `config load /config/<node>.json -y` | This is SONiC's own CLI command, the same one a real operator runs. It merges the JSON into `CONFIG_DB` (Redis DB 4). Every daemon that cares about a table it touches reacts to that write. |
| 5 | Advertise loopbacks into BGP | `scripts/up.sh` | See [the bug below](#a-real-bug-this-pipeline-hit-and-how-it-was-found) — this step exists because of something this pipeline caught on its own first real run. |
| 6 | Run the checks | `scripts/check.sh` | BGP session Established (both directions, up to 90s), each loopback learned via BGP (up to 15s), loopback-to-loopback ping (up to 10 tries) — see below. |
| 7 | Report | GitHub Actions | Exit code from `check.sh` becomes the job's pass/fail. On failure, the workflow also dumps `show ip bgp summary`, `show ip interfaces`, the full FRR `show running-config`, and the relevant `CONFIG_DB` keys from both nodes, so a reviewer doesn't have to re-run the job to see why. |
| 8 | Tear down | `scripts/down.sh` | `containerlab destroy --cleanup`, with `if: always()` so a failed run still cleans up the runner. |

`scripts/check.sh` in full:

```bash
wait_bgp sw1 10.0.0.1   # vtysh -c "show ip bgp neighbors <peer> json", retry up to 90s
wait_bgp sw2 10.0.0.0
check_route sw1 10.255.0.2/32   # vtysh -c "show ip route <prefix> json", protocol == bgp, retry up to 15s
check_route sw2 10.255.0.1/32
check_ping  sw1 10.255.0.1 10.255.0.2   # ping -I <loopback> <peer loopback>, retry up to 10x
```

Each check retries on its own schedule rather than sleeping a fixed amount up front,
because BGP session establishment, route propagation, and dataplane programming each
settle at a different, somewhat non-deterministic pace — see the bug below for why
that distinction mattered in practice, not just in theory.

## Inside one SONiC-VS node

A real understanding of *why* the checks above work requires knowing what `config
load` actually sets in motion. This is the same chain `docs/RUNSHEET.md` walks through
live in Demo 2; here it is as reference:

```
config load sw1.json -y
        │
        ▼
  CONFIG_DB (Redis DB 4)   ← DEVICE_METADATA, PORT, INTERFACE, LOOPBACK_INTERFACE, BGP_NEIGHBOR written
        │
        ├──────────────► bgpcfgd  (Python daemon, watches CONFIG_DB tables it cares about)
        │                     │
        │                     ▼
        │                 renders Jinja2 templates (bgpd/templates/general/instance.conf.j2,
        │                 peer-group.conf.j2, …) into incremental `vtysh` commands:
        │                   neighbor 10.0.0.1 remote-as 65002
        │                   neighbor 10.0.0.1 peer-group PEER_V4
        │                   address-family ipv4 unicast / neighbor ... activate
        │                     │
        │                     ▼
        │                   bgpd (FRR)  ← BGP session to the peer forms
        │
        └──────────────► orchagent, via SWSS tables   ← PORT/INTERFACE admin state pushed to the (software) ASIC
                              │
                              ▼
                          syncd  ← programs the software datapath so forwarding actually happens

  BGP learns a route (e.g. 10.255.0.2/32)
        │
        ▼
  fpmsyncd  ← FRR's Forwarding Plane Manager client, picks up the new kernel route
        │
        ▼
  APPL_DB (Redis DB 0): ROUTE_TABLE:10.255.0.2/32
        │
        ▼
  orchagent  ← turns the APPL_DB entry into an ASIC_DB object
        │
        ▼
  ASIC_DB (Redis DB 1)  →  syncd  →  the software datapath forwards to it
```

Every arrow in that chain is something you can read directly with `redis-cli`,
`vtysh`, or `ip route` — there is no proprietary CLI required to see any of it. That's
the premise of Demo 2 (`docs/RUNSHEET.md`): a SONiC switch's control plane is Linux
processes talking to each other over Redis, and the tools you already know for
debugging a server work here too, with caveats documented in that file.

## A real bug this pipeline hit, and how it was found

This section exists because it is more useful than pretending the pipeline was
correct on the first try. The design was reviewed against the SONiC-VS image's
internals before it ever ran (syntax of the scripts, presence of `jq`/`redis-cli`/
`vtysh`, the shape of the `bgpcfgd` templates) — but the SONiC-VS image itself was
never executed end to end until the first real CI run, because it only runs
reliably on x86_64 (see [below](#run-it-yourself)).

That first run showed something subtle: **the BGP session came up Established on both
switches, but zero routes were exchanged in either direction**, even after waiting
well past any reasonable propagation delay. `show ip bgp summary` showed `PfxRcd 0`
and `PfxSnt 0` on a session that had been `Established` for over a minute.

Root cause, found by extracting `bgpd`'s Jinja2 templates
(`bgpd/templates/bgpd.main.conf.j2`) and the `bgpcfgd` Python source directly from
the `docker-sonic-vs` image (`docker create` + `docker cp`, no execution needed) and
comparing them against the actual rendered FRR config (`vtysh -c "show running-config"`
on a live node):

- The `network <loopback>/32` statement that tells BGP to advertise a switch's own
  loopback is written only as part of `bgpd`'s **own startup render** — a full
  Jinja2 template render to a static config file on disk, done once (by SONiC's
  config engine, not by `bgpcfgd`) before `bgpd` ever starts, using whatever
  `CONFIG_DB` looked like at that instant.
- `bgpcfgd` is a separate, always-running daemon that handles **incremental**
  `CONFIG_DB` changes after boot — a neighbor added, an ASN set — by rendering small,
  targeted template fragments and applying them live with `vtysh`. It never re-runs
  the full startup template, so it has no path that ever emits a `network` statement.
- Because this lab boots SONiC-VS with its default (empty) config and only
  afterwards runs `config load` to apply `configs/<node>.json`, the ASN and loopback
  did not exist yet when that one-time static render happened. `bgpcfgd` then
  correctly, incrementally added the BGP session itself (hence `Established`) — but
  the loopback advertisement was never part of any incremental template, so it was
  simply never added.
- The first fix attempt — `supervisorctl restart bgpd` (then `bgpcfgd`), the same
  recovery `docs/RUNSHEET.md` uses live in Demo 2 after deliberately killing `bgpd` —
  **did not work here** and is worth keeping as a lesson: `supervisorctl restart`
  only restarts the *process*, re-reading whatever static config file already sits
  on disk. It doesn't re-run the template engine that produced that file, so the
  restarted `bgpd` came back with the exact same (loopback-less) config as before.
  Confirmed by diffing `show running-config` before and after the restart — identical,
  byte for byte.

This is not a SONiC bug: in production, `config_db.json` is generated from the
network's minigraph *before* the switch ever boots, so `bgpd` always starts with the
final config already in place. It only surfaces here because this lab deliberately
boots with SONiC's defaults and layers a config on top afterward, to mirror "apply a
config change to a running switch" rather than "image a switch from scratch."

The actual fix, in `scripts/up.sh`: advertise each switch's loopback into BGP
directly over `vtysh`, reading the ASN and loopback prefix straight out of the same
`configs/<node>.json` the lab just loaded — the same single command a human operator
would type to patch a running switch:

```bash
asn=$(jq -r '.DEVICE_METADATA.localhost.bgp_asn' "configs/$n.json")
lo=$(jq -r '.LOOPBACK_INTERFACE | keys[] | select(contains("|")) | split("|")[1]' "configs/$n.json")
docker exec "$c" vtysh -c "configure terminal" -c "router bgp $asn" -c "network $lo"
```

A second, smaller issue surfaced in the same run: `check.sh`'s route and ping checks
ran exactly once, immediately after the BGP session reached `Established`, with no
retry. Even with the restart fix, the handful of seconds between "session up" and
"routes actually installed and the dataplane programmed" was enough to make the
check flaky. Both `check_route` and `check_ping` now retry for a few seconds before
declaring failure, the same pattern `wait_bgp` already used for the session itself.

Nothing about the demo's story changed because of this — the fix makes the *green*
case reliably green, and the deliberately broken AS number in the *red* PR still
fails the same way it was designed to (the session never reaches `Established` at
all, so it isn't affected by either issue above).

## Repository layout

| Path | Purpose |
|---|---|
| `configs/sw1.json`, `configs/sw2.json` | `CONFIG_DB` deltas: `DEVICE_METADATA` (ASN, role), `PORT` admin state, `INTERFACE` IP, `LOOPBACK_INTERFACE`, `BGP_NEIGHBOR`. This is what a PR changes. |
| `topology.clab.yml` | The containerlab topology: two `sonic-vs` nodes, one link, `configs/` bind-mounted read-only at `/config`. |
| `scripts/get-image.sh` | Downloads and `docker load`s the SONiC-VS image (idempotent — skips if already loaded). |
| `scripts/up.sh` | Deploys the lab, waits for SONiC to be ready, loads each config, advertises each loopback into BGP. |
| `scripts/check.sh` | The actual tests: BGP session state, route presence, reachability. Exit 0 or 1. |
| `scripts/down.sh` | Tears the lab down. Safe to run any time, including against a lab that's already gone. |
| `.github/workflows/validate.yml` | The CI pipeline described above. |
| `.devcontainer/devcontainer.json` | Codespaces config: a containerlab-ready devcontainer, 4 CPU / 16 GB, auto-downloads the SONiC-VS image on create. |
| `docs/RUNSHEET.md` | The booth demo script this repo was built for — narration, commands, and what to say when something breaks live. |

## Run it yourself

You need an x86_64 Linux machine with Docker and about 8 GB of free RAM — **SONiC-VS
does not run reliably on Apple Silicon** (or other non-x86_64 hosts); QEMU-level
emulation is slow enough that the control-plane daemons can crash under their own
supervisord-managed restart timers. The two supported paths are:

- **GitHub Actions** — already wired up, runs on every PR automatically.
- **GitHub Codespaces** — open this repo in a 4-core Codespace (`.devcontainer/`
  takes care of installing containerlab and pre-downloading the image) and run the
  same scripts a human would:

```bash
bash scripts/get-image.sh   # download + load SONiC-VS (about 240 MB, once)
bash scripts/up.sh          # deploy the lab, load configs/*.json, advertise loopbacks
bash scripts/check.sh       # run the checks
bash scripts/down.sh        # tear it down
```

On a plain (non-Codespaces) Linux host, containerlab typically needs root:
`CLAB="sudo containerlab" bash scripts/up.sh`.

## What this does and does not prove

SONiC-VS has **no ASIC**. A green run proves:

- the config is syntactically and semantically valid enough for SONiC to load it,
- the control plane converges (BGP comes up, routes propagate),
- traffic flows end to end through the software datapath.

It does **not** prove anything about real hardware forwarding, buffer behavior,
optics, scale, or performance under load. Use it to catch the mistakes engineers
actually make by hand — typos, wrong peer ASNs, wrong masks, a forgotten
`admin_status` — before they reach a maintenance window. It is a fast, cheap first
gate, not a replacement for a staged hardware rollout.

## Further reading / prior art

This pattern — validate a proposed network config in a disposable, container-based
"digital twin" before it merges — is an established part of the NetDevOps and
network-as-code toolset, not something invented for this repo:

- [Building a Network Digital Twin with Batfish, Containerlab, and SuzieQ](https://dev.to/firstpasslab/building-a-network-digital-twin-with-batfish-containerlab-and-suzieq-a-practical-guide-17ol) — the closest published analog to this repo's shape: a PR loads a proposed config into a disposable topology before merge.
- [Containerlab](https://containerlab.dev) and [Nokia's write-up on fitting it into CI/CD](https://www.nokia.com/blog/powering-the-new-netops-era-with-containerlab/).
- [sonic-net/sonic-mgmt](https://github.com/sonic-net/sonic-mgmt) — SONiC's own community test framework; thousands of `pytest`-based cases run against much larger physical and virtual testbeds. This repo is a minimal, single-purpose cousin of that idea, built to run in a few minutes on a free CI runner rather than hours on dedicated lab hardware.
- [ipSpace.net: What Are You Going to Test in a Network Automation CI/CD Pipeline?](https://blog.ipspace.net/2021/12/ci-cd-network-automation-tests/) and [APNIC: Employing Network Validation](https://blog.apnic.net/2021/12/13/how-to-employing-network-validation/) — on pipeline design and gating order (fast syntax/schema checks before anything that spins up a topology).
- [TechTarget: Batfish use cases for network validation and testing](https://www.techtarget.com/it-infrastructure/feature/Batfish-use-cases-for-network-validation-and-testing) — a static-analysis complement to the dynamic, "actually bring the session up" approach this repo takes; see [Open gaps and ideas](#open-gaps-and-ideas).
- [SONiC config_db YANG validation design doc](https://github.com/sonic-net/SONiC/blob/master/doc/config_yang_validation/config_db_yang_validation.md) — SONiC's own in-progress work on schema-validating `CONFIG_DB` changes against its YANG models.

## Open gaps and ideas

Not shown in the live booth demo — kept here for anyone who clones this repo and
wants to extend it. None of these are criticisms of the demo's scope (it was built
to prove one narrow, honest point in under 8 minutes); they're the next things a real
adoption of this pattern would need.

**Before the lab even boots:**
- No static/schema validation stage. A fast `jq empty` catches JSON syntax errors but
  nothing semantic (an invalid ASN range, a malformed CIDR, a `BGP_NEIGHBOR` pointing
  at an interface that doesn't exist). SONiC's own `sonic-yang-models` plus
  `generic_config_updater` can validate a `CONFIG_DB` change against real YANG
  schemas; wiring that in as a sub-second pre-flight step (before paying for a
  multi-minute containerlab deploy) is the highest-value next step here, and is the
  gating order every network-CI write-up above recommends.
- No policy/compliance layer (Batfish-style "does this config violate an intent",
  or simpler OPA/Conftest-style rules — e.g. "every `BGP_NEIGHBOR` must set an
  explicit `holdtime`"). This repo only checks "does it work," never "should it be
  allowed."

**In the lab:**
- Only a 2-node, single-link topology. SONiC-VS containers are light enough
  (~1 GB RAM each) that a 4–8 node fabric fits on a single CI runner; nothing here
  tests multi-hop iBGP/eBGP, ECMP, or a spine-leaf shape.
- No negative/chaos testing beyond the one deliberately-broken PR this demo ships
  with: no link-flap test, no process-crash-and-recover test (Demo 2 does this
  *manually* and *live*; it isn't automated as a CI check here), no test that a
  config change doesn't regress an *existing*, previously-passing session.
- No multi-branch/version matrix. CI always pulls `branchName=master`; there's no
  check against a pinned stable SONiC release, so an upstream regression in
  `master` can turn this pipeline red without any change in this repo (this is a
  real risk — pin a tested branch/build for anything beyond a demo).
- No traffic-generator-based dataplane test (e.g. TRex, Ixia/Keysight, or even
  `iperf3`) — only ICMP. SONiC's own `sonic-mgmt` test suite integrates real traffic
  generators for line-rate and convergence testing; this repo's ping check proves
  "a packet arrived," not "packets arrive at line rate."

**After the lab:**
- No drift detection. Nothing here compares this repo's `configs/*.json` against
  what a *real* switch is actually running — the GitOps "intended vs. running state"
  reconciliation loop that tools like Juniper Apstra or an Argo CD-style controller
  provide for infrastructure is a natural next layer once configs are deployed from
  this same source of truth.
- No rollback automation. A red PR blocks a *merge*; nothing here automates
  reverting a config that already reached a real switch and then started failing
  these same checks on a later re-run.
- No secrets/credential scanning on `configs/*.json`. Harmless for this demo's BGP
  config, but a different `CONFIG_DB` table (e.g. `SNMP_COMMUNITY`, `TACPLUS_SERVER`)
  could carry something sensitive; a repo meant for real configs should lint for
  that before merge, not after.
- No deploy step. This pipeline deliberately stops at "safe to merge" (see
  `docs/RUNSHEET.md`'s own FAQ on this). Closing the loop to an actual `config load`
  or gNMI push against real hardware, gated on this same green check, is the obvious
  next milestone and was out of scope only because of time, not because it's hard.
