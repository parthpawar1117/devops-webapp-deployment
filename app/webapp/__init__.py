"""A small web app with a home page and a health check."""
import os
import socket
import time

from flask import Flask, jsonify, render_template


def required_setting(name):
    """Read a setting from the environment, or stop with a clear message."""
    value = os.environ.get(name)
    if not value:
        raise RuntimeError(f"Missing required environment variable: {name}")
    return value


def create_app():
    app = Flask(__name__)
    app_name = required_setting("APP_NAME")
    app_env = required_setting("APP_ENV")
    started_at = time.monotonic()

    @app.get("/")
    def home():
        return render_template(
            "index.html",
            app_name=app_name,
            app_env=app_env,
            hostname=socket.gethostname(),
        )

    @app.get("/health")
    def health():
        uptime = round(time.monotonic() - started_at)
        return jsonify(status="ok", uptime_seconds=uptime)

    return app
