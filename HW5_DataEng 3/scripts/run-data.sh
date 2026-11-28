#!/usr/bin/env bash
set -euo pipefail
context=${1:?Usage: run-data.sh CONTEXT CSV NEW_LOG_DIR}
csv=${2:?Provide the original HW3 CSV}
logs=${3:?Provide a new log directory}
test "$(wc -c < "$csv" | tr -d ' ')" = 847619384
mkdir -p "$logs" results
k() { kubectl --context "$context" "$@"; }
lab() { k -n skills-lab "$@"; }

k version > "$logs/versions.txt"
k get nodes -o wide > "$logs/nodes.txt"
k apply -f k8s/storage.yaml
if ! lab get secret rustfs-credentials >/dev/null 2>&1; then
  {
    printf 'RUSTFS_ACCESS_KEY=%s\n' "$(openssl rand -hex 16)"
    printf 'RUSTFS_SECRET_KEY=%s\n' "$(openssl rand -hex 32)"
  } | lab create secret generic rustfs-credentials --from-env-file=/dev/stdin
fi
lab rollout status deployment/rustfs --timeout=180s
k apply -f k8s/uploader.yaml
lab wait --for=condition=Ready pod/s3-client --timeout=120s
lab exec -i pod/s3-client -- python /app/k8s_skills.py upload < "$csv" > "$logs/upload.txt"
shasum -a 256 < "$csv" > "$logs/input-sha256.txt"
grep -F "$(cut -d ' ' -f 1 "$logs/input-sha256.txt")" "$logs/upload.txt"

k create -f k8s/memory-oom.yaml
lab wait --for=condition=Failed job/memory-oom --timeout=180s
lab get pods -l job-name=memory-oom -o yaml > "$logs/memory-oom.yaml"
grep 'reason: OOMKilled' "$logs/memory-oom.yaml"

complete() {
  local name=$1
  lab wait --for=condition=Complete "job/$name" --timeout=600s
  lab get pods -l "job-name=$name" -o yaml > "$logs/$name.yaml"
  lab logs -l "job-name=$name" --prefix=false --tail=-1 --max-log-requests=20 > "$logs/$name.txt"
}

k create -f k8s/memory-profile.yaml
complete memory-profile
python3 scripts/final-limit.py "$logs/memory-profile.txt" > "$logs/memory-verified-manifest.yaml"
k create -f "$logs/memory-verified-manifest.yaml"
complete memory-verified
k create -f k8s/skills-map.yaml
complete skills-map
k create -f k8s/skills-reduce.yaml
complete skills-reduce
lab exec pod/s3-client -- python /app/k8s_skills.py fetch --prefix results/hw5/parallel/top10.csv > results/top10.csv
lab exec pod/s3-client -- python /app/k8s_skills.py fetch --prefix results/hw5/parallel/skills_2.csv > results/skills_2.csv
diff -u <(tr -d '\r' < expected/top10.csv) <(tr -d '\r' < results/top10.csv) > "$logs/top10.diff"
cmp results/skills_2.csv <(lab exec pod/s3-client -- python /app/k8s_skills.py fetch --prefix results/hw5/memory-verified/skills_2.csv)
shasum -a 256 results/skills_2.csv | tee "$logs/result-sha256.txt"
lab get events --sort-by=.metadata.creationTimestamp > "$logs/events.txt"
