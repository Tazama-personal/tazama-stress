#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
#
# Set env vars in Tazama env files on .32 and RECREATE the affected containers.
#
#   ./apply-env.sh "<env-file>[,<env-file>...]" "KEY=VALUE[;KEY=VALUE...]" "<service>[ <service>...]"
#
# e.g.  ./apply-env.sh tp.env "LOCAL_CACHE_ENABLED=true" tp
#       ./apply-env.sh "ed.env,tadp.env" "APM_ACTIVE=false" "ed tadp"
#
# Two things this gets right that a naive edit does not:
#   1. Appending a key to a file with no trailing newline corrupts the last line
#      (CORS_POLICY=demoSIDECAR_HOST=... happened for real). We normalise first.
#   2. env_file changes require `docker compose up -d` (RECREATE). `docker restart`
#      reuses the container's baked-in environment and silently changes nothing.
set -uo pipefail

FILES=${1:?env files, comma-separated}
PAIRS=${2:?KEY=VALUE pairs, semicolon-separated}
SERVICES=${3:?services to recreate, space-separated}
# auth is via ~/.ssh/id_tazama (see config.tazama); no password needed
CORE=${CORE:-core}
STACK=${STACK:-/opt/tazama-stack}
SSHCFG=${SSHCFG:-$HOME/.ssh/config.tazama}
S="ssh -F $SSHCFG"

COMPOSE="docker compose -p tazama \
 -f docker-compose.base.infrastructure.yaml \
 -f docker-compose.base.override.yaml \
 -f docker-compose.full.cfg.yaml \
 -f docker-compose.hub.core.yaml \
 -f docker-compose.full.rules.yaml \
 -f docker-compose.utils.pgadmin.yaml \
 -f docker-compose.utils.hasura.yaml"

echo "== applying env changes =="
IFS=',' read -ra FARR <<< "$FILES"
IFS=';' read -ra PARR <<< "$PAIRS"

for f in "${FARR[@]}"; do
  for p in "${PARR[@]}"; do
    k=${p%%=*}; v=${p#*=}
    $S root@$CORE bash -s <<EOF
set -e
cd $STACK/env
[ -f "$f" ] || { echo "  MISSING $f"; exit 1; }
cp -n "$f" "$f.pre-tuning" 2>/dev/null || true
# normalise: guarantee a trailing newline before any append
[ -n "\$(tail -c1 "$f")" ] && printf '\n' >> "$f"
if grep -qE "^[[:space:]]*$k=" "$f"; then
  sed -i -E "s|^[[:space:]]*$k=.*|$k=$v|" "$f"
  echo "  $f: set $k=$v"
else
  printf '%s=%s\n' "$k" "$v" >> "$f"
  echo "  $f: added $k=$v"
fi
grep -nE "^$k=" "$f" | sed 's/^/      /'
EOF
  done
done

echo "== recreating: $SERVICES =="
$S root@$CORE "cd $STACK && $COMPOSE up -d --no-deps $SERVICES 2>&1 | tail -20"

echo "== verifying the new values are actually baked into the containers =="
for svc in $SERVICES; do
  echo "  [$svc]"
  $S root@$CORE "docker inspect tazama-${svc}-1 --format '{{json .Config.Env}}' 2>/dev/null \
    | tr ',' '\n' | grep -oE '\"($(echo "$PAIRS" | sed 's/=[^;]*//g' | tr ';' '|'))=[^\"]*' | tr -d '\"'" \
    | sed 's/^/      /'
  $S root@$CORE "docker inspect tazama-${svc}-1 --format '      started={{.State.StartedAt}} restarts={{.RestartCount}}'"
done
