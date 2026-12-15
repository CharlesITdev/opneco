# Kubernetes deployment

Target is the school `student-cluster` (k3s, exposed through Rancher at
`https://rancher.kube.sspu-opava.cz/k8s/clusters/c-m-7ms9l27s`). The image built
from `backend/Dockerfile` is a single artifact: it contains the compiled Vite
frontend in `backend/app/frontend`, so FastAPI serves both the API and the UI on
one port. There is no separate frontend deployment.

## Status: blocked on cluster RBAC

The kubeconfig token authenticates as `it2408@sspu-opava.cz`
(`u-ikfkuejxrk`) and it has **no role in the `helldivers` namespace**:

```
$ kubectl auth can-i create pods -n helldivers
no
```

Creating a namespace inside Rancher project `p-m45pz` does work and Rancher
binds the creator into it, so `opneco` came up with full RBAC — but the project's
shared quota leaves a second namespace with nothing:

```
$ kubectl run quota-probe --image=postgres:18 -n opneco-app --command -- sleep 60
Error from server (Forbidden): pods "quota-probe" is forbidden: exceeded quota:
default-pd6hf, requested: limits.cpu=4,pods=1, used: limits.cpu=0,pods=0,
limited: limits.cpu=2,pods=0
```

That is Rancher's project-level pool, not something the namespace annotation can
override — setting `pods: "100"` in `field.cattle.io/resourceQuota` left the
ResourceQuota at `pods: 0`. The pool is already entirely allocated to
`helldivers`, which carries the real limits:

```
field.cattle.io/resourceQuota: {"limit":{"pods":"10","services":"10","secrets":"20",
  "configMaps":"20","persistentVolumeClaims":"5","limitsCpu":"2","limitsMemory":"2Gi"}}
```

Neither `projectroletemplatebindings` nor `clusterroletemplatebindings` is served
by this API endpoint, so there is no self-service way to fix it. One of these has
to come from a Rancher admin:

1. **Bind a role in `helldivers` for `u-ikfkuejxrk`** — the clean fix, since that
   namespace already holds the quota:
   ```bash
   kubectl create rolebinding opneco-edit \
     --clusterrole edit --user=u-ikfkuejxrk --namespace=helldivers
   ```
   or in the Rancher UI: *Explorer → helldivers → RBAC → Role Bindings → Add*.
2. Or raise the quota of project `p-m45pz` so a second namespace gets a share.

Worth checking before asking: the token identifies as **`it2408`**, while the git
identity configured on this machine is `it2404@…`. If `helldivers` was
provisioned for the other school account, logging into Rancher with that one and
re-downloading the kubeconfig gives the role directly, with no admin needed.

## Live URLs once deployed

| | |
|---|---|
| App | https://opneco.kube.sspu-opava.cz |
| OpenAPI | https://opneco.kube.sspu-opava.cz/docs |
| Health check | https://opneco.kube.sspu-opava.cz/api/v1/utils/health-check/ |

`*.kube.sspu-opava.cz` is a wildcard DNS record pointing at the reverse proxy in
front of the cluster, so a new hostname needs no DNS change — other students'
apps are reachable the same way, e.g. `https://prijimaci-rizeni-2027.kube.sspu-opava.cz`
returns 200. The certificate is the self-signed one k3s Traefik generates by
default, so the browser will warn about it.

## Build and push

Images go to GitHub Container Registry, because the GitHub token has the
`write:packages` scope and the k3s nodes reach `ghcr.io` over the internet:

```bash
gh auth token | docker login ghcr.io -u CharlesITdev --password-stdin
REGISTRY=ghcr.io/charlesitdev ./k8s/build.sh
```

The tag is the short git SHA. The package is **private**, so the nodes need a pull
secret. Create it once in the target namespace:

```bash
kubectl create secret docker-registry ghcr-credentials \
  --docker-server=ghcr.io \
  --docker-username=CharlesITdev \
  --docker-password="$(gh auth token)" \
  -n helldivers
```

and uncomment `imagePullSecrets` in `backend.yaml`. Prefer a fine-grained token
restricted to that one package over the general `gh auth token`.

After a push, repoint both the app container and the migrations initContainer:

```bash
kubectl set image deployment/backend \
  backend=ghcr.io/charlesitdev/opneco-backend:<sha> \
  migrations=ghcr.io/charlesitdev/opneco-backend:<sha> -n helldivers
```

## Apply

```bash
cp k8s/secrets.example.yaml k8s/secrets.yaml   # fill in real values
kubectl apply -f k8s/secrets.yaml -n helldivers
kubectl apply -k k8s/
```

The `migrations` initContainer runs `scripts/prestart.sh` (Alembic upgrade plus
initial data) before the backend container starts, so the rollout cannot succeed
against an un-migrated database and the superuser is seeded on first start.

## Quota and sizing

The project pool is `limits.cpu: 2` and `limits.memory: 2Gi` for the whole
namespace, plus 10 pods, 10 services, 20 secrets, 20 configmaps and 5 PVCs. The
manifests fit inside it with room to spare:

| | requests | limits |
|---|---|---|
| `backend` pod | 100m / 256Mi | 1 CPU / 768Mi |
| `postgres` pod | 100m / 256Mi | 1 CPU / 1Gi |
| total | 200m / 512Mi | 2 CPU / 1792Mi |

Kubernetes counts a pod's limits as `max(sum(containers), max(initContainers))`,
so the `migrations` initContainer at 1 CPU / 512Mi does not push the backend pod
above its 1 CPU / 768Mi.

## Cluster-specific notes

- Only `workernew1-stud` is schedulable: `workernew2-stud` is cordoned
  (`SchedulingDisabled`) and `workernew3-stud` is `NotReady`. That node carries
  `node-role.kubernetes.io/control-plane:NoSchedule`, so every workload here
  needs the matching toleration. It is set in `backend.yaml` and `postgres.yaml`.
  Without it pods sit in `Pending` forever.
- Default StorageClass is `csi-rbd-sc` (Ceph RBD, `Delete` reclaim). Deleting the
  PVC destroys the data, so back it up before `kubectl delete -k k8s/`.
- The Postgres pod needs `fsGroup: 999`, otherwise the RBD volume mounts
  root-owned and `initdb` cannot write into `PGDATA`.
- `SMTP_HOST` is empty, so `Settings.emails_enabled` is false and the app skips
  sending mail. Put a real SMTP host in `configmap.yaml` to enable it.
- `FASTAPI_ENV=development` makes config validation warn instead of fail on weak
  secrets. Drop the key for a real deployment.
- `FRONTEND_HOST` in `configmap.yaml` must match the Ingress host, otherwise CORS
  and the links inside password-reset and welcome emails point at the wrong origin.

## Useful checks

```bash
kubectl get pods,svc,ingress,pvc -n helldivers
kubectl logs deploy/backend -n helldivers
kubectl logs deploy/backend -n helldivers -c migrations
kubectl exec -n helldivers sts/postgres -- psql -U postgres -d app -c '\dt'
```
