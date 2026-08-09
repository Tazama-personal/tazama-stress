#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
#
# Build TP and TADProc from the feat/perf-multihost branches and push them to the
# private registry on .30, so every stack host pulls identical bits.
#
#   bash _lib/build-push.sh
#
# Only these two services need building. The three frms-coe-lib changes split by
# consumer: the batched typologyResults proto field is needed by TP and TADProc, the
# evaluation-row identity change by TADProc, and the bounded Postgres pool by
# everything -- but PgBouncer in transaction mode does that job at the proxy, so the
# 33 rules, TMS, ED and EF run stock tazamaorg images from Docker Hub. That turns
# "publish the lib and rebuild 35 images" into two builds.
#
# The lib is shipped into each build context as a packed tarball rather than pulled
# from GitHub Packages, because the @tazama-lf scope resolves to the upstream org
# that Tazama-personal cannot publish to. See the Dockerfile comments.
set -euo pipefail
SSHCFG=${SSHCFG:-$HOME/.ssh/config.tazama}
BUILDER=${BUILDER:-core4}            # 26 cores, the fastest builder in the rig
REG=${REG:-10.10.80.30:5000}
SRC=${SRC:-/home/sohaib/Documents/frms/tazama-personal}
TAG=${TAG:-perf-multihost}
S="ssh -n -F $SSHCFG"
LIB="$SRC/frms-coe-lib/tazama-lf-frms-coe-lib-7.0.0-rc.0.tgz"

[ -f "$LIB" ] || { echo "lib tarball missing: $LIB (run npm pack in frms-coe-lib)"; exit 1; }

echo "== ship build contexts to $BUILDER =="
for svc in typology-processor event-adjudicator; do
  ( cd "$SRC/$svc" && tar czf "/tmp/$svc-ctx.tgz" \
      --exclude=node_modules --exclude=.git --exclude=build --exclude=coverage . )
  scp -F "$SSHCFG" -q "/tmp/$svc-ctx.tgz" "$BUILDER:/tmp/"
done
scp -F "$SSHCFG" -q "$LIB" "$BUILDER:/tmp/frms-coe-lib.tgz"

echo "== build both images on $BUILDER =="
timeout 3000 $S "$BUILDER" "set -e
  for svc in typology-processor event-adjudicator; do
    rm -rf /opt/build-\$svc && mkdir -p /opt/build-\$svc
    tar xzf /tmp/\$svc-ctx.tgz -C /opt/build-\$svc
    cp /tmp/frms-coe-lib.tgz /opt/build-\$svc/frms-coe-lib.tgz
  done
  cd /opt/build-typology-processor
  docker build --build-arg GH_TOKEN='${GH_TOKEN:-}' -t $REG/typology-processor:$TAG . 2>&1 | tail -3
  cd /opt/build-event-adjudicator
  docker build --build-arg GH_TOKEN='${GH_TOKEN:-}' -t $REG/event-adjudicator:$TAG . 2>&1 | tail -3"

echo "== push =="
timeout 900 $S "$BUILDER" "
  docker push $REG/typology-processor:$TAG 2>&1 | tail -2
  docker push $REG/event-adjudicator:$TAG   2>&1 | tail -2"

echo "== verify the proto the ENCODER ACTUALLY RESOLVES has the field =="
# This check previously read /home/app/node_modules/@tazama-lf/frms-coe-lib directly
# and reported YES while the deployment was broken. That path exists but is NOT the
# one used: frms-coe-startup-lib does the encoding and decoding, it pins its own
# frms-coe-lib, and Node resolved its require to a NESTED 6.0.0 copy with no field 17.
# protobuf drops undeclared fields silently, so 40 transactions produced 0 verdicts
# with no error at the sender. Verify the RESOLVED path, and assert there is exactly
# one copy of the lib in the image.
timeout 300 $S "$BUILDER" "
  for img in typology-processor event-adjudicator; do
    out=\$(docker run --rm --entrypoint /nodejs/bin/node $REG/\$img:$TAG -e \"
      const fs=require('fs'), path=require('path');
      const resolved = require.resolve('@tazama-lf/frms-coe-lib/lib/helpers/protobuf',
        {paths:['/home/app/node_modules/@tazama-lf/frms-coe-startup-lib/lib/services']});
      const proto = path.join(path.dirname(resolved),'proto','Full.proto');
      const has = fs.readFileSync(proto,'utf8').includes('typologyResults');
      let n=0; (function w(d,dep){ if(dep>5) return;
        let e; try{e=fs.readdirSync(d,{withFileTypes:true})}catch(x){return}
        for(const f of e){ if(!f.isDirectory()) continue;
          if(f.name==='frms-coe-lib') n++;
          w(path.join(d,f.name),dep+1); } })('/home/app/node_modules',0);
      console.log((has?'FIELD_OK':'FIELD_MISSING')+' copies='+n+' resolved='+resolved);
    \" 2>/dev/null || echo ERR)
    echo \"  \$img: \$out\"
    case \"\$out\" in *FIELD_MISSING*|*ERR*) echo '  *** ABORT: encoder proto lacks typologyResults'; exit 1;; esac
    case \"\$out\" in *copies=1*) ;; *) echo '  *** WARNING: more than one frms-coe-lib copy -- encode/decode can diverge';; esac
  done"

echo "== registry catalog =="
curl -s "http://$REG/v2/_catalog"; echo
for img in typology-processor event-adjudicator; do
  echo "  $img tags: $(curl -s http://$REG/v2/$img/tags/list)"
done
