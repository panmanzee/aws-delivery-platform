import logging
import math
import os
import random
import time

from fastapi import FastAPI, Request, Response
from fastapi.responses import JSONResponse
from prometheus_client import CONTENT_TYPE_LATEST, Counter, Histogram, generate_latest

log = logging.getLogger("uvicorn.error")


def parse_fault_percent(raw: str) -> float:
    """FAULT_ERROR_PERCENT as 0..100. An invalid value means no faults, not a crashing request."""
    try:
        value = float(raw)
    except ValueError:
        value = math.nan
    if math.isnan(value):
        log.warning("invalid FAULT_ERROR_PERCENT=%r, using 0", raw)
        return 0.0
    return min(max(value, 0.0), 100.0)


FAULT_ERROR_PERCENT = parse_fault_percent(os.getenv("FAULT_ERROR_PERCENT", "0"))

app = FastAPI(title="delivery-api")

REQS = Counter("http_requests_total", "HTTP requests", ["path", "code"])
LAT = Histogram(
    "http_request_duration_seconds",
    "HTTP latency",
    ["path"],
    buckets=(0.01, 0.05, 0.1, 0.25, 0.3, 0.5, 1, 2.5),
)


def route_label(request: Request) -> str:
    """Route template (/items/{id}), never the raw path: keeps label cardinality bounded."""
    route = request.scope.get("route")
    return getattr(route, "path", None) or "unmatched"


@app.middleware("http")
async def metrics_mw(request: Request, call_next):
    start = time.perf_counter()
    code = "500"  # an unhandled exception is a 5xx even though no response object exists
    try:
        resp = await call_next(request)
        code = str(resp.status_code)
        return resp
    finally:
        path = route_label(request)
        if path != "/metrics":
            LAT.labels(path).observe(time.perf_counter() - start)
            REQS.labels(path, code).inc()


@app.get("/healthz")
def healthz():
    return {"status": "ok"}


@app.get("/")
def root():
    if random.random() * 100 < FAULT_ERROR_PERCENT:
        return JSONResponse({"error": "injected fault"}, status_code=500)
    return {"service": "delivery-api", "version": "0.1.0"}


@app.get("/metrics")
def metrics():
    return Response(generate_latest(), media_type=CONTENT_TYPE_LATEST)
