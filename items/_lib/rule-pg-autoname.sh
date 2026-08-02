#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
#
# Apply or remove the named-prepared-statement shim across the whole rule tier.
#
#   ./rule-pg-autoname.sh status
#   ./rule-pg-autoname.sh on      # patch all 33 rule containers + restart them
#   ./rule-pg-autoname.sh off     # strip the shim + restart them
#
# The shim (patch-pg-autoname.js) is appended to pg/lib/index.js inside each
# container's WRITABLE LAYER. Two consequences that have already caused confusion:
#
#   1. It survives `docker restart` but NOT `docker compose up -d` / recreate.
#      A recreate silently reverts the change back to the image's pg.
#   2. It leaves no trace in `docker inspect`, so a config snapshot does not show
#      it. On 2026-08-03 all 33 rule containers were found still carrying the
#      shim from item-28, which would have contaminated any "baseline" measured
#      against item-27. `status` exists so that can never happen silently again.
#
# `off` strips from the marker line rather than restoring a `.orig`, because the
# item-28 application left no backups. The shim is appended verbatim after the
# original source, so truncating at the marker reconstructs the original exactly;
# the result is verified with `node --check` before the container is restarted.
set -uo pipefail

ACTION=${1:?usage: rule-pg-autoname.sh status|on|off}
CORE=${CORE:-core}
SSHCFG=${SSHCFG:-$HOME/.ssh/config.tazama}
S="ssh -F $SSHCFG"
PGLIB=/home/app/node_modules/pg/lib/index.js
LIBDIR="$(cd "$(dirname "$0")" && pwd)"

RULES=$($S root@$CORE "docker ps -a --format '{{.Names}}' | grep -E '^tazama-rule-' | sort")
[ -z "$RULES" ] && { echo "no rule containers found"; exit 1; }
COUNT=$(echo "$RULES" | wc -l)

case "$ACTION" in
status)
  $S root@$CORE "pat=0; clean=0; miss=0
    for c in \$(docker ps -a --format '{{.Names}}' | grep -E '^tazama-rule-'); do
      if docker cp \"\$c:$PGLIB\" /tmp/_pg.js 2>/dev/null; then
        if grep -q __pgAutoNamePatch /tmp/_pg.js; then pat=\$((pat+1)); else clean=\$((clean+1)); fi
      else miss=\$((miss+1)); fi
      rm -f /tmp/_pg.js
    done
    echo \"rule containers: patched=\$pat clean=\$clean unreadable=\$miss\""
  ;;
on)
  # push the patcher once, then run it inside each container's filesystem via a
  # copy-out / patch-on-host / copy-in cycle (the images have no shell)
  scp -F "$SSHCFG" -q "$LIBDIR/patch-pg-autoname.js" root@$CORE:/tmp/patch-pg-autoname.js
  echo "== patching $COUNT rule containers =="
  $S root@$CORE "ok=0; skip=0
    for c in \$(docker ps -a --format '{{.Names}}' | grep -E '^tazama-rule-'); do
      docker cp \"\$c:$PGLIB\" /tmp/_pg.js 2>/dev/null || continue
      if grep -q __pgAutoNamePatch /tmp/_pg.js; then skip=\$((skip+1)); rm -f /tmp/_pg.js; continue; fi
      if node /tmp/patch-pg-autoname.js /tmp/_pg.js >/dev/null 2>&1; then
        docker cp /tmp/_pg.js \"\$c:$PGLIB\" && ok=\$((ok+1))
      fi
      rm -f /tmp/_pg.js /tmp/_pg.js.orig
    done
    echo \"  patched=\$ok already=\$skip\"
    echo '== restarting rule tier (restart, NOT recreate -- recreate reverts the patch) =='
    docker restart \$(docker ps -a --format '{{.Names}}' | grep -E '^tazama-rule-' | tr '\n' ' ') >/dev/null
    echo '  restarted; allow ~60s for all rules to re-subscribe to NATS'"
  ;;
off)
  echo "== stripping shim from $COUNT rule containers =="
  $S root@$CORE "ok=0; skip=0; bad=0
    for c in \$(docker ps -a --format '{{.Names}}' | grep -E '^tazama-rule-'); do
      docker cp \"\$c:$PGLIB\" /tmp/_pg.js 2>/dev/null || continue
      n=\$(grep -n '__pgAutoNamePatch: added by' /tmp/_pg.js | head -1 | cut -d: -f1)
      if [ -z \"\$n\" ]; then skip=\$((skip+1)); rm -f /tmp/_pg.js; continue; fi
      head -n \$((n-1)) /tmp/_pg.js > /tmp/_pg.clean.js
      if node --check /tmp/_pg.clean.js 2>/dev/null; then
        docker cp /tmp/_pg.clean.js \"\$c:$PGLIB\" && ok=\$((ok+1))
      else bad=\$((bad+1)); fi
      rm -f /tmp/_pg.js /tmp/_pg.clean.js
    done
    echo \"  stripped=\$ok already-clean=\$skip syntax-failures=\$bad\"
    echo '== restarting rule tier =='
    docker restart \$(docker ps -a --format '{{.Names}}' | grep -E '^tazama-rule-' | tr '\n' ' ') >/dev/null
    echo '  restarted; allow ~60s for all rules to re-subscribe to NATS'"
  ;;
*) echo "unknown action: $ACTION"; exit 2;;
esac
