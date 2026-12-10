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

# bgpcfgd applies BGP_NEIGHBOR/DEVICE_METADATA changes incrementally (it's how the
# session itself comes up), but the loopback "network" advertisement is only ever
# written by bgpd's own one-time startup render, from whatever CONFIG_DB looked like
# the moment bgpd first started -- before our config existed. bgpcfgd never
# re-issues it afterwards, and restarting bgpd just reloads that same stale startup
# file from disk rather than re-rendering it. So the session comes up Established
# but carries zero routes. Add the advertisement by hand, from the same config file
# the lab just loaded, the same way a human operator would patch a running switch.
for n in $NODES; do
  c="clab-$LAB-$n"
  asn=$(jq -r '.DEVICE_METADATA.localhost.bgp_asn' "configs/$n.json")
  lo=$(jq -r '.LOOPBACK_INTERFACE | keys[] | select(contains("|")) | split("|")[1]' "configs/$n.json")
  echo "Advertising $n's loopback ($lo) into BGP $asn"
  docker exec "$c" vtysh -c "configure terminal" -c "router bgp $asn" -c "network $lo"
done

echo "Lab is up. Run scripts/check.sh"
