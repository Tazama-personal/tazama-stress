#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
#
# Apply or remove the pool-bound shim across every container that talks to
# Postgres. See patch-pg-poolmax.js for why the pools need bounding.
#
#   ./pg-poolmax.sh status
#   ./pg-poolmax.sh on [max]    # default 4
#   ./pg-poolmax.sh off
#
# Like the autoname shim, this lives in each container's writable layer: it
# survives `docker restart`, is reverted by `docker compose up -d`, and is
# invisible to `docker inspect`. Run `status` before any sweep.
#
# PG_POOL_MAX has to reach the process, and env changes require a recreate --
# which would wipe the patch. So the shim's built-in default (4) is what applies
# here, and `on <max>` bakes the requested value into the shim instead of
# relying on the environment.
set -uo pipefail

ACTION=${1:?usage: pg-poolmax.sh status|on|off [max]}
MAXCONN=${2:-4}
CORE=${CORE:-core}
SSHCFG=${SSHCFG:-$HOME/.ssh/config.tazama}
S="ssh -F $SSHCFG"
PGLIB=/home/app/node_modules/pg/lib/index.js
LIBDIR="$(cd "$(dirname "$0")" && pwd)"

case "$ACTION" in
status)
  $S root@$CORE "pat=0; clean=0; miss=0
    for c in \$(docker ps -a --format '{{.Names}}' | grep -E '^tazama-'); do
      if docker cp \"\$c:$PGLIB\" /tmp/_pg.js 2>/dev/null; then
        if grep -q __pgPoolMaxPatch /tmp/_pg.js; then
          pat=\$((pat+1))
          [ -z \"\${shown:-}\" ] && { grep -o 'PG_POOL_MAX || [0-9]*' /tmp/_pg.js | head -1; shown=1; }
        else clean=\$((clean+1)); fi
      else miss=\$((miss+1)); fi
      rm -f /tmp/_pg.js
    done
    echo \"pg-using containers: patched=\$pat clean=\$clean no-pg=\$miss\""
  ;;
on)
  # Bake the value in: env changes need a recreate, which would remove the patch.
  sed "s/process.env.PG_POOL_MAX || 4/process.env.PG_POOL_MAX || $MAXCONN/" \
    "$LIBDIR/patch-pg-poolmax.js" > /tmp/patch-pg-poolmax.js
  scp -F "$SSHCFG" -q /tmp/patch-pg-poolmax.js root@$CORE:/tmp/patch-pg-poolmax.js
  echo "== bounding pools to $MAXCONN per pool =="
  $S root@$CORE "ok=0; skip=0; nopg=0; touched=''
    for c in \$(docker ps -a --format '{{.Names}}' | grep -E '^tazama-'); do
      docker cp \"\$c:$PGLIB\" /tmp/_pg.js 2>/dev/null || { nopg=\$((nopg+1)); continue; }
      if grep -q __pgPoolMaxPatch /tmp/_pg.js; then skip=\$((skip+1)); rm -f /tmp/_pg.js; continue; fi
      if node /tmp/patch-pg-poolmax.js /tmp/_pg.js >/dev/null 2>&1; then
        docker cp /tmp/_pg.js \"\$c:$PGLIB\" && { ok=\$((ok+1)); touched=\"\$touched \$c\"; }
      fi
      rm -f /tmp/_pg.js /tmp/_pg.js.orig
    done
    echo \"  patched=\$ok already=\$skip no-pg=\$nopg\"
    echo '== restarting patched containers (restart, NOT recreate) =='
    [ -n \"\$touched\" ] && docker restart \$touched >/dev/null
    echo '  restarted; allow ~60s for NATS re-subscription'"
  ;;
off)
  echo "== removing pool bound =="
  $S root@$CORE "ok=0; skip=0; touched=''
    for c in \$(docker ps -a --format '{{.Names}}' | grep -E '^tazama-'); do
      docker cp \"\$c:$PGLIB\" /tmp/_pg.js 2>/dev/null || continue
      n=\$(grep -n '__pgPoolMaxPatch: added by' /tmp/_pg.js | head -1 | cut -d: -f1)
      if [ -z \"\$n\" ]; then skip=\$((skip+1)); rm -f /tmp/_pg.js; continue; fi
      head -n \$((n-1)) /tmp/_pg.js > /tmp/_pg.clean.js
      if node --check /tmp/_pg.clean.js 2>/dev/null; then
        docker cp /tmp/_pg.clean.js \"\$c:$PGLIB\" && { ok=\$((ok+1)); touched=\"\$touched \$c\"; }
      fi
      rm -f /tmp/_pg.js /tmp/_pg.clean.js
    done
    echo \"  removed=\$ok already-clean=\$skip\"
    [ -n \"\$touched\" ] && docker restart \$touched >/dev/null
    echo '  restarted'"
  ;;
*) echo "unknown action: $ACTION"; exit 2;;
esac
