#!/usr/bin/env bash
# tear the lab down, safe to run any time
cd "$(dirname "$0")/.."
${CLAB:-containerlab} destroy -t topology.clab.yml --cleanup || true
