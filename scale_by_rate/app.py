import os
import time
import threading
from flask import Flask, jsonify
from prometheus_client import Counter, Gauge, generate_latest, CONTENT_TYPE_LATEST

app = Flask(__name__)

HOSTNAME = os.uname().nodename
START_TIME = time.time()

REQUEST_COUNT = Counter(
    "http_requests_total",
    "Total HTTP requests",
    ["method", "endpoint", "pod"],
)

# Gauge that tracks requests received in the last 60s window.
# This avoids counter-reset inflation when pods churn.
RECENT_REQUESTS = Gauge(
    "http_requests_last_60s",
    "Number of requests in the last 60 seconds",
    ["pod"],
)

# Sliding window: list of request timestamps
_request_timestamps = []
_lock = threading.Lock()


def _record_request():
    now = time.time()
    with _lock:
        _request_timestamps.append(now)
        cutoff = now - 60
        while _request_timestamps and _request_timestamps[0] < cutoff:
            _request_timestamps.pop(0)
        RECENT_REQUESTS.labels(pod=HOSTNAME).set(len(_request_timestamps))


@app.route("/")
def index():
    REQUEST_COUNT.labels(method="GET", endpoint="/", pod=HOSTNAME).inc()
    _record_request()
    return jsonify({
        "pod": HOSTNAME,
        "uptime_seconds": round(time.time() - START_TIME, 1),
    })


@app.route("/health")
def health():
    return jsonify({"status": "ok", "pod": HOSTNAME})


@app.route("/metrics")
def metrics():
    # Prune stale timestamps before scrape so gauge is accurate
    now = time.time()
    with _lock:
        cutoff = now - 60
        while _request_timestamps and _request_timestamps[0] < cutoff:
            _request_timestamps.pop(0)
        RECENT_REQUESTS.labels(pod=HOSTNAME).set(len(_request_timestamps))
    return generate_latest(), 200, {"Content-Type": CONTENT_TYPE_LATEST}


if __name__ == "__main__":
    port = int(os.environ.get("PORT", 5000))
    app.run(host="0.0.0.0", port=port)
