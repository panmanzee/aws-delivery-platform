from fastapi.testclient import TestClient
from prometheus_client import REGISTRY

from app import main as app_main
from app.main import app

client = TestClient(app)


def test_healthz():
    r = client.get("/healthz")
    assert r.status_code == 200
    assert r.json() == {"status": "ok"}


def test_metrics_counts_requests():
    client.get("/")
    body = client.get("/metrics").text
    assert 'http_requests_total{code="200",path="/"}' in body
    assert "http_request_duration_seconds_bucket" in body


def test_fault_injection(monkeypatch):
    monkeypatch.setattr(app_main, "FAULT_ERROR_PERCENT", 100.0)
    assert client.get("/").status_code == 500
    assert client.get("/healthz").status_code == 200


def test_fault_percent_parsing(caplog):
    assert app_main.parse_fault_percent("0") == 0.0
    assert app_main.parse_fault_percent("50") == 50.0
    assert app_main.parse_fault_percent("250") == 100.0
    assert app_main.parse_fault_percent("-5") == 0.0
    assert not caplog.records


def test_fault_percent_invalid_is_zero_with_warning(caplog):
    for raw in ("abc", "", "nan"):
        caplog.clear()
        assert app_main.parse_fault_percent(raw) == 0.0
        assert "invalid FAULT_ERROR_PERCENT" in caplog.text


def sample(name, **labels):
    return REGISTRY.get_sample_value(name, labels) or 0.0


def test_unhandled_exception_counts_as_5xx():
    @app.get("/_boom")
    def boom():
        raise RuntimeError("secret internal stack details")

    before = sample("http_requests_total", path="/_boom", code="500")
    crashing = TestClient(app, raise_server_exceptions=False)
    r = crashing.get("/_boom")
    assert r.status_code == 500
    assert sample("http_requests_total", path="/_boom", code="500") == before + 1
    # OWASP A05/A09: never leak internal exception text to callers
    assert "secret internal stack details" not in r.text
    assert r.json()["error"] == "internal server error"
    assert "request_id" in r.json()


def test_unknown_paths_share_one_label():
    before = sample("http_requests_total", path="unmatched", code="404")
    for i in range(5):
        assert client.get(f"/random-{i}").status_code == 404
    assert sample("http_requests_total", path="unmatched", code="404") == before + 5
    assert 'path="/random-0"' not in client.get("/metrics").text


def test_security_headers_present():
    r = client.get("/")
    assert r.status_code == 200
    assert r.headers["x-content-type-options"] == "nosniff"
    assert r.headers["x-frame-options"] == "DENY"
    assert r.headers["referrer-policy"] == "no-referrer"
    assert "default-src 'none'" in r.headers["content-security-policy"]
    assert r.headers["cache-control"] == "no-store"
    assert "x-request-id" in r.headers


def test_openapi_docs_disabled_by_default():
    assert client.get("/docs").status_code == 404
    assert client.get("/redoc").status_code == 404
    assert client.get("/openapi.json").status_code == 404


def test_request_id_sanitization_blocks_log_injection():
    assert app_main.sanitize_request_id("req-123.ok") == "req-123.ok"
    malicious = "abc\r\nFAKE_LOG_ENTRY"
    sanitized = app_main.sanitize_request_id(malicious)
    assert sanitized != malicious
    assert "\r" not in sanitized and "\n" not in sanitized


def test_rate_limiter_enforces_429_and_exempts_healthz(monkeypatch):
    strict_limiter = app_main.TokenBucketLimiter(rps=1.0, burst=2.0)
    monkeypatch.setattr(app_main, "RATE_LIMITER", strict_limiter)
    assert client.get("/").status_code == 200
    assert client.get("/").status_code == 200
    limited = client.get("/")
    assert limited.status_code == 429
    assert limited.headers["retry-after"] == "1"
    # Probes and Prometheus scrapes must remain exempt
    assert client.get("/healthz").status_code == 200
    assert client.get("/metrics").status_code == 200
