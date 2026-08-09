#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
#
# Open-loop rate sweep for the MULTI-HOST, SPLIT-DATABASE topology.
#
#   STACKS="core4" bash _lib/sweep-mh.sh <item-dir> [label]
#   STACKS="core4 core5" RATES="20 40 60" bash _lib/sweep-mh.sh <item-dir>
#
# Differences from sweep.sh, which assumed one pipeline host and one database host:
#
#   * the database is split. ingest_at lives in raw_history on .32 and written_at in
#     evaluation on .38, so the round trip is now differenced ACROSS TWO HOSTS. That
#     is only sound because the audit measured every clock in the rig within 1 ms of
#     its NTP source (AUDIT.md §5) -- verified again here before each sweep, because
#     a silent NTP failure would bias every latency figure in one direction.
#
#   * load is spread across stacks by running one rate-driver per stack at rate/N,
#     each with its own payload offset window. No proxy or load balancer is placed in
#     front of TMS: a proxy would sit in the latency path being measured. Disjoint
#     offsets matter because a repeated EndToEndId collides on the unique index and
#     the transaction is lost rather than measured.
#
#   * CPU counters are snapshotted on every stack host plus both database hosts.
set -uo pipefail
ITEM_DIR=${1:?usage: sweep-mh.sh <item-dir> [label]}
LABEL=${2:-$(basename "$ITEM_DIR")}
STACKS=${STACKS:-core4}
PGRAW=${PGRAW:-core}          # .32  raw_history  (ingest_at)
PGEVAL=${PGEVAL:-core3}       # .38  evaluation   (written_at)
PGCTR=${PGCTR:-tazamadb-postgres-1}
LGHOST=${LGHOST:-jump}
LG=${LG:-/opt/tazama-loadgen}
RATES=${RATES:-"10 18 26 34"}
DUR=${DUR:-90}; DRAIN=${DRAIN:-60}
WARM_RATE=${WARM_RATE:-10}; WARM_DUR=${WARM_DUR:-12}
HOT_ACCOUNTS=${HOT_ACCOUNTS:-50}
SSHCFG=${SSHCFG:-$HOME/.ssh/config.tazama}
# -n keeps ssh from consuming the enclosing loop's stdin, which is what silently
# swallowed the rest of an earlier audit script. But it redirects stdin from
# /dev/null, so it CANNOT be used for the three evidence queries that pipe SQL in --
# with -n those queries never reach psql and ingest_at.csv/written_at.csv come back
# empty while the load run itself looks perfect. Two variables, used deliberately.
S="ssh -n -F $SSHCFG"
SPIPE="ssh -F $SSHCFG"
EV="$ITEM_DIR/evidence"; mkdir -p "$EV"
LIBDIR="$(cd "$(dirname "$0")" && pwd)"

declare -A TMSIP=( [core]=10.10.80.32 [core2]=10.10.80.30 [core3]=10.10.80.38 \
                   [core4]=10.10.80.20 [core5]=10.10.80.16 [jump]=10.10.80.41 )
NSTACK=$(echo $STACKS | wc -w)

echo "=== SWEEP-MH: $LABEL ==="
echo "    stacks=$STACKS ($NSTACK)  rates=$RATES  dur=${DUR}s  hot=$HOT_ACCOUNTS"

# ---- clock sanity. A latency differenced across two hosts is only meaningful if
# ---- both clocks agree; chronyd silently failing would bias every number.
echo "--- clock check ---"
bad=0
for h in $STACKS $PGRAW $PGEVAL $LGHOST; do
  off=$($S "$h" 'chronyc tracking 2>/dev/null | awk -F": " "/^Last offset/{print \$2}" | awk "{print \$1}"' 2>/dev/null)
  ok=$(awk -v o="${off:-9}" 'BEGIN{print (o<0.01 && o>-0.01) ? "ok" : "SKEW"}')
  printf "    %-6s %-16s %s\n" "$h" "${off:-?}" "$ok"
  [ "$ok" = "SKEW" ] && bad=1
done
[ "$bad" = 1 ] && { echo "    *** clock skew above 10 ms -- fix NTP before measuring"; exit 1; }

