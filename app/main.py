import os
import random
import time

from fastapi import FastAPI, Request, Response
from fastapi.responses import JSONResponse
from prometheus_client import CONTENT_TYPE_LATEST, Counter, Histogram, generate_latest

app = FastAPI(title="delivery-api")

REQS = Counter("http_requests_total", "HTTP requests", ["path", "code"])
LAT = Histogram(
    "http_request_duration_seconds",
    "HTTP latency",
    ["path"],
    buckets=(0.01, 0.05, 0.1, 0.25, 0.3, 0.5, 1, 2.5),
)


@app.middleware("http")
async def metrics_mw(request: Request, call_next):
    start = time.perf_counter()
    resp = await call_next(request)
    path = request.url.path
    if path != "/metrics":
        LAT.labels(path).observe(time.perf_counter() - start)
        REQS.labels(path, str(resp.status_code)).inc()
    return resp


@app.get("/healthz")
def healthz():
    return {"status": "ok"}


@app.get("/")
def root():
    if random.random() * 100 < float(os.getenv("FAULT_ERROR_PERCENT", "0")):
        return JSONResponse({"error": "injected fault"}, status_code=500)
    return {"service": "delivery-api", "version": "0.1.0"}


@app.get("/metrics")
def metrics():
    return Response(generate_latest(), media_type=CONTENT_TYPE_LATEST)
