# K8s Custom Endpoint Scaling Demo

Demonstrates Kubernetes pod autoscaling driven by a custom `/scale` endpoint. Each request to `/scale` adds a pod. If no `/scale` request arrives for 30 seconds, pods scale back down one at a time. Uses KEDA with a Prometheus trigger on a gauge metric.

## Architecture

```
  curl requests
       |
       v
  +--------+        +------------------+
  | nginx  | -----> | demo-app (1..10) |  <-- scaled by KEDA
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

## How It Works

1. The app exposes a `/scale` endpoint
2. Each `/scale` request records a timestamp in a 30-second sliding window
3. A Prometheus gauge (`scale_requests_last_30s`) reports how many `/scale` requests are in the window
4. KEDA queries `sum(scale_requests_last_30s)` -- the total across all pods
5. With `metricType: Value` and `threshold: 1`, the metric value directly drives the desired replica count
6. No `/scale` calls for 30s -> gauge drops to 0 -> KEDA scales back to minReplicaCount (1)

## Scaling Rules (ScaledObject)

### Scale Up
| Parameter | Value |
|-----------|-------|
| Trigger | `prometheus` - `sum(scale_requests_last_30s) or vector(0)` |
| Metric type | `Value` (metric value = desired replicas) |
| Threshold | 1 |
| Polling interval | 5s |

### Scale Down
| Parameter | Value |
|-----------|-------|
| Stabilization window | 30s |
| Policy | Remove 1 pod every 30s |
| Cooldown period | 30s |
| Min replicas | 1 |
| Max replicas | 10 |

## Endpoints

| Endpoint | Description |
|----------|-------------|
| `GET /` | Returns pod name and uptime |
| `GET /scale` | Triggers a scale event (records timestamp, returns window count) |
| `GET /health` | Health check |
| `GET /metrics` | Prometheus metrics |

## Prerequisites

- Kubernetes cluster (minikube, kind, etc.)
- KEDA installed (`kubectl get crd scaledobjects.keda.sh` to verify)
- Docker (to build the app image)
- kubectl, curl, python3

## How to Run

### 1. Deploy

```bash
./setup.sh
```

Builds the Docker image, loads it into the cluster, and applies all K8s manifests.

### 2. Run the demo

```bash
./demo.sh
```

Three scenarios run automatically:

| Scenario | Action | Expected Behavior |
|----------|--------|-------------------|
| A | Normal requests to `/` | Stays at 1 pod |
| B | 3 requests to `/scale` | Scales up to ~3 pods |
| C | No `/scale` for 30s+ | Scales back to 1 pod |

### 3. Manual testing

```bash
# Trigger scale-up (each call = +1 pod desire)
curl http://localhost:30081/scale

# Watch pods
kubectl -n custom-scaling-demo get pods -w
```

### 4. Cleanup

```bash
./teardown.sh
```

## Manual Inspection

```bash
# Watch pods scale in real-time
kubectl -n custom-scaling-demo get pods -w

# Check KEDA ScaledObject status
kubectl -n custom-scaling-demo describe scaledobject demo-app-scaler

# Check HPA created by KEDA
kubectl -n custom-scaling-demo get hpa

# Query Prometheus directly
kubectl -n custom-scaling-demo port-forward svc/prometheus 9090:9090
# Then open: http://localhost:9090/graph?g0.expr=sum(scale_requests_last_30s)
```

## Files

| File | Purpose |
|------|---------|
| `app.py` | Flask app with `/scale` endpoint and Prometheus gauge (`scale_requests_last_30s`) |
| `Dockerfile` | Container image for the app |
| `requirements.txt` | Python dependencies |
| `k8s/namespace.yaml` | `custom-scaling-demo` namespace |
| `k8s/app-deployment.yaml` | App Deployment + Service |
| `k8s/nginx.yaml` | Nginx ConfigMap + Deployment + NodePort Service (port 30081) |
| `k8s/prometheus.yaml` | Prometheus with pod discovery, RBAC |
| `k8s/scaledobject.yaml` | KEDA ScaledObject with Prometheus trigger |
| `setup.sh` | Build and deploy everything |
| `demo.sh` | Curl-based demo with 3 scenarios |
| `teardown.sh` | Remove all resources |
