#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
#
# Idempotently bring /etc/docker/daemon.json to the rig standard.
# Run ON a host: python3 fix-daemon-json.py <registry-host:port> [more...]
#
# Kept as a file rather than an inline heredoc in an ssh command on purpose: an
# unterminated heredoc inside a quoted remote command silently swallowed the rest
# of an earlier audit script, so the dd benchmarks never ran and the output still
# looked complete. Files over heredocs for anything remote.
import json
import os
import sys

PATH = "/etc/docker/daemon.json"
registries = sys.argv[1:] or ["10.10.80.30:5000"]

try:
    with open(PATH) as f:
        cfg = json.load(f)
except (OSError, ValueError):
    cfg = {}

before = json.dumps(cfg, sort_keys=True)

cfg.setdefault("log-driver", "json-file")
cfg.setdefault("log-opts", {"max-size": "50m", "max-file": "3"})

# 33 rules x 3 pools per stack, plus NATS subscriptions, makes the default
# reachable. 1048576 is the highest already present in the rig (.16).
cfg["default-ulimits"] = {
    "nofile": {"Name": "nofile", "Hard": 1048576, "Soft": 1048576}
}

existing = set(cfg.get("insecure-registries", []))
existing.update(registries)
cfg["insecure-registries"] = sorted(existing)

if before != json.dumps(cfg, sort_keys=True):
    os.replace(PATH, PATH + ".bak") if os.path.exists(PATH) else None
    with open(PATH, "w") as f:
        json.dump(cfg, f, indent=2)
    print("CHANGED insecure-registries=%s" % ",".join(cfg["insecure-registries"]))
else:
    print("unchanged insecure-registries=%s" % ",".join(cfg["insecure-registries"]))