# SPIPE, not S: this redirects a local file into the remote `cat`, and ssh -n would
# feed it /dev/null instead -- writing an EMPTY executable over the collector and
# making every cpu_*.psv come back 0 bytes with no error anywhere.
for h in $STACKS $PGRAW $PGEVAL; do
  $SPIPE "$h" "cat > /tmp/cpu-snapshot.sh && chmod +x /tmp/cpu-snapshot.sh" < "$LIBDIR/cpu-snapshot.sh" 2>/dev/null
  n=$($S "$h" 'wc -l < /tmp/cpu-snapshot.sh' 2>/dev/null | tr -d " \r")
  [ "${n:-0}" -lt 50 ] && { echo "    *** $h: cpu-snapshot.sh is ${n:-0} lines -- collector push failed"; exit 1; }
done

# ---- Valkey starts each sweep empty, on purpose.
#
# Valkey holds only per-transaction interim state here: the fan-in sets and the
# DataCache. Nothing durable lives in it -- DISTRIBUTED_CACHE_ENABLED=false and the
# network map is cached in-process with a 300 s TTL -- so flushing between runs is
# safe and it is what makes the leak metric mean anything.
#
# Without this the metric is unusable. A history fill runs with the rule tier stopped,
# so every one of its transactions opens a fan-in that can never complete: after a
# 568 k-row fill Valkey held 324,939 keys, ~288 k of them with no TTL. Any leak the
# measured run produced would be invisible inside that residue, and "valkey_leaked =
# 288000" reads as a catastrophic fan-in failure when it is just leftovers.
for h in $STACKS; do
  before=$($S "$h" 'docker exec tazama-valkey-1 valkey-cli DBSIZE' 2>/dev/null | tr -d '\r')
  $S "$h" 'docker exec tazama-valkey-1 valkey-cli FLUSHALL' >/dev/null 2>&1
  after=$($S "$h" 'docker exec tazama-valkey-1 valkey-cli DBSIZE' 2>/dev/null | tr -d '\r')
  echo "    $h valkey flushed: ${before:-?} -> ${after:-?} keys"
done

WARM_N=$((WARM_RATE * WARM_DUR))
# NEED must be derived from the SAME arithmetic the offset loop below uses, not
# estimated independently. Estimating it as sum(rate*DUR)+slack under-counted by ~840
# payloads at 3 stacks, because the loop advances OFF by (r*DUR + 200) per rate and
# additionally steps each stack's window by (r*DUR/NSTACK + 20). rate-driver.js exits
# 1 with "need N payloads, have M" rather than wrapping -- so the cost would have been
# a rate stage that produced no output and a wait loop stalling for DUR+120s, not
# silent duplicate EndToEndIds. Simulated here so the two can never drift apart.
simOFF=$((WARM_N + 20)); NEED=0
for r in $RATES; do
  per=$(( r * DUR / NSTACK )); step=$(( per + 20 ))
  last=$(( simOFF + (NSTACK - 1) * step + per ))
  [ "$last" -gt "$NEED" ] && NEED=$last
  simOFF=$(( simOFF + r * DUR + 200 ))
done
NEED=$(( NEED + 200 ))   # margin
$S "$LGHOST" "cd $LG && TAZAMA_UTILS_LIB=$LG/tazama-utils.js \
  node generate-payloads.js $NEED payloads.json --hot-accounts $HOT_ACCOUNTS 2>&1 | tail -2"
$S "$LGHOST" "cd $LG && mkdir -p runs && rm -f runs/rate_*.json"

# discarded warm-up: 42 containers' JIT, pools and caches are cold after a recreate,
# and without this the first rate stage is always the worst and breaks monotonicity.
FIRST=$(echo $STACKS | awk '{print $1}')
$S "$LGHOST" "cd $LG && node rate-driver.js --rate $WARM_RATE --duration $WARM_DUR \
  --payloads payloads.json --tms http://${TMSIP[$FIRST]}:5000 --out /tmp/warm.json --offset 0 2>&1 | tail -1"
sleep 25
OFF=$((WARM_N + 20))

