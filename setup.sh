#!/usr/bin/env bash
# ══════════════════════════════════════════════════════════════════
# The Pulse Monitor — Complete Setup Script
# Requires: docker, kubectl, helm, kind (or minikube)
# ══════════════════════════════════════════════════════════════════
set -euo pipefail

# ── CONFIG ─────────────────────────────────────────────────────
CLUSTER_NAME="pulse-monitor"
REGISTRY="localhost:5001"      # Local registry for kind
APP_IMAGE="${REGISTRY}/pulse-monitor:1.0.0"
NAMESPACE="pulse"
MONITORING_NS="monitoring"

echo "================================================================"
echo " STEP 1: LOCAL CLUSTER SETUP"
echo "================================================================"

# Create a local registry (kind doesn't pull from localhost by default)
if ! docker inspect kind-registry &>/dev/null; then
  docker run -d --restart=always -p "5001:5000" --name kind-registry registry:2
fi

# kind cluster config with registry mount + port forwards
cat <<EOF | kind create cluster --name "${CLUSTER_NAME}" --config=-
kind: Cluster
apiVersion: kind.x-k8s.io/v1alpha4
nodes:
  - role: control-plane
    kubeadmConfigPatches:
      - |
        kind: InitConfiguration
        nodeRegistration:
          kubeletExtraArgs:
            node-labels: "ingress-ready=true"
    extraPortMappings:
      - containerPort: 80
        hostPort: 8080
        protocol: TCP
      - containerPort: 443
        hostPort: 8443
        protocol: TCP
  - role: worker
  - role: worker
containerdConfigPatches:
  - |-
    [plugins."io.containerd.grpc.v1.cri".registry.mirrors."localhost:5001"]
      endpoint = ["http://kind-registry:5000"]
EOF

# Connect registry to kind network
docker network connect kind kind-registry 2>/dev/null || true

# Register the local registry with kind
kubectl apply -f - <<EOF
apiVersion: v1
kind: ConfigMap
metadata:
  name: local-registry-hosting
  namespace: kube-public
data:
  localRegistryHosting.v1: |
    host: "localhost:5001"
    help: "https://kind.sigs.k8s.io/docs/user/local-registry/"
EOF

echo "✅ Cluster '${CLUSTER_NAME}' created with 1 control-plane + 2 workers"

echo ""
echo "================================================================"
echo " STEP 2: BUILD & PUSH DOCKER IMAGE"
echo "================================================================"

docker build -t "${APP_IMAGE}" -f Dockerfile app/
docker push "${APP_IMAGE}"
echo "✅ Image pushed: ${APP_IMAGE}"

echo ""
echo "================================================================"
echo " STEP 3: INSTALL MONITORING STACK"
echo "================================================================"

helm repo add prometheus-community https://prometheus-community.github.io/helm-charts
helm repo update

kubectl create namespace "${MONITORING_NS}" --dry-run=client -o yaml | kubectl apply -f -

# Install kube-prometheus-stack (Prometheus + Grafana + Alertmanager)
helm upgrade --install kube-prometheus-stack \
  prometheus-community/kube-prometheus-stack \
  --namespace "${MONITORING_NS}" \
  --values monitoring/kube-prometheus-stack-values.yaml \
  --wait \
  --timeout 10m

echo "✅ kube-prometheus-stack installed"

# Install prometheus-adapter (needed for HPA custom metrics)
helm upgrade --install prometheus-adapter \
  prometheus-community/prometheus-adapter \
  --namespace "${MONITORING_NS}" \
  --values monitoring/prometheus-adapter-values.yaml \
  --wait

echo "✅ prometheus-adapter installed"

# Configure Alertmanager
kubectl create secret generic alertmanager-kube-prometheus-stack-alertmanager \
  --from-file=alertmanager.yaml=monitoring/alerts/alertmanager-config.yaml \
  --namespace "${MONITORING_NS}" \
  --dry-run=client -o yaml | kubectl apply -f -

# Apply PrometheusRules
kubectl apply -f monitoring/alerts/prometheus-rules.yaml

# Import Grafana dashboard
kubectl apply -f monitoring/dashboards/grafana-dashboard-configmap.yaml

echo "✅ Alerting rules and Grafana dashboard configured"

echo ""
echo "================================================================"
echo " STEP 4: DEPLOY PULSE MONITOR APP"
echo "================================================================"

kubectl create namespace "${NAMESPACE}" --dry-run=client -o yaml | kubectl apply -f -

helm upgrade --install pulse-monitor ./helm/pulse-monitor \
  --namespace "${NAMESPACE}" \
  --set image.repository="${REGISTRY}/pulse-monitor" \
  --set image.tag="1.0.0" \
  --wait

echo "✅ Pulse Monitor deployed to namespace: ${NAMESPACE}"

echo ""
echo "================================================================"
echo " STEP 5: VERIFICATION"
echo "================================================================"

echo ""
echo "--- Pod status ---"
kubectl get pods -n "${NAMESPACE}"

echo ""
echo "--- Service ---"
kubectl get svc -n "${NAMESPACE}"

echo ""
echo "--- HPA ---"
kubectl get hpa -n "${NAMESPACE}"

echo ""
echo "--- ServiceMonitor ---"
kubectl get servicemonitor -n "${NAMESPACE}"

echo ""
echo "--- NetworkPolicy ---"
kubectl get networkpolicy -n "${NAMESPACE}"

echo ""
echo "================================================================"
echo " 🎉 SETUP COMPLETE!"
echo "================================================================"
echo ""
echo "Access the services:"
echo ""
echo "  Grafana (admin / changeme-in-production):"
echo "    kubectl port-forward svc/kube-prometheus-stack-grafana 3000:80 -n monitoring"
echo "    → http://localhost:3000"
echo ""
echo "  Prometheus:"
echo "    kubectl port-forward svc/kube-prometheus-stack-prometheus 9090:9090 -n monitoring"
echo "    → http://localhost:9090"
echo ""
echo "  Alertmanager:"
echo "    kubectl port-forward svc/kube-prometheus-stack-alertmanager 9093:9093 -n monitoring"
echo "    → http://localhost:9093"
echo ""
echo "  Pulse App:"
echo "    kubectl port-forward svc/pulse-monitor 8000:80 -n ${NAMESPACE}"
echo "    → http://localhost:8000/docs"
echo "    → http://localhost:8000/metrics"
echo ""
echo "  Verify custom metrics registered:"
echo "    kubectl get --raw /apis/custom.metrics.k8s.io/v1beta1 | jq '.resources[].name'"
echo ""
echo "  Watch HPA decisions in real-time:"
echo "    kubectl describe hpa pulse-monitor -n ${NAMESPACE}"
echo ""
echo "  Trigger a latency spike (scales HPA):"
echo "    kubectl exec -it deploy/pulse-monitor -n ${NAMESPACE} -- \\"
echo "      python -c \"import time; time.sleep(0)\"  # sim restarts with spike"
