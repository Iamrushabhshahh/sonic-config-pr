#!/usr/bin/env bash
# Destroy the lab. Safe to run any time.
cd "$(dirname "$0")/.."
${CLAB:-containerlab} destroy -t topology.clab.yml --cleanup || true
