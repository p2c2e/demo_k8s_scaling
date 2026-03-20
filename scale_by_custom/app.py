import os
import time
import threading
from flask import Flask, jsonify
from prometheus_client import Gauge, generate_latest, CONTENT_TYPE_LATEST

app = Flask(__name__)

HOSTNAME = os.uname().nodename
START_TIME = time.time()

WINDOW_SECONDS = 30

# Gauge: number of /scale requests in the last 30s.
# KEDA reads this to decide replica count.
SCALE_REQUESTS = Gauge(
    "scale_requests_last_30s",
    "Number of /scale requests in the last 30 seconds",
    ["pod"],
)

# Sliding window of /scale request timestamps
_scale_timestamps = []
_lock = threading.Lock()


def _record_scale_request():
    now = time.time()
    with _lock:
        _scale_timestamps.append(now)
        _prune_stale(now)


def _prune_stale(now=None):
    """Remove timestamps older than the window. Caller must hold _lock."""
    if now is None:
        now = time.time()
    cutoff = now - WINDOW_SECONDS
    while _scale_timestamps and _scale_timestamps[0] < cutoff:
        _scale_timestamps.pop(0)
    SCALE_REQUESTS.labels(pod=HOSTNAME).set(len(_scale_timestamps))


@app.route("/")
def index():
    return jsonify({
        "pod": HOSTNAME,
        "uptime_seconds": round(time.time() - START_TIME, 1),
    })


@app.route("/scale")
def scale():
    _record_scale_request()
    with _lock:
        count = len(_scale_timestamps)
    return jsonify({
        "pod": HOSTNAME,
        "action": "scale requested",
        "scale_requests_in_window": count,
    })


@app.route("/health")
def health():
    return jsonify({"status": "ok", "pod": HOSTNAME})


@app.route("/metrics")
def metrics():
    with _lock:
        _prune_stale()
    return generate_latest(), 200, {"Content-Type": CONTENT_TYPE_LATEST}


if __name__ == "__main__":
    port = int(os.environ.get("PORT", 5000))
    app.run(host="0.0.0.0", port=port)
