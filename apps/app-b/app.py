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

# Tracing is off unless TRACING_ENABLED=true, so v1 behaviour is the default.
TRACING_ENABLED = os.getenv("TRACING_ENABLED", "false").lower() == "true"
TRACE_SAMPLE_RATIO = float(os.getenv("TRACE_SAMPLE_RATIO", "0.25"))
TRACE_EXPORTER = os.getenv("TRACE_EXPORTER", "gcp")  # "console" is for local tests only
GCP_PROJECT = os.getenv("GOOGLE_CLOUD_PROJECT", "")
_trace_api = None  # set by setup_tracing() when tracing is active

# Cloud Profiler is off unless PROFILER_ENABLED=true.
PROFILER_ENABLED = os.getenv("PROFILER_ENABLED", "false").lower() == "true"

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
        if _trace_api is not None:
            # Cloud Logging turns these fields into the log entry's trace, so a trace links to its logs.
            ctx = _trace_api.get_current_span().get_span_context()
            if ctx.is_valid:
                entry["logging.googleapis.com/trace"] = f"projects/{GCP_PROJECT}/traces/{ctx.trace_id:032x}"
                entry["logging.googleapis.com/spanId"] = f"{ctx.span_id:016x}"
                entry["logging.googleapis.com/trace_sampled"] = bool(ctx.trace_flags.sampled)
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

def setup_tracing(fastapi_app: FastAPI) -> None:
    """Send traces to Cloud Trace. Any failure is logged and the app keeps serving without tracing."""
    global _trace_api
    if not TRACING_ENABLED:
        return
    try:
        from opentelemetry import propagate, trace
        from opentelemetry.instrumentation.fastapi import FastAPIInstrumentor
        from opentelemetry.propagators.cloud_trace_propagator import CloudTraceFormatPropagator
        from opentelemetry.propagators.composite import CompositePropagator
        from opentelemetry.sdk.resources import Resource
        from opentelemetry.sdk.trace import TracerProvider
        from opentelemetry.sdk.trace.export import BatchSpanProcessor, ConsoleSpanExporter
        from opentelemetry.sdk.trace.sampling import TraceIdRatioBased
        from opentelemetry.trace.propagation.tracecontext import TraceContextTextMapPropagator

        if TRACE_EXPORTER == "console":
            exporter = ConsoleSpanExporter(out=sys.stdout, formatter=lambda span: span.to_json(indent=None) + "\n")
        else:
            from opentelemetry.exporter.cloud_trace import CloudTraceSpanExporter

            # resource_regex copies the matching resource attributes (cluster, pod, service) onto every span.
            exporter = CloudTraceSpanExporter(project_id=GCP_PROJECT or None, resource_regex=r"^(k8s|service)\..*")

        resource = Resource.create(
            {
                "service.name": APP_NAME,
                "service.version": VERSION,
                "k8s.cluster.name": CLUSTER_NAME,
                "k8s.pod.name": POD_NAME,
            }
        )
        # TraceIdRatioBased decides from the trace ID, so every service in a trace makes the same decision.
        provider = TracerProvider(resource=resource, sampler=TraceIdRatioBased(TRACE_SAMPLE_RATIO))
        provider.add_span_processor(BatchSpanProcessor(exporter))
        trace.set_tracer_provider(provider)
        # The load balancer sends X-Cloud-Trace-Context; app-to-app calls also carry W3C traceparent.
        propagate.set_global_textmap(CompositePropagator([CloudTraceFormatPropagator(), TraceContextTextMapPropagator()]))
        # excluded_urls: no spans for health probes. exclude_spans: drop the ASGI receive/send child spans, which add
        # three spans per request and no information.
        FastAPIInstrumentor.instrument_app(fastapi_app, excluded_urls="healthz,readyz", exclude_spans=["receive", "send"])
        _trace_api = trace
        log.info(f"tracing enabled: exporter={TRACE_EXPORTER} sample_ratio={TRACE_SAMPLE_RATIO}")
    except Exception as exc:  # tracing must never stop the app from serving
        log.warning(f"tracing setup failed, continuing without tracing: {exc}")


def setup_profiler() -> None:
    """Start the Cloud Profiler agent. Any failure is logged and the app keeps serving."""
    if not PROFILER_ENABLED:
        return
    try:
        import googlecloudprofiler

        googlecloudprofiler.start(service=APP_NAME, service_version=VERSION, project_id=GCP_PROJECT or None)
        log.info("profiler started")
    except Exception as exc:  # profiling must never stop the app from serving
        log.warning(f"profiler not started, continuing without it: {type(exc).__name__}: {exc}")


setup_profiler()
setup_tracing(app)