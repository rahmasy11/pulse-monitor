"""
The Pulse Monitor — FastAPI Service
Simulates real-time event processing with full Prometheus instrumentation.
"""

import asyncio
import random
import time
import logging
from contextlib import asynccontextmanager

from fastapi import FastAPI, Response, status
from fastapi.middleware.cors import CORSMiddleware
from prometheus_client import (
    Counter,
    Gauge,
    Histogram,
    Info,
    generate_latest,
    CONTENT_TYPE_LATEST,
    CollectorRegistry,
    multiprocess,
    REGISTRY,
)

# ──────────────────────────────────────────────────────────────
# Logging
# ──────────────────────────────────────────────────────────────
logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s | %(levelname)s | %(name)s | %(message)s",
)
log = logging.getLogger("pulse")

# ──────────────────────────────────────────────────────────────
# Prometheus Metrics — the centrepiece of this project
# ──────────────────────────────────────────────────────────────

# PRIMARY GAUGE: current processing latency in milliseconds
processing_latency = Gauge(
    "pulse_processing_latency_ms",
    "Current simulated processing latency in milliseconds",
    labelnames=["pipeline", "region"],
)

# PRIMARY COUNTER: total events ingested since pod start
total_events = Counter(
    "pulse_total_events_processed",
    "Total number of events processed since service start",
    labelnames=["pipeline", "status"],
)

# HISTOGRAM: latency distribution (for p50/p95/p99 in Grafana)
latency_histogram = Histogram(
    "pulse_event_processing_duration_seconds",
    "Event processing duration histogram",
    labelnames=["pipeline"],
    buckets=[0.01, 0.05, 0.1, 0.25, 0.5, 1.0, 2.5, 5.0],
)

# GAUGE: active worker goroutine-equivalent tasks
active_workers = Gauge(
    "pulse_active_workers",
    "Number of currently active processing workers",
)

# INFO: static build/version metadata
service_info = Info(
    "pulse_service",
    "Static metadata about the Pulse service",
)
service_info.info(
    {
        "version": "1.0.0",
        "build_date": "2025-01-01",
        "git_commit": "abc1234",
        "environment": "production",
    }
)

# ──────────────────────────────────────────────────────────────
# Background simulation task
# ──────────────────────────────────────────────────────────────

PIPELINES = ["ingest", "transform", "enrich"]
REGIONS = ["us-east-1", "eu-west-1", "ap-south-1"]
_simulation_running = False


async def simulate_event_processing():
    """
    Simulates realistic event traffic with occasional latency spikes.
    Runs as a background asyncio task for the lifetime of the pod.
    """
    global _simulation_running
    _simulation_running = True
    log.info("Event simulation loop started.")

    while _simulation_running:
        for pipeline in PIPELINES:
            region = random.choice(REGIONS)

            # Simulate occasional latency spikes (mimics real-world pressure)
            base_latency_ms = random.uniform(20, 150)
            spike = random.random() < 0.05  # 5% chance of spike
            if spike:
                base_latency_ms = random.uniform(500, 1200)
                log.warning(
                    "Latency spike detected on pipeline=%s latency=%.1fms",
                    pipeline,
                    base_latency_ms,
                )

            # Update Gauge
            processing_latency.labels(pipeline=pipeline, region=region).set(
                base_latency_ms
            )

            # Simulate processing duration
            duration_seconds = base_latency_ms / 1000.0
            with latency_histogram.labels(pipeline=pipeline).time():
                await asyncio.sleep(duration_seconds * 0.1)  # scaled for demo

            # Increment counter
            status_label = "success" if not spike else "degraded"
            total_events.labels(pipeline=pipeline, status=status_label).inc(
                random.randint(1, 50)
            )

        # Update worker gauge
        active_workers.set(random.randint(2, 10))
        await asyncio.sleep(0.5)

    log.info("Event simulation loop stopped.")


# ──────────────────────────────────────────────────────────────
# App lifespan (replaces deprecated on_event)
# ──────────────────────────────────────────────────────────────

@asynccontextmanager
async def lifespan(app: FastAPI):
    task = asyncio.create_task(simulate_event_processing())
    log.info("Pulse Monitor service started — simulation active.")
    yield
    global _simulation_running
    _simulation_running = False
    task.cancel()
    try:
        await task
    except asyncio.CancelledError:
        pass
    log.info("Pulse Monitor service shutting down.")


# ──────────────────────────────────────────────────────────────
# FastAPI Application
# ──────────────────────────────────────────────────────────────

app = FastAPI(
    title="The Pulse Monitor",
    description="Production-grade observability demo service",
    version="1.0.0",
    lifespan=lifespan,
)

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_methods=["GET"],
    allow_headers=["*"],
)


# ──────────────────────────────────────────────────────────────
# Routes
# ──────────────────────────────────────────────────────────────

@app.get("/healthz", status_code=status.HTTP_200_OK, tags=["Health"])
async def liveness_probe():
    """Kubernetes liveness probe — is the process alive?"""
    return {"status": "alive", "service": "pulse-monitor"}


@app.get("/readyz", status_code=status.HTTP_200_OK, tags=["Health"])
async def readiness_probe():
    """Kubernetes readiness probe — is the service ready to serve traffic?"""
    if not _simulation_running:
        return Response(
            content='{"status":"not_ready","reason":"simulation_not_started"}',
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            media_type="application/json",
        )
    return {"status": "ready", "simulation": "active"}


@app.get("/metrics", tags=["Observability"])
async def metrics_endpoint():
    """
    Prometheus scrape endpoint — exposes all registered metrics.
    ServiceMonitor CRD points to this path.
    """
    return Response(
        content=generate_latest(REGISTRY),
        media_type=CONTENT_TYPE_LATEST,
    )


@app.get("/", tags=["Info"])
async def root():
    """Service info endpoint."""
    return {
        "service": "pulse-monitor",
        "version": "1.0.0",
        "endpoints": {
            "metrics": "/metrics",
            "liveness": "/healthz",
            "readiness": "/readyz",
            "docs": "/docs",
        },
    }


@app.get("/status", tags=["Info"])
async def service_status():
    """Returns current metric snapshot — useful for debugging."""
    return {
        "simulation_running": _simulation_running,
        "pipelines": PIPELINES,
        "regions": REGIONS,
    }
