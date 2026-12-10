#!/usr/bin/env bash
# Deploy the two-switch lab, wait until SONiC is ready, then load configs/<node>.json into CONFIG_DB.
set -euo pipefail
cd "$(dirname "$0")/.."

LAB=sonic-pr
NODES="sw1 sw2"
CLAB="${CLAB:-containerlab}"   # in CI: CLAB="sudo containerlab"

for n in $NODES; do
  jq empty "configs/$n.json" || { echo "FAIL: configs/$n.json is not valid JSON"; exit 1; }
done

$CLAB deploy -t topology.clab.yml --reconfigure

for n in $NODES; do
  c="clab-$LAB-$n"
  echo -n "Waiting for $n (port Ethernet0 and bgpcfgd)"
  for i in $(seq 1 90); do
    port=$(docker exec "$c" redis-cli -n 6 hget "PORT_TABLE|Ethernet0" state 2>/dev/null || true)
    cfgd=$(docker exec "$c" supervisorctl status bgpcfgd 2>/dev/null | awk '{print $2}' || true)
    if [ "$port" = "ok" ] && [ "$cfgd" = "RUNNING" ]; then echo " ready"; break; fi
    echo -n "."; sleep 2
    if [ "$i" = 90 ]; then echo; echo "FAIL: $n did not become ready in 3 minutes"; exit 1; fi
  done
done

for n in $NODES; do
  echo "Applying configs/$n.json to $n"
  docker exec "clab-$LAB-$n" config load "/config/$n.json" -y
done

# bgpd's own startup render is where the loopback "network" (advertise) statement
# comes from; config load only pokes CONFIG_DB, so a bgpd that was already running
# before the ASN/loopback existed never gets that statement. Restarting bgpd (then
# bgpcfgd, to re-push the neighbor/peer-group config into the fresh bgpd) forces
# both to re-render from the CONFIG_DB state that now includes our config.
for n in $NODES; do
  c="clab-$LAB-$n"
  echo "Restarting bgpd and bgpcfgd on $n to pick up the loaded config"
  docker exec "$c" supervisorctl restart bgpd
  docker exec "$c" supervisorctl restart bgpcfgd
done

for n in $NODES; do
  c="clab-$LAB-$n"
  echo -n "Waiting for $n (bgpcfgd back up after restart)"
  for i in $(seq 1 60); do
    cfgd=$(docker exec "$c" supervisorctl status bgpcfgd 2>/dev/null | awk '{print $2}' || true)
    if [ "$cfgd" = "RUNNING" ]; then echo " ready"; break; fi
    echo -n "."; sleep 2
    if [ "$i" = 60 ]; then echo; echo "FAIL: $n's bgpcfgd did not come back in 2 minutes"; exit 1; fi
  done
done

echo "Lab is up. Run scripts/check.sh"
