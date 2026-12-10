# SONiC booth run sheet: Thu 10 Dec 2026, SONiC Booth, ONE Summit

| Time | Demo |
|---|---|
| **13:15–15:45** | Demo 1: *Your Switch Config Deserves a Pull Request* |
| **16:00–18:30** | Demo 2: *A Switch Is Just Containers* |

Co-speaker on both: **Manas Sharma**. Agree in the morning who talks and who drives the keyboard.

Each demo is a **loop of about 8 minutes**. People walk up mid-loop, so start again whenever a new group arrives.

---

## Morning prep (09:00–12:30). Do this before anything else.

The lab files are **untested**: I could inspect the SONiC image but was not allowed to run the switches. So the dry run below is the most important hour of your day.

1. **09:00 Create the repo.** On GitHub, create a **public** repo `sonic-config-pr` (public = free Actions minutes). Upload every file from the zip, keeping the folders (`.github/workflows/`, `.devcontainer/`, `configs/`, `scripts/`, `docs/`). Commit to `main`.
2. **09:15 Open a Codespace** on `main`: green **Code** button → **Codespaces** → **⋯** → **New with options** → machine type **4-core**. Wait for setup to finish; it downloads SONiC automatically (about 5 minutes).
3. **09:25 Dry run** in the Codespace terminal:
   ```bash
   bash scripts/up.sh
   bash scripts/check.sh
   ```
   You want `ALL CHECKS PASSED`. If `up.sh` says permission denied, run `export CLAB="sudo containerlab"` once and try again. **If anything else fails, send me the full output straight away.**
4. **09:45 Make the two demo PRs** (GitHub web editor is fine):
   - **Green PR:** branch `tune-bgp-timers`. In **both** `configs/sw1.json` and `configs/sw2.json` change `"keepalive": "3"` → `"10"` and `"holdtime": "9"` → `"30"`. Title: *Tune BGP timers*.
   - **Red PR:** branch `typo-peer-asn`. In `configs/sw1.json` only, change the neighbour `"asn": "65002"` → `"65020"`. Title: *Update sw2 peer details*. (A one-digit typo that looks harmless in review.)
   - Wait for both Actions runs to finish (about 5 minutes). Green should pass and red should fail at **Check BGP and reachability**.
5. **10:15 Rehearse Demo 2** in the Codespace (commands below), especially the "break bgpd" step.
6. **10:45 Record backups.** On the Mac, use QuickTime → File → New Screen Recording, one clip per demo. If the Wi-Fi or Codespace dies at the booth, play the clip and narrate over it.
7. **11:15 QR code** to the repo URL on your phone or a printed card.
8. **Before 13:00:** at the booth, connect the Mac to a big screen if there is one. Increase the terminal font (⌘+ three times). Keep the Codespace open in a browser tab and the PR page in another.

Free Codespaces quota on a personal account covers about 30 hours of a 4-core machine per month. **Stop the Codespace when you're done** (Codespaces page → ⋯ → Stop).

---

## Demo 1: Your Switch Config Deserves a Pull Request (13:15–15:45)

**Tabs open:** (1) repo `configs/sw1.json`, (2) green PR, (3) red PR → Actions log, (4) Codespace terminal.

**Hook (0:00, say it as people arrive):**
> "Quick question: who has changed a switch config at 2 am, with the rollback plan open in another window? Servers stopped working like that years ago. Let me show you a switch that gets a pull request instead."

**1. This is the switch config (0:30).** Tab 1, `configs/sw1.json`.
> "This is sw1's whole job: its BGP AS number, one interface, a loopback and one BGP neighbour. It's SONiC's own format, the same JSON a real switch loads. And it lives in Git."

**2. A good change (1:30).** Tab 2, green PR → Checks → open the run → expand **Check BGP and reachability**.
> "Someone tunes the BGP timers. The pipeline starts two real SONiC switches in containerlab, loads the new config, and checks three things: the session comes up, the routes arrive, and traffic flows. Green. Safe to merge."

Point at the `PASS` lines.

