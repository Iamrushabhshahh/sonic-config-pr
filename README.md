# Your Switch Config Deserves a Pull Request

Test SONiC configuration changes in a pull request, before they reach a real switch.

Every PR that touches `configs/` spins up a two-switch SONiC-VS lab with containerlab, loads the proposed config into each switch, and checks that:

1. the BGP session between the switches comes up,
2. each switch learns the other's loopback through BGP,
3. traffic flows loopback to loopback.

If any check fails, the PR goes red and nothing is deployed.

```
 sw1 (AS 65001)  Ethernet0 10.0.0.0/31  <---->  10.0.0.1/31 Ethernet0  sw2 (AS 65002)
 Loopback0 10.255.0.1/32                                   Loopback0 10.255.0.2/32
```

## Run it yourself

You need an x86_64 Linux machine with Docker and about 8 GB of free RAM (SONiC-VS does not run on Apple Silicon). The easiest option is **GitHub Codespaces**: open this repo in a 4-core codespace and everything is installed for you.

```bash
bash scripts/get-image.sh   # download + load SONiC-VS (about 240 MB, once)
bash scripts/up.sh          # deploy the lab and load configs/*.json
bash scripts/check.sh       # run the checks
bash scripts/down.sh        # tear it down
```

On a plain Linux host, containerlab needs root: `CLAB="sudo containerlab" bash scripts/up.sh`.

## How it works

| File | What it does |
|---|---|
| `configs/sw1.json`, `configs/sw2.json` | The switch config, in SONiC's own CONFIG_DB format. This is what you change in a PR. |
| `topology.clab.yml` | Two SONiC-VS containers wired back to back. |
| `scripts/up.sh` | Deploys the lab, waits for SONiC, loads each config with `config load`. |
| `scripts/check.sh` | The tests. Add your own here. |
| `.github/workflows/validate.yml` | Runs all of the above on every PR. |

## What this does **not** prove

SONiC-VS has no ASIC. A green run tells you the config is valid and the control plane converges. It tells you nothing about hardware forwarding, buffers, optics, performance or behaviour under load. Use it to catch mistakes early, not as a replacement for a staged hardware rollout.
