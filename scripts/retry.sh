#!/bin/sh
set -u

n="${1:?usage: retry.sh <attempts> <cmd> [args...]}"
shift

i=1
while :; do
  if "$@"; then
    exit 0
  fi
  if [ "$i" -ge "$n" ]; then
    echo "retry: gave up after $i attempts: $*" >&2
    exit 1
  fi
  echo "retry: attempt $i/$n failed: $*" >&2
  i=$((i + 1))
  sleep $((i * 5))
done
