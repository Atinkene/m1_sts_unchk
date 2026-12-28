#!/usr/bin/env bash
# Arrête proprement les deux VM.
. "$(dirname "$0")/commun.sh"
nas 'sudo poweroff' || true; sauv 'sudo poweroff' || true
