#!/bin/bash
#
# Licensed to the Apache Software Foundation (ASF) under one
# or more contributor license agreements.  See the NOTICE file
# distributed with this work for additional information
# regarding copyright ownership.  The ASF licenses this file
# to you under the Apache License, Version 2.0 (the
# "License"); you may not use this file except in compliance
# with the License.  You may obtain a copy of the License at
#
#  http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing,
# software distributed under the License is distributed on an
# "AS IS" BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY
# KIND, either express or implied.  See the License for the
# specific language governing permissions and limitations
# under the License.
#
# Drops a table when the custom policy resolved on it says the table is stale.
# Usage: drop_unused_tables.sh <catalog> <schema> <table>
set -euo pipefail
CATALOG="$1"; SCHEMA="$2"; TABLE="$3"
GRAVITINO_URI="${GRAVITINO_URI:-http://localhost:8090}"
METALAKE="${METALAKE:-metalake_demo}"
API="${GRAVITINO_URI}/api/metalakes/${METALAKE}"
OBJ="${API}/objects/table/${CATALOG}.${SCHEMA}.${TABLE}"
H=(-sS -H "Accept: application/vnd.gravitino.v1+json")

policies=$(curl "${H[@]}" "${OBJ}/policies?details=true")
stats=$(curl "${H[@]}" "${OBJ}/statistics")

decision=$(POLICIES="$policies" STATS="$stats" python3 - <<'PY'
import json, os, re, datetime
pols = json.loads(os.environ["POLICIES"]).get("policies", [])
stats = {s["name"]: s.get("value") for s in json.loads(os.environ["STATS"]).get("statistics", [])}
for p in pols:
    props = (p.get("content") or {}).get("properties") or {}
    stat, threshold = props.get("checkStatistic"), props.get("threshold")
    if not stat or not threshold:
        continue
    value = stats.get(stat)
    if value is None:
        print(f"SKIP policy={p['name']} statistic {stat} not set"); continue
    days = int(re.fullmatch(r"(\d+)d", threshold).group(1))
    ts = datetime.datetime.fromisoformat(str(value).replace("Z", "+00:00"))
    age = (datetime.datetime.now(datetime.timezone.utc) - ts).days
    print(("DROP" if age > days else "KEEP") + f" policy={p['name']} {stat}={value} age={age}d threshold={days}d")
    break
else:
    print("KEEP no matching policy")
PY
)
echo "${decision}"
if [[ "${decision}" == DROP* ]]; then
  curl "${H[@]}" -X DELETE "${API}/catalogs/${CATALOG}/schemas/${SCHEMA}/tables/${TABLE}"
  echo
  echo "Dropped ${CATALOG}.${SCHEMA}.${TABLE}"
fi
