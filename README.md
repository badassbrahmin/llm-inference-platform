# LLM Inference Platform

A self-hosted LLM server running on Kubernetes with a GPU, monitored with Prometheus and Grafana, and tuned using load tests.

It currently runs on a laptop: k3s on WSL2 with an NVIDIA RTX 3050 (6 GB). EKS is the next stage.

## How it fits together

```
curl / load test ──▶ Service ──▶ vLLM pod (Qwen2.5-1.5B) ──▶ GPU
                                    │
                                    │ /metrics, every 5s
                                    ▼
                               Prometheus ──▶ Grafana
```

## What's here

| Path | Purpose |
|---|---|
| `llm-inference-gitops/apps/vllm/vllm.yaml` | vLLM Deployment and Service |
| `llm-inference-gitops/apps/vllm/vllm-monitor.yaml` | Tells Prometheus to collect vLLM's metrics |
| `grafana/dashboard.json` | Requests waiting, requests running, KV cache usage |
| `scripts/load-test.sh` | Sends many requests at once and times them |

## Load test: finding the bottleneck

32 requests sent at the same time, each generating exactly 200 tokens.

| | `max-num-seqs=16` | `max-num-seqs=32` |
|---|---|---|
| Peak requests waiting | 16 | 0 |
| Peak requests running | 16 | 32 |
| Peak KV cache usage | ~17% | ~33% |
| Fastest group | 11.4 s | 14.7 s |
| Slowest request | 21.7 s | 14.7 s |
| Throughput | ~295 tokens/s | ~435 tokens/s |

With 16 slots, half the requests queued while more than 80% of the KV cache was empty. The limit was a setting, not GPU memory. Raising it removed the queue, cut the slowest response by about a third and raised throughput by about 48% on the same GPU.

The trade-off is that the first 16 requests became slower (11.4 s to 14.7 s), because more requests share the GPU.

How these were measured: the times for 16 slots come from vLLM running in Docker, and the times for 32 slots from the same model and settings on k3s. Each column uses a repeat run, not the first run after a start. Peaks were sampled every 5 seconds, so the true peaks can be slightly higher.

## Run it

You need an NVIDIA GPU, Docker, the NVIDIA Container Toolkit, Helm and `socat`.

**1. Make the NVIDIA runtime Docker's default**

```bash
sudo nvidia-ctk runtime configure --runtime=docker --set-as-default
sudo systemctl restart docker
```

**2. Install k3s on top of Docker**

```bash
curl -sfL https://get.k3s.io | INSTALL_K3S_EXEC="--docker --disable=traefik --write-kubeconfig-mode=644" sh -
export KUBECONFIG=/etc/rancher/k3s/k3s.yaml
```

**3. Let Kubernetes see the GPU**

```bash
kubectl apply -f https://raw.githubusercontent.com/NVIDIA/k8s-device-plugin/v0.17.1/deployments/static/nvidia-device-plugin.yml
kubectl describe node | grep nvidia.com/gpu
```

**4. Install Prometheus and Grafana**

```bash
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts
helm repo update
helm install monitoring prometheus-community/kube-prometheus-stack \
  --namespace monitoring --create-namespace \
  --set alertmanager.enabled=false \
  --set nodeExporter.enabled=false \
  --set prometheus.prometheusSpec.serviceMonitorSelectorNilUsesHelmValues=false
```

**5. Deploy vLLM**

Change the `hostPath` in `llm-inference-gitops/apps/vllm/vllm.yaml` to a folder on your machine first and the `repoURL` in `argocd/vllm-app.yaml` to your fork.

```bash
kubectl apply -f k8s/
kubectl get pods -w
```

**6. Run the load test**

```bash
kubectl port-forward svc/vllm 8001:8000    # leave running
./scripts/load-test.sh 32                  # in another terminal
```

Import `grafana/dashboard.json` in Grafana under **Dashboards → New → Import**.

## Problems I hit

| Problem | Cause | Fix |
|---|---|---|
| Docker couldn't use the GPU | NVIDIA Container Toolkit missing | Installed and configured it |
| `port is already allocated` | Another container was using 8000 | Used 8001 on the host |
| Not enough RAM for Kubernetes and vLLM | WSL's default memory limit | Raised it in `.wslconfig` |
| `socat not found` on port-forward | k3s with Docker needs it on the host | Installed `socat` |
| Second replica stuck in `Pending` | One GPU, and GPUs aren't shared by default | Expected: needs another GPU node |

## What I learned

_To be written._

## Next

- [ ] Deploy from Git with ArgoCD
- [ ] Alerts and SLOs for queue length and time to first token
- [ ] Pin the vLLM image version instead of `latest`
- [ ] EKS with Terraform
- [ ] Autoscaling on queue length
- [ ] Cost per request
