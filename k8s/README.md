# Kubernetes deployment

The stack is deployed into the existing `helldivers` namespace. The image built
from `backend/Dockerfile` is a single artifact: it contains the compiled Vite
frontend in `backend/app/frontend`, so FastAPI serves both the API and the UI on
one port. There is no separate frontend deployment.

## Prerequisites

1. A kubeconfig whose user has `edit` (or `admin`) on the `helldivers` namespace.
   Check it with:

   ```bash
   kubectl auth can-i create pods -n helldivers
   ```

   If that prints `no`, the token is only a namespace creator and nothing here
   can be applied. Ask for a role binding, e.g. from Rancher: *Explorer →
   helldivers → your user → Project Member*, or bind the role directly:

   ```bash
   kubectl create rolebinding opneco-edit \
     --clusterrole edit --user=u-ikfkuejxrk --namespace=helldivers
   ```

2. A registry the cluster nodes can pull from, and `docker login` to it.

## Build and push

```bash
export REGISTRY=ghcr.io/CharlesITdev        # any registry reachable by the nodes
./k8s/build.sh
```

`build.sh` tags the image as `${REGISTRY}/opneco-backend:<git-sha>` and prints the
exact `kubectl set image` command to run afterwards.

## Apply

```bash
kubectl apply -k k8s/
```

The migration Job runs `scripts/prestart.sh` (Alembic upgrade plus initial data)
before the backend rolls out, so the first start creates the superuser.

## Secrets

`secrets.example.yaml` is a template and is ignored by Git. Copy it, fill in real
values, and apply it directly (not through the kustomization):

```bash
cp k8s/secrets.example.yaml k8s/secrets.yaml
$EDITOR k8s/secrets.yaml
kubectl apply -f k8s/secrets.yaml
```

`DATABASE_URL` in the example already points at the `postgres` Service inside the
cluster. The `POSTGRES_PASSWORD` value must match the one in the Secret, since the
StatefulSet and the backend read the same key.

## Things that are specific to this cluster

- Only `workernew1-stud` is schedulable: `workernew2-stud` is cordoned and
  `workernew3-stud` is `NotReady`. That node carries the
  `node-role.kubernetes.io/control-plane:NoSchedule` taint, so every workload here
  needs the matching toleration. It is set in `backend.yaml` and `postgres.yaml`.
- The default StorageClass is `csi-rbd-sc` (Ceph RBD, `Delete` reclaim). PVCs that
  are deleted lose their data, so keep the `postgres-data` PVC out of
  `kustomization.yaml`'s prune path and back it up before `kubectl delete -k`.
- Ingress class is `traefik`, the k3s default. Replace the placeholder host in
  `ingress.yaml` with the hostname assigned to you.

## Notes

- `SMTP_HOST` is left empty, so `settings.emails_enabled` is false and the app
  skips sending mail. Add a real SMTP host to `configmap.yaml` to enable it.
- `FASTAPI_ENV=development` makes config validation warn instead of fail on weak
  secrets. Drop the key for a real deployment.