**3. A broken change (3:00).** Tab 3, red PR → **Files changed**.
> "Now the interesting one. One digit: 65002 became 65020. Would you catch that in review at 6 pm on a Friday?"

Then **Checks** → the failed step:
> "The lab caught it. `BGP to 10.0.0.1 is 'Idle'`: sw1 is expecting the wrong AS, so the session never forms. This is the outage that didn't happen. It never got near a switch."

(Dry-run note: the actual state shown is `Idle`, not `Active` — say `Idle`, it's what's on screen.)

**4. Live, if someone asks "is it real?" (4:30).** Tab 4, Codespace:
```bash
docker ps                      # two SONiC switches running right here
bash scripts/check.sh          # same checks, live, against the good config
```

**5. What it does NOT prove (6:00). Always say this.**
> "SONiC-VS has no ASIC. This proves the config is valid and the control plane converges. It does not prove hardware forwarding, buffers, optics or performance. It catches the mistakes we actually make, like typos, wrong peers and wrong masks, before a maintenance window. It isn't a replacement for a staged rollout."

**6. Close (7:00).**
> "The repo is public. Fork it, put your own configs in `configs/`, add your own checks to `check.sh`." Show the QR code.

**Questions you'll probably get:**
- *"Does it scale to a real fabric?"* Containers are about 1 GB of RAM each, so 4 to 8 switches fit on a CI runner. A full fabric needs a bigger self-hosted runner.
- *"Why not just validate the JSON schema?"* A schema check passes the typo: 65020 is a perfectly valid AS number. Only bringing the session up shows it's the wrong one.
- *"How do you deploy after merge?"* That's the next step: same file, pushed with `config load` or a tool like Ansible or gNMI. This demo stops at "safe to merge".

---

## Demo 2: A Switch Is Just Containers (16:00–18:30)

**Setup at 15:50** in the Codespace (keep the lab running for the whole slot):
```bash
git checkout main && bash scripts/up.sh && bash scripts/check.sh
```
Open **two terminal tabs**, one for sw1 and one for sw2:
```bash
docker exec -it clab-sonic-pr-sw1 bash     # tab A
docker exec -it clab-sonic-pr-sw2 bash     # tab B
```

**Hook (0:00):**
> "If you've ever debugged a failing pod, you already know most of what you need to debug a switch. Let me prove it."

**1. What is running? (0:30)** Tab A:
```bash
supervisorctl status
```
> "These are the services that make up the switch: `redis-server` is the database, `orchagent` and the `*mgrd` daemons are the switch state service (swss), `syncd` talks to the ASIC, `bgpd` and `zebra` are FRR, and `lldpd` is LLDP. On real SONiC hardware, `docker ps` shows each group as its own container: database, swss, syncd, bgp, lldp, teamd, pmon, snmp. **In this virtual switch they're processes inside one container.** That's the first place the comparison bends."

**2. The whole config is in Redis (1:30).**
```bash
redis-cli -n 4 keys '*' | sort | head -20     # CONFIG_DB
redis-cli -n 4 hgetall 'BGP_NEIGHBOR|10.0.0.1'
redis-cli -n 4 hgetall 'DEVICE_METADATA|localhost'
```
> "Database 4 is CONFIG_DB: the switch's intended config, as plain key-value pairs. No vendor CLI needed. `redis-cli` is enough."

**3. Follow one route down the stack (2:30).**
```bash
vtysh -c 'show ip route 10.255.0.2/32'             # 1. FRR learned it from BGP
redis-cli -n 0 keys 'ROUTE_TABLE:10.255.0.2*'      # 2. APPL_DB, written by fpmsyncd
redis-cli -n 0 hgetall "$(redis-cli -n 0 keys 'ROUTE_TABLE:10.255.0.2*' | head -1)"
redis-cli -n 1 keys '*ROUTE_ENTRY*10.255.0.2*'     # 3. ASIC_DB, written by orchagent for syncd
ip route show 10.255.0.2                           # 4. the Linux kernel
```
> "BGP hears the route, FRR hands it to fpmsyncd, fpmsyncd writes it to APPL_DB, orchagent turns it into an ASIC object, and syncd programs the chip. Every step is something you can read."

