# ──────────────────────────────────────────────────────────────
# Stage 1: Builder — installs dependencies in isolation
# ──────────────────────────────────────────────────────────────
FROM python:3.12-slim AS builder

WORKDIR /build

# Install build tools only in builder stage
RUN apt-get update && apt-get install -y --no-install-recommends \
    gcc \
    && rm -rf /var/lib/apt/lists/*

COPY requirements.txt .
RUN pip install --upgrade pip \
    && pip install --no-cache-dir --prefix=/install -r requirements.txt


# ──────────────────────────────────────────────────────────────
# Stage 2: Runtime — minimal attack surface
# ──────────────────────────────────────────────────────────────
FROM python:3.12-slim AS runtime

# Security: run as non-root
RUN groupadd --gid 1001 pulse \
    && useradd --uid 1001 --gid pulse --no-create-home pulse

WORKDIR /app

# Copy installed packages from builder
COPY --from=builder /install /usr/local

# Copy application source
COPY --chown=pulse:pulse main.py .

# Drop to non-root user
USER pulse

EXPOSE 8000

# Uvicorn with production settings
# --workers 1: let HPA handle scaling at pod level (not process level)
# --no-access-log: structured logs only; Loki/Promtail handles log shipping
CMD ["uvicorn", "main:app", \
     "--host", "0.0.0.0", \
     "--port", "8000", \
     "--workers", "1", \
     "--loop", "uvloop", \
     "--http", "httptools", \
     "--no-access-log"]