for r in $RATES; do
  echo "-- rate ${r} txn/s total across $NSTACK stack(s), ${DUR}s --"
  for h in $STACKS $PGRAW $PGEVAL; do
    $S "$h" "/tmp/cpu-snapshot.sh" 2>/dev/null > "$EV/cpu_${h}_${r}_before.psv"
  done
  # one driver per stack, each at rate/N, each on a disjoint payload window
  per=$(awk -v r="$r" -v n="$NSTACK" 'BEGIN{printf "%.4f", r/n}')
  i=0
  for h in $STACKS; do
    o=$((OFF + i * (r * DUR / NSTACK + 20)))
    $S "$LGHOST" "cd $LG && nohup node rate-driver.js --rate $per --duration $DUR \
      --payloads payloads.json --tms http://${TMSIP[$h]}:5000 \
      --out runs/rate_${r}_${h}.json --offset $o > /tmp/drv_${r}_${h}.log 2>&1 &" &
    i=$((i+1))
  done
  wait
  # drivers run detached on the generator; wait for all of them to write their output
  $S "$LGHOST" "for n in \$(seq 1 $((DUR + 120))); do
      c=\$(ls $LG/runs/rate_${r}_*.json 2>/dev/null | wc -l)
      [ \"\$c\" -ge $NSTACK ] && break; sleep 2; done
    grep -h 'actual' /tmp/drv_${r}_*.log 2>/dev/null | sed 's/^/     /'"
  for h in $STACKS $PGRAW $PGEVAL; do
    $S "$h" "/tmp/cpu-snapshot.sh" 2>/dev/null > "$EV/cpu_${h}_${r}_after.psv"
  done
  OFF=$((OFF + r*DUR + 200))
  echo "     draining ${DRAIN}s"; sleep "$DRAIN"
done

echo "=== collecting evidence ==="
: > "$EV/rate_summary.psv"
for r in $RATES; do
  $S "$LGHOST" "cd $LG && jq -r '.results[].msgId' runs/rate_${r}_*.json 2>/dev/null" \
    > "$EV/msgids_R${r}.txt"
  # ALSO keep the msgIds per stack. Latency is a per-transaction quantity and every
  # transaction is served end to end by exactly one stack, so round trip is inherently
  # per-stack. Unioning the ids would report only the aggregate p99 -- which hides the
  # failure that matters most when scaling out: one stack degrading while the other
  # carries the average, leaving the aggregate inside the gate. Reported both ways.
  for h in $STACKS; do
    $S "$LGHOST" "cd $LG && jq -r '.results[].msgId' runs/rate_${r}_${h}.json 2>/dev/null" \
      > "$EV/msgids_R${r}_stack_${h}.txt"
  done
  n=$(wc -l < "$EV/msgids_R${r}.txt")
  # analyze-sweep.py requires SIX pipe-separated fields:
  # rate|actual_rate|settled|http_errors|ingest_p50|ingest_p95. Emitting fewer left
  # summ{} empty, so actual_rate and the ingest figures silently became null in the
  # report while everything else looked fine. Rates are summed across drivers
  # (each stack ran at rate/N) and the ingest percentiles are averaged over drivers.
  # jq -r is REQUIRED here. Without it, @tsv is emitted as a JSON string with the tabs
  # escaped -- "10\t900\t0\t9.8\t12.2" -- so `read` puts the entire quoted blob into the
  # first variable, leaves the rest empty, and the analyzer then does
  # float('"10\t900...') and dies AFTER the full sweep has run.
  read -r a st e p50 p95 <<< "$($S "$LGHOST" "cd $LG && jq -r -s '
      [ ([.[].summary.actual_rate]|add),
        ([.[].summary.settled]|add),
        ([.[].summary.http_errors]|add),
        ([.[].summary.ingest_p2_ms.p50]|add/length),
        ([.[].summary.ingest_p2_ms.p95]|add/length) ] | @tsv' runs/rate_${r}_*.json 2>/dev/null")"
  echo "$r|${a:-0}|${st:-$n}|${e:-0}|${p50:-null}|${p95:-null}" >> "$EV/rate_summary.psv"
  echo "    rate $r: launched=$n settled=${st:-?} actual=${a:-?} httpErrors=${e:-?}"
done
cat "$EV"/msgids_R*.txt | sort -u > "$EV/all_msgids.txt"
echo "    $(wc -l < "$EV/all_msgids.txt") unique msgIds"

# ingest_at from raw_history on .32
{ echo "CREATE TEMP TABLE ids(id text);"; echo "COPY ids FROM STDIN;"; cat "$EV/all_msgids.txt"; echo "\\."
  echo "\\copy (select p.messageid, extract(epoch from p.ingest_at) from pacs002 p join ids on ids.id=p.messageid) to stdout with csv"
} | $SPIPE "$PGRAW" "docker exec -i $PGCTR psql -U postgres -d raw_history -q" 2>/dev/null > "$EV/ingest_at.csv"

# written_at plus per-stage prcgTm from evaluation on .38
{ echo "CREATE TEMP TABLE ids(id text);"; echo "COPY ids FROM STDIN;"; cat "$EV/all_msgids.txt"; echo "\\."
  echo "\\copy (select e.messageid, extract(epoch from e.written_at), \
    (e.evaluation->'report'->'metaData'->>'prcgTmDP')::numeric/1e6, \
    (e.evaluation->'report'->'metaData'->>'prcgTmED')::numeric/1e6, \
    (e.evaluation->'report'->'tadpResult'->'typologyResult'->0->>'prcgTm')::numeric/1e6, \
    (e.evaluation->'report'->'tadpResult'->>'prcgTm')::numeric/1e6 \
    from evaluation e join ids on ids.id=e.messageid) to stdout with csv"
} | $SPIPE "$PGEVAL" "docker exec -i $PGCTR psql -U postgres -d evaluation -q" 2>/dev/null > "$EV/written_at.csv"
echo "    ingest=$(wc -l < "$EV/ingest_at.csv") written=$(wc -l < "$EV/written_at.csv")"

# per-rule cost per rate. Unnests EVERY typologyResult and de-duplicates: a rule in
# two typologies is written twice with identical content and would double-count.
# 4294967295 ns is the proto uint32 "never measured" sentinel.
for r in $RATES; do
  [ -s "$EV/msgids_R${r}.txt" ] || continue
  { echo "CREATE TEMP TABLE ids(id text);"; echo "COPY ids FROM STDIN;"
    cat "$EV/msgids_R${r}.txt"; echo "\\."
    echo "\\copy (with rr as (select distinct e.messageid, r from evaluation e \
      join ids on ids.id=e.messageid, \
      jsonb_array_elements(e.evaluation->'report'->'tadpResult'->'typologyResult') t, \
      jsonb_array_elements(t->'ruleResults') r \
      where (r->>'prcgTm')::numeric <> 4294967295) \
      select r->>'id', count(*), round(avg((r->>'prcgTm')::numeric)/1e6,3), \
        round((percentile_cont(0.95) within group (order by (r->>'prcgTm')::numeric))::numeric/1e6,3), \
        round(max((r->>'prcgTm')::numeric)/1e6,3) \
      from rr group by 1 order by 3 desc) to stdout with csv"
  } | $SPIPE "$PGEVAL" "docker exec -i $PGCTR psql -U postgres -d evaluation -q" 2>/dev/null \
    > "$EV/rules_R${r}.csv"
done

# PgBouncer and Postgres pressure -- the shared component every stack touches, and
# where a scale-out ceiling would appear first.
for h in $PGRAW $PGEVAL; do
  $S "$h" "docker exec $PGCTR psql -U postgres -Atc \"select count(*)||'|'||count(*) filter (where state='active')||'|'||count(*) filter (where state='idle') from pg_stat_activity\"" \
    2>/dev/null | sed "s/^/    $h conns total|active|idle: /"
  $S "$h" "docker exec ${PGBCTR:-tazamadb-pgbouncer-1} psql -h 127.0.0.1 -p 6432 -U postgres -d pgbouncer -Atc 'show pools' 2>/dev/null | head -5" \
    2>/dev/null | sed "s/^/    $h pool: /"
done

# ---- connection exhaustion and Valkey leaks: the two failure signals this topology
# ---- is most exposed to, and neither is visible in latency until it has already
# ---- cost verdicts. 990 client connections per stack arrive at PgBouncer, and both
# ---- direct escapes are already closed by measurement (max_connections=1000 cost
# ---- ~50 % latency; a pool bound of 12 produced 211 too_many_clients and 134 lost
# ---- verdicts). Without these files the analyzer reports 0 errors unconditionally,
# ---- which reads as "clean" rather than "not measured".
{
  for h in $STACKS; do
    for c in $($S "$h" 'docker ps --format "{{.Names}}" | grep -E "\-(tms|ed|tp|tadp|ef)\-"' 2>/dev/null); do
      n=$($S "$h" "docker logs --since 60m $c 2>&1 | grep -ic 'too many clients'" 2>/dev/null | tr -d '\r')
      echo "$h/$c too_many_clients=${n:-0}"
    done
    # the 33 rules in aggregate -- per-container detail is noise, the total is not
    n=$($S "$h" 'tot=0; for c in $(docker ps --format "{{.Names}}" | grep "^tazama-rule-"); do
          k=$(docker logs --since 60m $c 2>&1 | grep -ic "too many clients"); tot=$((tot+k)); done; echo $tot' 2>/dev/null | tr -d '\r')
    echo "$h/rules-aggregate too_many_clients=${n:-0}"
  done
} > "$EV/errors.txt" 2>/dev/null
echo "    too_many_clients total: $(awk -F= '{s+=$2} END{print s+0}' "$EV/errors.txt")"

# Valkey fan-in keys with no TTL that outlive the run are leaked interim state -- the
# signature of a fan-in that never completed, which is how a lost verdict looks from
# the Valkey side rather than the database side.
LEAKQ='docker exec tazama-valkey-1 valkey-cli EVAL "local c=0 for _,k in ipairs(redis.call('"'"'keys'"'"','"'"'*'"'"')) do if redis.call('"'"'type'"'"',k)['"'"'ok'"'"']=='"'"'set'"'"' and redis.call('"'"'ttl'"'"',k)==-1 then c=c+1 end end return c" 0'
{
  echo "loadgen_host=$LGHOST"
  echo "stacks=$STACKS"
  echo "captured_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  for h in $STACKS; do
    vk=$($S "$h" "$LEAKQ" 2>/dev/null | tr -d '\r' | tail -1)
    echo "valkey_unttled_sets_${h}=${vk:-0}"
  done
  echo "valkey_leaked=$( { for h in $STACKS; do $S "$h" "$LEAKQ" 2>/dev/null | tr -d '\r' | tail -1; done; } | awk '{s+=$1} END{print s+0}')"
  echo "pacs002_rows=$($S "$PGRAW" "docker exec $PGCTR psql -U postgres -d raw_history -Atc 'select count(*) from pacs002'" 2>/dev/null | tr -d '\r')"
} > "$EV/state.txt" 2>/dev/null

# config actually under test, so an out-of-band change cannot silently reattribute a result
{ for h in $STACKS; do
    echo "[$h] tp_replicas=$($S "$h" 'docker ps --format "{{.Names}}" | grep -c "\-tp\-"' 2>/dev/null)"
    for c in tazama-tms-1 tazama-ed-1 tazama-tp-1 tazama-tadp-1; do
      echo "  [$c]"
      $S "$h" "docker inspect $c --format '{{json .Config.Env}}' | tr ',' '\n' \
        | grep -oE '\"(MAX_CPU|NODE_ENV|APM_ACTIVE|LOCAL_CACHE_ENABLED|LOG_LEVEL|.*DATABASE_HOST|.*DATABASE_PORT)=[^\"]*' | tr -d '\"' | sed 's/^/    /'" 2>/dev/null
    done
  done; } > "$EV/config.txt" 2>&1

echo "=== analysing ==="
# analyze-sweep.py takes (item_dir, label) -- omitting the label raises IndexError
# after the whole sweep has already run, which is the worst possible time to find out.
python3 "$LIBDIR/analyze-sweep.py" "$ITEM_DIR" "$LABEL" 2>&1 | tail -45
