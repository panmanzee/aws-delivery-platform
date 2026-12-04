from fastapi.testclient import TestClient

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
