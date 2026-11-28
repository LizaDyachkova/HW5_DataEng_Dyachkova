#!/usr/bin/env bash
set -euo pipefail
context=${1:?Usage: scheduling.sh CONTEXT NODE LOG_DIR}
node=${2:?Provide a node name}
logdir=${3:?Provide a new log directory}
mkdir -p "$logdir"
k() { kubectl --context "$context" "$@"; }
k apply -f k8s/scheduling.yaml -f k8s/quota.yaml
k describe node "$node" > "$logdir/node-before.txt"

# Each scheduling Pod requests more than half of this node's allocatable CPU.
cpu=$(k get node "$node" -o jsonpath='{.status.allocatable.cpu}')
case "$cpu" in
  *m) cpu=${cpu%m} ;;
  *) cpu=$((cpu * 1000)) ;;
esac
request="$((cpu / 2 + 1))m"

pod() {
  local namespace=$1 name=$2 priority=$3 cpu_request=$4 pinned_node=$5
  cat <<YAML
apiVersion: v1
kind: Pod
metadata:
  name: $name
  namespace: $namespace
spec:
  restartPolicy: Never
  terminationGracePeriodSeconds: 0
  priorityClassName: "$priority"
  nodeSelector:
    kubernetes.io/hostname: "$pinned_node"
  containers:
    - name: hold
      image: skills-lab:hw5
      imagePullPolicy: Never
      command: ["sleep", "900"]
      resources:
        requests:
          cpu: $cpu_request
          memory: 64Mi
        limits:
          memory: 128Mi
YAML
}

hostname=$(k get node "$node" -o 'jsonpath={.metadata.labels.kubernetes\.io/hostname}')
ns=skills-scheduling
pod "$ns" low skills-lab-low "$request" "$hostname" | tee "$logdir/low.yaml" | k create -f -
k -n "$ns" wait --for=condition=Ready pod/low --timeout=90s
pod "$ns" waiting skills-lab-low "$request" "$hostname" | tee "$logdir/waiting.yaml" | k create -f -
k -n "$ns" wait --for=condition=PodScheduled=false pod/waiting --timeout=90s
k -n "$ns" describe pod waiting | tee "$logdir/insufficient-cpu.txt"
grep -q 'Insufficient cpu' "$logdir/insufficient-cpu.txt"
k -n "$ns" delete pod waiting

watch_events() { k -n "$ns" get events --watch > "$logdir/preemption-watch.txt"; }
watch_events &
watcher=$!
trap 'kill "$watcher" 2>/dev/null || true' EXIT
pod "$ns" high skills-lab-high "$request" "$hostname" | tee "$logdir/high.yaml" | k create -f -
k -n "$ns" wait --for=condition=Ready pod/high --timeout=90s
k -n "$ns" describe pod high > "$logdir/high.txt"
k -n "$ns" get events --sort-by=.metadata.creationTimestamp > "$logdir/preemption-events.txt"
grep -Ei 'Preempted|Preempting' "$logdir/preemption-events.txt"
k -n "$ns" delete pod high

ns=skills-quota
pod "$ns" accepted '' 300m "$hostname" | tee "$logdir/quota-accepted.yaml" | k create -f -
k -n "$ns" describe quota compute > "$logdir/quota-used.txt"
if pod "$ns" rejected '' 300m "$hostname" | tee "$logdir/quota-rejected.yaml" | k create -f - > "$logdir/quota-rejected.txt" 2>&1; then
  echo "Expected quota to reject the second Pod" >&2
  exit 1
fi
grep 'exceeded quota' "$logdir/quota-rejected.txt"
