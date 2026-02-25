# The Pulse Monitor 🔴
### Production-Grade Kubernetes Observability Demo

> Demonstrates 4+ years of Kubernetes & Observability expertise through a
> complete, runnable platform covering metrics, alerting, autoscaling, and security.

---

## Architecture

```
┌─────────────────────────────────────────────────────────────┐
│                    Kubernetes Cluster                         │
│                                                               │
│  ┌──────────┐    ┌──────────────────┐    ┌───────────────┐  │
│  │  NGINX   │───▶│  Pulse Monitor   │◀───│  Prometheus   │  │
│  │ Ingress  │    │  (FastAPI :8000) │    │  (scrapes     │  │
│  └──────────┘    │                  │    │  /metrics)    │  │
│                  │  /healthz ────── │    └───────┬───────┘  │
│                  │  /readyz ─────── │            │           │
│                  │  /metrics ─────  │    ┌───────▼───────┐  │
│                  └────────┬─────────┘    │    Grafana    │  │
│                           │              │  (Dashboard)  │  │
│                  ┌────────▼─────────┐    └───────┬───────┘  │
│                  │  HPA v2          │            │           │
│                  │  (latency-based) │    ┌───────▼───────┐  │
│                  └──────────────────┘    │ Alertmanager  │  │
│                                         │  → Slack      │  │
│  ┌──────────────────────────────────┐   └───────────────┘  │
│  │ NetworkPolicy: DENY ALL except   │                        │
│  │   - Ingress controller           │                        │
│  │   - Prometheus namespace         │                        │
│  └──────────────────────────────────┘                        │
└─────────────────────────────────────────────────────────────┘
```

## Project Structure

```
pulse-monitor/
├── app/
│   ├── main.py                          # FastAPI app with Prometheus metrics
│   └── requirements.txt
├── Dockerfile                           # Multi-stage, non-root build
├── helm/pulse-monitor/
│   ├── Chart.yaml
│   ├── values.yaml                      # Single source of truth for config
│   └── templates/
│       ├── _helpers.tpl
│       ├── deployment.yaml              # Resource limits + probes
│       ├── service.yaml
│       ├── servicemonitor.yaml          # Prometheus auto-discovery CRD
│       ├── hpa.yaml                     # HPA v2 with custom metric
│       ├── networkpolicy.yaml           # Zero-trust traffic rules
│       └── configmap.yaml
├── monitoring/
│   ├── kube-prometheus-stack-values.yaml
│   ├── prometheus-adapter-values.yaml   # Bridges Prom → K8s custom metrics API
│   ├── alerts/
│   │   ├── prometheus-rules.yaml        # PrometheusRule CRD (latency > 500ms)
│   │   └── alertmanager-config.yaml     # Slack routing
│   └── dashboards/
│       ├── pulse-dashboard.json         # Grafana dashboard JSON
│       └── grafana-dashboard-configmap.yaml
└── setup.sh                             # End-to-end setup script
```

## Quick Start

```bash
# Prerequisites: docker, kind, kubectl, helm
chmod +x setup.sh && ./setup.sh

# Access Grafana
kubectl port-forward svc/kube-prometheus-stack-grafana 3000:80 -n monitoring
# → http://localhost:3000 (admin / changeme-in-production)

# Access Pulse app
kubectl port-forward svc/pulse-monitor 8000:80 -n pulse
# → http://localhost:8000/docs
# → http://localhost:8000/metrics
```

## Key Observability Concepts Demonstrated

| Concept | Implementation |
|---------|---------------|
| Custom Gauge | `pulse_processing_latency_ms` per pipeline/region |
| Custom Counter | `pulse_total_events_processed` per pipeline/status |
| Histogram | `pulse_event_processing_duration_seconds` (p50/p95/p99) |
| Auto-Discovery | ServiceMonitor CRD — no manual Prometheus config |
| Custom-Metric HPA | Scales on latency, not just CPU |
| Alert Pipeline | PrometheusRule → Alertmanager → Slack |
| Zero-Trust Network | NetworkPolicy: DENY ALL, allowlist Ingress + Prometheus |
| Resource Safety | Requests + Limits on every container |
| Security | Non-root, read-only rootfs, dropped capabilities |
| GitOps-Ready | All config in Helm values, no kubectl apply needed |

## Custom Metrics Verification

```bash
# Check prometheus-adapter registered the metric
kubectl get --raw /apis/custom.metrics.k8s.io/v1beta1 \
  | jq '.resources[] | select(.name | contains("latency"))'

# Watch HPA scale decisions
kubectl describe hpa pulse-monitor -n pulse

# Query metric directly
kubectl get --raw \
  "/apis/custom.metrics.k8s.io/v1beta1/namespaces/pulse/pods/*/pulse_processing_latency_ms" \
  | jq .
```

## Alert Testing

```bash
# Simulate a latency spike by patching the deployment env
kubectl set env deploy/pulse-monitor FORCE_SPIKE=true -n pulse

# Watch alerts fire in Alertmanager
kubectl port-forward svc/kube-prometheus-stack-alertmanager 9093 -n monitoring
# → http://localhost:9093
```
