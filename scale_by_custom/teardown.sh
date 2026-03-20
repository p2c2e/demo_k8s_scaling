#!/bin/bash
# teardown.sh - Remove all demo resources from the cluster
set -e

NAMESPACE="custom-scaling-demo"

echo "Removing KEDA ScaledObject..."
kubectl delete scaledobject demo-app-scaler -n "$NAMESPACE" --ignore-not-found

echo "Removing deployments and services..."
kubectl delete -f "$(dirname "$0")/k8s/nginx.yaml" --ignore-not-found
kubectl delete -f "$(dirname "$0")/k8s/app-deployment.yaml" --ignore-not-found
kubectl delete -f "$(dirname "$0")/k8s/prometheus.yaml" --ignore-not-found

echo "Removing namespace..."
kubectl delete namespace "$NAMESPACE" --ignore-not-found

echo "Removing ClusterRole/Binding..."
kubectl delete clusterrole prometheus-custom-scaling-demo --ignore-not-found
kubectl delete clusterrolebinding prometheus-custom-scaling-demo --ignore-not-found

echo ""
echo "Cleanup complete."
