#!/bin/bash
# demo.sh - Demonstrates custom /scale endpoint-driven scaling
set -e

NAMESPACE="custom-scaling-demo"

# Determine access URL - try NodePort first, fall back to port-forward
URL=""
if curl -s --connect-timeout 2 http://localhost:30081/health > /dev/null 2>&1; then
    URL="http://localhost:30081"
elif curl -s --connect-timeout 2 http://localhost:8081/health > /dev/null 2>&1; then
    URL="http://localhost:8081"
else
    echo "Starting port-forward to nginx service..."
    kubectl -n "$NAMESPACE" port-forward svc/nginx 8081:80 &
    PF_PID=$!
    trap "kill $PF_PID 2>/dev/null" EXIT
    sleep 2
    URL="http://localhost:8081"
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
# SCENARIO A: Baseline - 1 pod, no /scale calls
# -----------------------------------------------
print_header "SCENARIO A: Baseline (no /scale calls)"
echo "Sending normal requests to / endpoint..."
echo "Expected: stays at 1 pod (no /scale triggers)"
echo ""

for i in $(seq 1 5); do
    resp=$(curl -s "$URL/")
    pod=$(echo "$resp" | python3 -c "import sys,json; print(json.load(sys.stdin).get('pod','?'))" 2>/dev/null)
    printf "  [%d] GET /  -> pod=%s\n" "$i" "$pod"
    sleep 0.5
done

echo ""
show_pods
show_hpa

wait_for_user

# -----------------------------------------------
# SCENARIO B: Hit /scale 3 times -> scale to ~4 pods
# -----------------------------------------------
print_header "SCENARIO B: Trigger /scale 3 times"
echo "Calling /scale 3 times..."
echo "Expected: KEDA sees metric=3, scales to ~3 pods (1 per /scale request)"
echo ""

for i in $(seq 1 3); do
    resp=$(curl -s "$URL/scale")
    count=$(echo "$resp" | python3 -c "import sys,json; print(json.load(sys.stdin).get('scale_requests_in_window','?'))" 2>/dev/null)
    printf "  [%d] GET /scale -> scale_requests_in_window=%s\n" "$i" "$count"
    sleep 1
done

echo ""
echo "Waiting 15s for KEDA to react (pollingInterval=5s)..."
sleep 15

show_pods
show_hpa

echo "Waiting for all pods to be ready..."
kubectl -n "$NAMESPACE" wait --for=condition=ready pod -l app=demo-app --timeout=60s > /dev/null 2>&1
echo ""

show_pods

echo "Sending requests to show load balancing..."
echo ""
for i in $(seq 1 10); do
    resp=$(curl -s "$URL/")
    pod=$(echo "$resp" | python3 -c "import sys,json; print(json.load(sys.stdin).get('pod','?'))" 2>/dev/null)
    printf "  [%02d] pod=%s\n" "$i" "$pod"
    sleep 0.3
done

wait_for_user

# -----------------------------------------------
# SCENARIO C: Cool down - no /scale for 30s -> scale down
# -----------------------------------------------
print_header "SCENARIO C: Cool Down (no /scale traffic)"
echo "Stopping all /scale requests."
echo "After 30s the sliding window empties, KEDA scales down."
echo "Expected: Replicas gradually return to 1"
echo ""

WAIT_SECS=180
INTERVAL=15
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
echo "  A) No /scale calls           -> stayed at 1 pod"
echo "  B) 3x /scale calls           -> KEDA scaled to ~3 pods"
echo "  C) No /scale for 30s+        -> KEDA scaled back to 1 pod"
echo ""
echo "Inspect the ScaledObject:"
echo "  kubectl -n $NAMESPACE describe scaledobject demo-app-scaler"
echo "  kubectl -n $NAMESPACE get hpa"
echo ""
echo "To clean up: ./teardown.sh"
