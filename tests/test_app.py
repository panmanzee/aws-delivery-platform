from fastapi.testclient import TestClient
from prometheus_client import REGISTRY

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
    monkeypatch.setenv("FAULT_ERROR_PERCENT", "100")
    assert client.get("/").status_code == 500
    assert client.get("/healthz").status_code == 200


def sample(name, **labels):
    return REGISTRY.get_sample_value(name, labels) or 0.0


def test_unhandled_exception_counts_as_5xx():
    @app.get("/_boom")
    def boom():
        raise RuntimeError("boom")

    before = sample("http_requests_total", path="/_boom", code="500")
    crashing = TestClient(app, raise_server_exceptions=False)
    assert crashing.get("/_boom").status_code == 500
    assert sample("http_requests_total", path="/_boom", code="500") == before + 1


def test_unknown_paths_share_one_label():
    before = sample("http_requests_total", path="unmatched", code="404")
    for i in range(5):
        assert client.get(f"/random-{i}").status_code == 404
    assert sample("http_requests_total", path="unmatched", code="404") == before + 5
    assert 'path="/random-0"' not in client.get("/metrics").text
