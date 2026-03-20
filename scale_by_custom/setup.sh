#!/bin/bash
# setup.sh - Build image and deploy all resources to the cluster
set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
NAMESPACE="custom-scaling-demo"

echo "============================================"
echo "  K8s Custom Scaling Demo - Deploy"
echo "============================================"
echo ""

# Build the app image
echo "[1/4] Building custom-demo-app image..."
docker build -t custom-demo-app:latest "$SCRIPT_DIR"

# If using minikube, load the image into minikube
if command -v minikube &> /dev/null && minikube status &> /dev/null; then
    echo "  Loading image into minikube..."
    minikube image load custom-demo-app:latest
fi

# If using kind, load the image into kind
if command -v kind &> /dev/null && kind get clusters &> /dev/null 2>&1; then
    CLUSTER=$(kind get clusters 2>/dev/null | head -1)
    if [ -n "$CLUSTER" ]; then
        echo "  Loading image into kind cluster: $CLUSTER..."
        kind load docker-image custom-demo-app:latest --name "$CLUSTER"
    fi
fi

# Apply manifests in order
echo ""
echo "[2/4] Creating namespace and deploying Prometheus..."
kubectl apply -f "$SCRIPT_DIR/k8s/namespace.yaml"
kubectl apply -f "$SCRIPT_DIR/k8s/prometheus.yaml"

echo ""
echo "[3/4] Deploying app and nginx..."
kubectl apply -f "$SCRIPT_DIR/k8s/app-deployment.yaml"
kubectl apply -f "$SCRIPT_DIR/k8s/nginx.yaml"

echo ""
echo "[4/4] Creating KEDA ScaledObject..."
kubectl apply -f "$SCRIPT_DIR/k8s/scaledobject.yaml"

echo ""
echo "Waiting for pods to be ready..."
kubectl -n "$NAMESPACE" wait --for=condition=ready pod -l app=demo-app --timeout=60s
kubectl -n "$NAMESPACE" wait --for=condition=ready pod -l app=nginx --timeout=60s
kubectl -n "$NAMESPACE" wait --for=condition=ready pod -l app=prometheus --timeout=60s

echo ""
echo "============================================"
echo "  Deployment complete"
echo "============================================"
echo ""
kubectl -n "$NAMESPACE" get pods
echo ""
echo "ScaledObject status:"
kubectl -n "$NAMESPACE" get scaledobject demo-app-scaler
echo ""
echo "Access via: curl http://localhost:30081/"
echo "  (or use: kubectl -n $NAMESPACE port-forward svc/nginx 8081:80)"
echo ""
echo "Run ./demo.sh to start the scaling demo"
