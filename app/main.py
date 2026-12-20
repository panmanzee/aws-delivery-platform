import json
import logging
import math
import os
import re
import secrets
import time
import uuid

from fastapi import FastAPI, Request, Response
from fastapi.responses import JSONResponse
from prometheus_client import CONTENT_TYPE_LATEST, Counter, Histogram, generate_latest

log = logging.getLogger("uvicorn.error")

_SAFE_REQUEST_ID_RE = re.compile(r"^[A-Za-z0-9._-]{1,64}$")

SECURITY_HEADERS = {
    "X-Content-Type-Options": "nosniff",
    "X-Frame-Options": "DENY",
    "Referrer-Policy": "no-referrer",
    "Content-Security-Policy": "default-src 'none'; frame-ancestors 'none'",
    "Permissions-Policy": "geolocation=(), microphone=(), camera=()",
    "Cache-Control": "no-store",
}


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


def parse_positive_float(raw: str, default: float) -> float:
    """Parse a positive finite float environment variable, falling back safely on invalid input."""
    try:
        value = float(raw)
    except ValueError:
        return default
    if not math.isfinite(value) or value <= 0:
        return default
    return value


def sanitize_request_id(raw: str | None) -> str:
    """Validate request ID or generate UUID4 to prevent log/header injection (OWASP A03)."""
    if raw and _SAFE_REQUEST_ID_RE.fullmatch(raw):
        return raw
    return uuid.uuid4().hex


class TokenBucketLimiter:
    """Lightweight per-client in-memory token bucket to mitigate request floods (OWASP A04)."""

    def __init__(self, rps: float, burst: float) -> None:
        self.rps = rps
        self.burst = burst
        self._buckets: dict[str, tuple[float, float]] = {}

    def allow(self, key: str, now: float | None = None) -> bool:
        ts = time.monotonic() if now is None else now
        # Bound memory against spoofed client keys
        if len(self._buckets) > 4096 and key not in self._buckets:
            self._buckets.clear()
        tokens, last = self._buckets.get(key, (self.burst, ts))
        elapsed = max(0.0, ts - last)
        tokens = min(self.burst, tokens + elapsed * self.rps)
        if tokens < 1.0:
            self._buckets[key] = (tokens, ts)
            return False
        self._buckets[key] = (tokens - 1.0, ts)
        return True

    def reset(self) -> None:
        self._buckets.clear()


FAULT_ERROR_PERCENT = parse_fault_percent(os.getenv("FAULT_ERROR_PERCENT", "0"))
ENABLE_OPENAPI = os.getenv("ENABLE_OPENAPI", "false").lower() == "true"
RATE_LIMITER = TokenBucketLimiter(
    rps=parse_positive_float(os.getenv("RATE_LIMIT_RPS", "100"), 100.0),
    burst=parse_positive_float(os.getenv("RATE_LIMIT_BURST", "200"), 200.0),
)

app = FastAPI(
    title="delivery-api",
    docs_url="/docs" if ENABLE_OPENAPI else None,
    redoc_url="/redoc" if ENABLE_OPENAPI else None,
    openapi_url="/openapi.json" if ENABLE_OPENAPI else None,
)

REQS = Counter("http_requests_total", "HTTP requests", ["path", "code"])
SEC_EVENTS = Counter("http_security_events_total", "Security-relevant HTTP events", ["event"])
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


def client_key(request: Request) -> str:
    """Extract client IP for rate limiting without trusting arbitrary spoofed headers."""
    return request.client.host if request.client else "unknown"


@app.middleware("http")
async def security_and_metrics_mw(request: Request, call_next):
    start = time.perf_counter()
    req_id = sanitize_request_id(request.headers.get("x-request-id"))
    raw_path = request.url.path
    code = "500"  # an unhandled exception is a 5xx even though no response object exists

    try:
        # Exempt health probes and Prometheus scrapes from rate limiting
        if raw_path not in ("/healthz", "/metrics") and not RATE_LIMITER.allow(client_key(request)):
            SEC_EVENTS.labels("rate_limited").inc()
            log.warning(
                json.dumps(
                    {
                        "event": "rate_limited",
                        "request_id": req_id,
                        "client": client_key(request),
                        "method": request.method,
                    }
                )
            )
            resp: Response = JSONResponse(
                {"error": "rate limit exceeded", "request_id": req_id},
                status_code=429,
                headers={"Retry-After": "1"},
            )
        else:
            resp = await call_next(request)
        code = str(resp.status_code)
    except Exception:
        SEC_EVENTS.labels("unhandled_exception").inc()
        log.exception(
            json.dumps(
                {
                    "event": "unhandled_exception",
                    "request_id": req_id,
                    "method": request.method,
                    "path": route_label(request),
                }
            )
        )
        resp = JSONResponse(
            {"error": "internal server error", "request_id": req_id},
            status_code=500,
        )
        code = "500"
    finally:
        path = route_label(request)
        if path != "/metrics":
            LAT.labels(path).observe(time.perf_counter() - start)
            REQS.labels(path, code).inc()

    for header, value in SECURITY_HEADERS.items():
        resp.headers.setdefault(header, value)
    resp.headers["X-Request-ID"] = req_id
    return resp


@app.get("/healthz")
def healthz():
    return {"status": "ok"}


@app.get("/")
def root():
    if (secrets.randbelow(10000) / 100.0) < FAULT_ERROR_PERCENT:
        return JSONResponse({"error": "injected fault"}, status_code=500)
    return {"service": "delivery-api", "version": "0.1.0"}


@app.get("/metrics")
def metrics():
    return Response(generate_latest(), media_type=CONTENT_TYPE_LATEST)