**4. Watch the wire (4:00).**
```bash
tcpdump -ni Ethernet0 -c 6 tcp port 179
```
> "BGP keepalives every 3 seconds, on an interface called Ethernet0. It's the same tcpdump you'd use on any Linux box."

**5. Break it (5:00).** Tab B (sw2):
```bash
supervisorctl stop bgpd
```
Tab A (sw1):
```bash
watch -n1 "vtysh -c 'show ip bgp summary' | tail -4"
```
*(Dry-run note: stopping the process tears down its TCP socket, so sw1 sees the session drop almost immediately — don't say "within 9 seconds, the hold time," the hold timer never gets the chance to fire. Say: "the session breaks the instant the process dies.")* Press Ctrl-C, then:
```bash
redis-cli -n 0 keys 'ROUTE_TABLE:10.255.0.2*'     # gone from APPL_DB
```
**Bring it back.** Tab B:
```bash
supervisorctl start bgpd
supervisorctl restart bgpcfgd       # re-pushes BGP config from CONFIG_DB into the fresh bgpd
vtysh -c "configure terminal" -c "router bgp 65002" -c "network 10.255.0.2/32"
```
Tab A: `vtysh -c 'show ip bgp summary'` should show Established again within about 15 seconds.

*(Dry-run note — this third line is required, and it's the same bug Demo 1's pipeline caught: a fresh `bgpd` only ever gets its loopback "network" advertisement from its own one-time startup render, never from `bgpcfgd`'s incremental updates. Skip this line and the session comes back `Established` with `PfxRcd 0`/`PfxSnt 0` — looks fixed, but `show ip route 10.255.0.2/32` says "Network not in table" and the ping still fails. If someone asks why you typed that third command, that's a good thing to say out loud — it's the same root cause as the pipeline catch in Demo 1, showing up twice in one day.)*

> "Notice I had to restart bgpcfgd too, and re-advertise the loopback by hand. A fresh bgpd starts without it; bgpcfgd re-pushes the neighbor itself but never the loopback statement — that one only gets rendered once, at boot. **Restart order matters, and a restart doesn't always get you back to where you started.** These are not independent pods, and that's the second place the comparison breaks."

**If it doesn't come back (session *or* routes/ping) within 30 seconds:** turn it into the lesson ("this is exactly why restart order — and what actually gets restored — matters") and reset the lab in a third tab:
```bash
bash scripts/down.sh && bash scripts/up.sh
```

**6. Where the mental model breaks (6:30). Always say this.**
> "Three things carry over: `docker`/`supervisorctl` to see what's running, `redis-cli` to read state, and `tcpdump` and logs. Three things will mislead you: these containers share state through Redis and must restart in order; a virtual switch has no ASIC, so forwarding problems on real hardware won't show up here; and `kubectl`-style 'just delete it and let it come back' can take a switch's traffic down."

**Questions you'll probably get:**
- *"Can I `docker restart bgp` on a real switch?"* Use `sudo systemctl restart bgp`. systemd handles the dependencies; a bare `docker restart` can leave services out of step.
- *"Where are the logs?"* `/var/log/syslog` on hardware. Here, `supervisorctl tail -f bgpcfgd` or `tail -f /var/log/syslog` inside the container.
- *"Can I get this into Prometheus or Grafana?"* Yes, through SONiC's gNMI telemetry service. That's a talk of its own.

---

## If things go wrong at the booth

| Problem | Do this |
|---|---|
| Wi-Fi drops | Phone hotspot. If that fails, play the recorded clip and narrate over it. |
| Codespace stopped (idle timeout) | Reopen it, then `bash scripts/up.sh` (about 2 minutes). Talk through the PR pages meanwhile. |
| A check fails unexpectedly | Run `bash scripts/down.sh && bash scripts/up.sh && bash scripts/check.sh`. |
| Nobody at the booth | Leave the green and red PR pages side by side on screen. They explain themselves. |
