# Your Switch Config Deserves a Pull Request

Open a PR against a SONiC switch config and a real two-switch BGP lab checks it before it goes anywhere near a switch.

I'm a DevOps engineer, not a network engineer. I got curious whether a switch config could go through the same PR workflow as app code, so I built this to find out.

```
 sw1 (AS 65001)  Ethernet0 10.0.0.0/31  <---->  10.0.0.1/31 Ethernet0  sw2 (AS 65002)
 Loopback0 10.255.0.1/32                                   Loopback0 10.255.0.2/32
```

Needs an x86_64 Linux box with Docker — SONiC-VS doesn't run reliably on Apple Silicon. Easiest is a GitHub Codespace on this repo.

```bash
bash scripts/get-image.sh   # grab + load SONiC-VS, once
bash scripts/up.sh          # deploy the lab, load configs/*.json
bash scripts/check.sh       # run the checks
bash scripts/down.sh        # tear it down
```

SONiC-VS has no ASIC. Green means the config is valid and BGP converges — it says nothing about real hardware forwarding or performance. It catches the mistakes I actually make, like a wrong peer AS, before they reach a switch.

Fork it, put your own configs in `configs/`, and add your own checks to `check.sh`.
