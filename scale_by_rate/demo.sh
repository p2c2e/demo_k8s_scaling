#!/bin/bash
# demo.sh - Demonstrates KEDA scaling behavior with curl
set -e

NAMESPACE="scaling-demo"

# Determine access URL - try NodePort first, fall back to port-forward
URL=""
if curl -s --connect-timeout 2 http://localhost:30080/health > /dev/null 2>&1; then
    URL="http://localhost:30080"
elif curl -s --connect-timeout 2 http://localhost:8080/health > /dev/null 2>&1; then
    URL="http://localhost:8080"
else
    echo "Starting port-forward to nginx service..."
    kubectl -n "$NAMESPACE" port-forward svc/nginx 8080:80 &
    PF_PID=$!
    trap "kill $PF_PID 2>/dev/null" EXIT
    sleep 2
    URL="http://localhost:8080"
fi

echo "Using endpoint: $URL"
echo ""

print_header() {
    echo ""
    echo "============================================"
    echo "  $1"
    echo "============================================"
    echo ""
}

wait_for_user() {
    echo ""
    echo "--- Press ENTER to continue to the next section ---"
    read -r
    echo ""
}

show_pods() {
    echo "  --- Current pod status ---"
    kubectl -n "$NAMESPACE" get pods -l app=demo-app --no-headers \
        | awk '{printf "    %-40s %s\n", $1, $3}'
    REPLICA_COUNT=$(kubectl -n "$NAMESPACE" get deployment demo-app -o jsonpath='{.spec.replicas}')
    echo "  Desired replicas: $REPLICA_COUNT"
    echo ""
}

show_hpa() {
    echo "  --- HPA / ScaledObject status ---"
    kubectl -n "$NAMESPACE" get hpa --no-headers 2>/dev/null \
        | awk '{printf "    %-40s targets=%s  replicas=%s\n", $1, $2, $6}'
    echo ""
}

# -----------------------------------------------
# SCENARIO A: Low rate - no scaling
# -----------------------------------------------
print_header "SCENARIO A: Low Request Rate (~2 req/s for 10s)"
echo "Sending requests at ~2 req/s..."
echo "Expected: KEDA keeps replicas at 1 (requests << 600/min threshold)"
echo ""

for i in $(seq 1 20); do
    resp=$(curl -s "$URL/")
    pod=$(echo "$resp" | python3 -c "import sys,json; print(json.load(sys.stdin).get('pod','?'))" 2>/dev/null)
    if [ $((i % 5)) -eq 0 ]; then
        printf "  [%d requests sent] pod=%s\n" "$i" "$pod"
    fi
    sleep 0.5
done

echo ""
show_pods
show_hpa

wait_for_user

# -----------------------------------------------
# SCENARIO B: High rate - triggers scale-up
# -----------------------------------------------
print_header "SCENARIO B: High Request Rate (~50 req/s for 10s)"
echo "Bursting requests..."
echo "Expected: KEDA detects requests > 600/min per pod and scales up"
echo ""

# Send high-rate traffic for 10 seconds
end_time=$(($(date +%s) + 10))
count=0
while [ "$(date +%s)" -lt "$end_time" ]; do
    # Fire 10 requests in parallel for higher burst rate
    for j in $(seq 1 10); do
        curl -s "$URL/" > /dev/null &
    done
    wait
    count=$((count + 10))
    if [ $((count % 100)) -eq 0 ]; then
        printf "  [%d requests sent]\n" "$count"
    fi
done

echo ""
echo "  Total requests sent: $count"
echo ""

echo "Waiting 15s for KEDA to react (pollingInterval=10s)..."
sleep 15

show_pods
show_hpa

echo "Waiting for all new pods to be ready..."
kubectl -n "$NAMESPACE" wait --for=condition=ready pod -l app=demo-app --timeout=60s > /dev/null 2>&1
echo ""

show_pods

echo "Sending a few more to show load balancing across pods..."
echo ""
for i in $(seq 1 10); do
    resp=$(curl -s "$URL/")
    pod=$(echo "$resp" | python3 -c "import sys,json; print(json.load(sys.stdin).get('pod','?'))" 2>/dev/null)
    printf "  [%02d] pod=%s\n" "$i" "$pod"
    sleep 0.3
done

wait_for_user

# -----------------------------------------------
# SCENARIO C: Cool down - scale back down
# -----------------------------------------------
print_header "SCENARIO C: Cool Down (no traffic)"
echo "Stopping all traffic."
echo "Scale-down: 1 pod removed every 60s after 60s of quiet."
echo "Expected: Replicas gradually scale back to 1"
echo ""

# Wait long enough for at least one scale-down step
WAIT_SECS=300
INTERVAL=30
STEPS=$((WAIT_SECS / INTERVAL))
for i in $(seq 1 "$STEPS"); do
    printf "  Waiting... (%ds / %ds)\n" "$((i * INTERVAL))" "$WAIT_SECS"
    sleep "$INTERVAL"
    show_pods
    CURRENT=$(kubectl -n "$NAMESPACE" get deployment demo-app -o jsonpath='{.spec.replicas}')
    if [ "$CURRENT" -le 1 ]; then
        echo "  Scaled down to 1 pod - done."
        break
    fi
done

wait_for_user

# -----------------------------------------------
# Summary
# -----------------------------------------------
print_header "DEMO COMPLETE"
echo "Summary:"
echo "  A) Low rate (~2 req/s)    -> stayed at 1 pod"
echo "  B) Burst (~50 req/s 10s) -> KEDA scaled up pods"
echo "  C) Cool down (0 req/s)   -> KEDA gradually scaled back to 1 pod (1 pod/min)"
echo ""
echo "Inspect the ScaledObject:"
echo "  kubectl -n $NAMESPACE describe scaledobject demo-app-scaler"
echo "  kubectl -n $NAMESPACE get hpa"
echo ""
echo "To clean up: ./teardown.sh"
