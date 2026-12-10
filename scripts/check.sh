#!/usr/bin/env bash
# The tests a config change must pass before it may reach a real switch.
#   1. BGP session sw1 <-> sw2 is Established (both sides)
#   2. Each switch learned the other's loopback via BGP
#   3. Loopback-to-loopback ping works (control plane AND forwarding)
set -uo pipefail

LAB=sonic-pr
TIMEOUT="${TIMEOUT:-90}"
fail=0

sw() { docker exec "clab-$LAB-$1" "${@:2}"; }

wait_bgp() {  # node peer
  local node=$1 peer=$2 state=""
  for i in $(seq 1 "$TIMEOUT"); do
    state=$(sw "$node" vtysh -c "show ip bgp neighbors $peer json" 2>/dev/null | jq -r --arg p "$peer" '.[$p].bgpState // "missing"')
    [ "$state" = "Established" ] && { echo "PASS  $node: BGP to $peer is Established"; return 0; }
    sleep 1
  done
  echo "FAIL  $node: BGP to $peer is '$state' after ${TIMEOUT}s"
  sw "$node" vtysh -c "show ip bgp summary" | sed 's/^/        /'
  return 1
}

check_route() {  # node prefix
  local node=$1 prefix=$2
  for i in $(seq 1 15); do
    if sw "$node" vtysh -c "show ip route $prefix json" | jq -e --arg p "$prefix" '.[$p][0].protocol == "bgp"' >/dev/null 2>&1; then
      echo "PASS  $node: learned $prefix via BGP"
      return 0
    fi
    sleep 1
  done
  echo "FAIL  $node: no BGP route to $prefix"; return 1
}

check_ping() {  # node src dst
  for i in $(seq 1 10); do
    if sw "$1" ping -c 3 -W 2 -I "$2" "$3" >/dev/null 2>&1; then
      echo "PASS  $1: ping $2 -> $3"
      return 0
    fi
  done
  echo "FAIL  $1: ping $2 -> $3"; return 1
}

echo "== Checking the change =="
wait_bgp sw1 10.0.0.1 || fail=1
wait_bgp sw2 10.0.0.0 || fail=1
check_route sw1 10.255.0.2/32 || fail=1
check_route sw2 10.255.0.1/32 || fail=1
check_ping sw1 10.255.0.1 10.255.0.2 || fail=1

if [ "$fail" = 0 ]; then
  echo "== ALL CHECKS PASSED: safe to merge =="
else
  echo "== CHECKS FAILED: this change would have broken the network =="
fi
exit $fail
