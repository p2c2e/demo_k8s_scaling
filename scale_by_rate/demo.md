# K8s KEDA Pod Scaling Demo

Demonstrates Kubernetes pod autoscaling using KEDA `ScaledObject` with a Prometheus trigger. When requests in the last 60s exceed 600 per pod, KEDA scales up the app deployment. Nginx sits in front as a reverse proxy. Uses a gauge metric to avoid counter-reset issues during pod churn.

## Architecture

```
  curl requests
       |
       v
  +--------+        +------------------+
  | nginx  | -----> | demo-app (1..5)  |  <-- scaled by KEDA
  |  :80   |        |  :5000           |
  +--------+        +------------------+
                           |
                    /metrics (prometheus format)
                           |
                    +------------+
                    | prometheus |  <-- scrapes demo-app pods
                    |   :9090    |
                    +------------+
                           |
                    +----------------+
                    | KEDA           |
                    | ScaledObject   |  <-- queries prometheus
                    +----------------+
```

## Scaling Rules (ScaledObject)

### Metric

Uses a **gauge** (`http_requests_last_60s`) instead of a counter to avoid Prometheus counter-reset inflation during pod churn. Each pod tracks requests received in its sliding 60s window. When a pod dies, its gauge simply disappears -- no phantom rate spikes.

### Scale Up
| Parameter | Value |
|-----------|-------|
| Trigger | `prometheus` - `sum(http_requests_last_60s) or vector(0)` |
| Metric type | `AverageValue` (KEDA divides total by replica count) |
| Threshold | 600 requests/min per pod |
| Polling interval | 10s |

### Scale Down
| Parameter | Value |
|-----------|-------|
| Stabilization window | 60s (must be quiet for 1 min before scale-down starts) |
| Policy | Remove 1 pod every 60s |
| Cooldown period | 30s |
| Min replicas | 1 |
| Max replicas | 5 |

## Prerequisites

- Kubernetes cluster (minikube, kind, etc.)
- KEDA installed (`kubectl get crd scaledobjects.keda.sh` to verify)
- Docker (to build the app image)
- kubectl, curl, python3

## How to Run

### 1. Deploy

```bash
./deploy.sh
```

This builds the Docker image, loads it into the cluster, and applies all K8s manifests (namespace, prometheus, app, nginx, KEDA ScaledObject).

### 2. Run the demo

```bash
./demo.sh
```

Three scenarios run automatically:

| Scenario | Traffic | Expected Behavior |
|----------|---------|-------------------|
| A | ~2 req/s for 10s | Stays at 1 pod |
| B | ~50 req/s for 10s | KEDA scales up to 2-5 pods |
| C | 0 req/s | KEDA gradually removes 1 pod/min back to 1 |

### 3. Cleanup

```bash
./cleanup.sh
```

## Manual Inspection

```bash
# Watch pods scale in real-time
kubectl -n scaling-demo get pods -w

# Check KEDA ScaledObject status
kubectl -n scaling-demo describe scaledobject demo-app-scaler

# Check HPA created by KEDA
kubectl -n scaling-demo get hpa

# Query Prometheus directly
kubectl -n scaling-demo port-forward svc/prometheus 9090:9090
# Then open: http://localhost:9090/graph?g0.expr=sum(http_requests_last_60s)
```

## Files

| File | Purpose |
|------|---------|
| `app.py` | Flask app with Prometheus gauge metric (`http_requests_last_60s`) |
| `Dockerfile` | Container image for the app |
| `requirements.txt` | Python dependencies |
| `k8s/namespace.yaml` | `scaling-demo` namespace |
| `k8s/app-deployment.yaml` | App Deployment + Service |
| `k8s/nginx.yaml` | Nginx ConfigMap + Deployment + NodePort Service |
| `k8s/prometheus.yaml` | Prometheus with pod discovery, RBAC |
| `k8s/scaledobject.yaml` | KEDA ScaledObject with Prometheus trigger |
| `deploy.sh` | Build and deploy everything |
| `demo.sh` | Curl-based demo with 3 scenarios |
| `cleanup.sh` | Remove all resources |
