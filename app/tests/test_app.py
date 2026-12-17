"""Tests describing what the web app must do."""
import pytest

from webapp import create_app


@pytest.fixture
def client(monkeypatch):
    monkeypatch.setenv("APP_NAME", "Test App")
    monkeypatch.setenv("APP_ENV", "testing")
    return create_app().test_client()


def test_home_page_shows_settings_from_environment(client):
    response = client.get("/")
    assert response.status_code == 200
    assert "Test App" in response.text
    assert "testing" in response.text


def test_health_reports_ok(client):
    response = client.get("/health")
    assert response.status_code == 200
    assert response.json["status"] == "ok"
    assert response.json["uptime_seconds"] >= 0


def test_unknown_page_returns_404(client):
    assert client.get("/does-not-exist").status_code == 404


def test_settings_are_escaped_in_html(monkeypatch):
    monkeypatch.setenv("APP_NAME", "<script>alert(1)</script>")
    monkeypatch.setenv("APP_ENV", "testing")
    page = create_app().test_client().get("/").text
    assert "<script>" not in page


def test_missing_setting_stops_the_app(monkeypatch):
    monkeypatch.delenv("APP_NAME", raising=False)
    monkeypatch.setenv("APP_ENV", "testing")
    with pytest.raises(RuntimeError, match="APP_NAME"):
        create_app()
