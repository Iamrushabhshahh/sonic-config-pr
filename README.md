# Your Switch Config Deserves a Pull Request

Validate SONiC switch configuration changes in a pull request, against a live two-switch BGP lab, before they reach production hardware.

Every proposed change is deployed into a disposable SONiC-VS lab and checked against real BGP session state, learned routes, and end-to-end reachability — the same review discipline already standard for application code.

```
 sw1 (AS 65001)  Ethernet0 10.0.0.0/31  <---->  10.0.0.1/31 Ethernet0  sw2 (AS 65002)
 Loopback0 10.255.0.1/32                                   Loopback0 10.255.0.2/32
```

Requires an x86_64 Linux host with Docker (SONiC-VS does not run reliably on Apple Silicon). A GitHub Codespace on this repo is the quickest way to get one.

```bash
bash scripts/get-image.sh   # download and load the SONiC-VS image, once
bash scripts/up.sh          # deploy the lab and apply configs/*.json
bash scripts/check.sh       # run the validation checks
bash scripts/down.sh        # tear the lab down
```

SONiC-VS has no ASIC. A passing run confirms the config is valid and the control plane converges — it says nothing about hardware forwarding, buffering, or performance under load. It is a fast first gate, not a replacement for staged hardware validation.

Extend it by adding your own configs under `configs/` and your own checks to `check.sh`.
