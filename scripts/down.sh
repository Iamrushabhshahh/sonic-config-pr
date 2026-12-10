#!/usr/bin/env bash
# Tear down the lab. Safe to run at any time.
cd "$(dirname "$0")/.."
${CLAB:-containerlab} destroy -t topology.clab.yml --cleanup || true
