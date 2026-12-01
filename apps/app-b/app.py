"""App B: stateless catalog service used for the SRE assessment.

Independent of App A (separate code, image and namespace). It uses the same JSON
logging contract so both apps can be analysed with the same BigQuery queries.
"""

import json
import logging
import os
import random
import socket
import sys
import time
import traceback

from fastapi import FastAPI, Request
from fastapi.responses import JSONResponse

APP_NAME = os.getenv("APP_NAME", "app-b")
CLUSTER_NAME = os.getenv("CLUSTER_NAME", "unknown")
VERSION = os.getenv("APP_VERSION", "v1")
POD_NAME = os.getenv("HOSTNAME", socket.gethostname())
CATALOG_NAME = os.getenv("CATALOG_NAME", "demo-catalog")

ITEMS = [
    {"id": 1, "name": "widget", "price": 9.99},
    {"id": 2, "name": "gadget", "price": 19.5},
    {"id": 3, "name": "gizmo", "price": 4.25},
]


class JsonFormatter(logging.Formatter):
    def format(self, record: logging.LogRecord) -> str:
        entry = {
            "severity": record.levelname,
            "message": record.getMessage(),
            "app": APP_NAME,
            "cluster": CLUSTER_NAME,
            "pod": POD_NAME,
            "version": VERSION,
        }
        entry.update(getattr(record, "fields", {}))
        return json.dumps(entry)


handler = logging.StreamHandler(sys.stdout)
handler.setFormatter(JsonFormatter())
log = logging.getLogger("app")
log.setLevel(logging.INFO)
log.handlers = [handler]
log.propagate = False

app = FastAPI(title=APP_NAME)


@app.middleware("http")
async def access_log(request: Request, call_next):
    started = time.perf_counter()
    status = 500
    try:
        response = await call_next(request)
        status = response.status_code
        return response
    finally:
        latency_ms = round((time.perf_counter() - started) * 1000, 2)
        # Health probes are excluded so they do not drown real traffic.
        if request.url.path not in ("/healthz", "/readyz"):
            severity = "ERROR" if status >= 500 else "WARNING" if status >= 400 else "INFO"
            record = log.makeRecord(
                "app",
                getattr(logging, severity),
                __file__,
                0,
                f"{request.method} {request.url.path} {status}",
                None,
                None,
                extra={
                    "fields": {
                        "method": request.method,
                        "path": request.url.path,
                        "status": status,
                        "latency_ms": latency_ms,
                    }
                },
            )
            log.handle(record)


def info() -> dict:
    return {"app": APP_NAME, "cluster": CLUSTER_NAME, "pod": POD_NAME, "version": VERSION}


@app.get("/")
def index():
    return {**info(), "message": f"hello from {APP_NAME}", "catalog": CATALOG_NAME}


@app.get("/healthz")
def healthz():
    return {"status": "ok"}


@app.get("/readyz")
def readyz():
    return {"status": "ready"}


@app.get("/items")
def items():
    return {**info(), "catalog": CATALOG_NAME, "items": ITEMS}


@app.get("/items/{item_id}")
def item(item_id: int):
    for entry in ITEMS:
        if entry["id"] == item_id:
            return {**info(), "item": entry}
    return JSONResponse(status_code=404, content={**info(), "error": "item not found"})


@app.get("/slow")
def slow(ms: int = 0):
    """Sleep for `ms` milliseconds (random 200-2000 if not given) to create latency."""
    delay = ms if ms > 0 else random.randint(200, 2000)
    time.sleep(delay / 1000)
    return {**info(), "slept_ms": delay}


@app.get("/error")
def error():
    """Controlled failure: logs a stack trace so Error Reporting groups it, returns 500."""
    try:
        raise RuntimeError("controlled failure from /error")
    except RuntimeError:
        log.error(traceback.format_exc())
        return JSONResponse(status_code=500, content={**info(), "error": "controlled failure"})


@app.get("/cpu")
def cpu(ms: int = 300):
    """Burn CPU for `ms` milliseconds so the HPA has something to react to."""
    end = time.perf_counter() + min(ms, 5000) / 1000
    n = 0
    while time.perf_counter() < end:
        n += sum(i * i for i in range(1000))
    return {**info(), "burned_ms": min(ms, 5000)}
