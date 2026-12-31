# Operations

Day-2 operational procedures for the `gerador` cluster. Unless noted otherwise, commands are run from the repository
root.

## Prerequisites / Tooling

Most operations in this repo assume:

- A working kubeconfig for the `gerador` cluster
- A working Talos config for the same cluster
- These CLIs installed locally:
  - `argocd`
  - `helm`
  - `jq`
  - `kubectl`
  - `kubens`
  - `stern`
  - `talosctl`
  - `kubeseal`
  - `yq`

## Kubernetes API access

Cluster administrators log in to the Kubernetes API server with Authentik OIDC. The Authentik side is described in
[`products/security/kubernetes-oidc/README.md`](../products/security/kubernetes-oidc/README.md).

### Client login

Install [kubelogin](https://github.com/int128/kubelogin) (`brew install kubelogin` or `kubectl krew install oidc-login`)
and add an OIDC user and context:

```shell
kubectl config set-credentials oidc \
  --exec-api-version=client.authentication.k8s.io/v1 \
  --exec-interactive-mode=IfAvailable \
  --exec-command=kubectl \
  --exec-arg=oidc-login --exec-arg=get-token \
  --exec-arg=--oidc-issuer-url=https://authentik.feddema.dev/application/o/kubernetes/ \
  --exec-arg=--oidc-client-id=kubernetes \
  --exec-arg=--oidc-extra-scope=email \
  --exec-arg=--oidc-extra-scope=profile \
  --exec-arg=--oidc-extra-scope=offline_access
kubectl config set-context gerador-oidc --cluster=gerador --user=oidc
kubectl --context gerador-oidc auth whoami
```

`auth whoami` shows `oidc:<hash>` with the group `oidc:kubernetes-admins`. kubelogin caches tokens in
`~/.kube/cache/oidc-login`; treat that directory as a credential.

### Break-glass admin access

OIDC login stops working when Authentik, its route, or DNS is unavailable. Talos can still issue a client-certificate
admin kubeconfig without Authentik or the Kubernetes API, because `talosctl` talks to the Talos API on the
control-plane nodes.

The normal names and addresses depend on the cluster itself: `gerador.feddema.dev` is published by in-cluster
external-dns, and the Talos endpoint `192.168.102.21` in `talosconfig` is a Cilium load balancer. Break-glass access
therefore uses the control-plane node IPs and the Kubernetes API VIP directly.

Keep these offline in a password manager, never in Git or the devcontainer:

- `talos/secrets.yaml`: the cluster CA and Talos secrets. It can recreate every other credential.
- `talos/talosconfig`: the Talos admin client configuration (`os:admin`).
- The control-plane node IPs. They are DHCP addresses, so keep their reservations in Unifi; the current addresses are
  listed under `loadBalancers.talos` in [`products/connectivity/devices/values.yaml`](../products/connectivity/devices/values.yaml)
  (`192.168.4.55`, `192.168.4.44`, `192.168.4.204`).
- The Kubernetes API VIP `192.168.4.9`, which Talos moves between healthy control-plane nodes.

#### Get an admin kubeconfig

Run this on a trusted workstation, not in the devcontainer:

```shell
cd talos
export TALOSCONFIG="$PWD/talosconfig"
CONTROL_PLANE_IPS="192.168.4.55 192.168.4.44 192.168.4.204"
talosctl --endpoints $CONTROL_PLANE_IPS --nodes 192.168.4.55 \
  kubeconfig --merge=false --force ~/.kube/gerador-admin
export KUBECONFIG=~/.kube/gerador-admin
kubectl auth whoami
```

If `gerador.feddema.dev` does not resolve, point the kubeconfig at the VIP. The API server certificate should include
the VIP and node IPs, so TLS verification keeps working:

```shell
kubectl config set-cluster gerador --server=https://192.168.4.9:6443
kubectl auth whoami
```

If the VIP is not answering because etcd has no quorum, use a control-plane node IP, for example
`https://192.168.4.55:6443`. Pick another node in `--nodes` if `192.168.4.55` is down.

#### Recreate the talosconfig

If `talosconfig` is lost or its client certificate has expired, regenerate it from `secrets.yaml`:

```shell
cd talos
talosctl gen config gerador https://gerador.feddema.dev:6443 \
  --with-secrets ./secrets.yaml \
  --output-types talosconfig \
  --output ./talosconfig \
  --force
talosctl --talosconfig ./talosconfig config endpoint 192.168.4.55 192.168.4.44 192.168.4.204
talosctl --talosconfig ./talosconfig config node 192.168.4.55
```

Then continue with [Get an admin kubeconfig](#get-an-admin-kubeconfig).

#### After using break-glass access

- The admin kubeconfig is a client certificate in `system:masters`. It is valid for one year and cannot be revoked
  without rotating the Kubernetes CA, so delete it once Authentik works again.
- Fix the cause through Git and Argo CD like any other change; break-glass access is for investigation and unblocking,
  not for making changes directly in the cluster.

### Revoke an OIDC session

Authentik rotates refresh tokens and every new refresh token gets a fresh lifetime, so an actively used kubelogin
session keeps renewing without a new MFA prompt. The refresh token validity only limits how long an idle session
survives.

To end a session, revoke the user's `kubernetes` refresh tokens in Authentik (**Directory → Users → user → OAuth
Refresh Tokens**) and delete `~/.kube/cache/oidc-login` on the client. Already issued ID tokens stay valid until they
expire, at most the 10 minute access token validity. Removing a user from `kubernetes-admins` takes effect on their next
token.

### Rotate cluster CAs after a credential leak

Choose the scope based on what leaked:

| Leaked                                   | Action                                                      |
|------------------------------------------|-------------------------------------------------------------|
| Admin kubeconfig only                    | Rotate the Kubernetes API CA (`--talos=false`).             |
| `talosconfig` only                       | Rotate the Talos API CA (`--kubernetes=false`).             |
| `secrets.yaml`                           | Rotate both CAs, and treat every key in the bundle as known. |

`talosctl rotate-ca` runs in dry-run mode unless `--dry-run=false` is passed. Review the dry run first:

```shell
cd talos
talosctl --talosconfig ./talosconfig --endpoints 192.168.4.55 --nodes 192.168.4.55 rotate-ca \
  --control-plane-nodes 192.168.4.55,192.168.4.44,192.168.4.204 \
  --worker-nodes <worker IPs> \
  --output ./talosconfig.new
```

Run it again with `--dry-run=false`, then switch to `talosconfig.new`.

`rotate-ca` changes the live machine configs but not `secrets.yaml`. Before running `update-config.sh` again, regenerate
`secrets.yaml` from a current control-plane config so the scripts do not reapply the old CA:

```shell
cd talos
talosctl --talosconfig ./talosconfig --nodes 192.168.4.55 read /system/state/config.yaml > /tmp/cp.yaml
talosctl gen secrets --from-controlplane-config /tmp/cp.yaml -o ./secrets.yaml --force
rm /tmp/cp.yaml
```

Check it with `sh ./update-config.sh -n <control-plane node> -d true` and compare the rendered CA with the live config.
Then replace the offline copies of `secrets.yaml` and `talosconfig`.

`rotate-ca` only replaces the CAs. If `secrets.yaml` leaked, it also exposed the service account signing key, etcd
encryption secret, bootstrap token, and cluster secret. Rotating those needs a planned rebuild or a manual
per-secret rotation; treat it as a full incident.

## Create a Sealed Secret

This repo uses Sealed Secrets with controller name `sealed-secrets-controller` in namespace `sealed-secrets`.

Start with a normal Kubernetes `Secret` manifest:

```yaml
apiVersion: v1
kind: Secret
metadata:
  name: database-credentials
  namespace: default
type: Opaque
stringData:
  username: admin
  password: p4ssw0rd
```

Seal the manifest:

```shell
kubeseal --controller-namespace sealed-secrets -o yaml < secret.yaml > sealed-secret.yaml
```

To seal a single raw value:

```shell
echo -n '<VALUE>' | kubeseal --controller-namespace sealed-secrets --raw --namespace <NAMESPACE> --name <NAME>
```

## Restore the Sealed Secrets key in a new cluster

Only the controller key secret needs to be restored. In this repo that secret is named `sealed-secrets-key`.

Export the key from the source cluster:

```shell
kubectl get secret sealed-secrets-key -n sealed-secrets -o yaml \
  | yq 'del(.metadata.creationTimestamp, .metadata.resourceVersion, .metadata.uid, .metadata.managedFields)' \
  > sealed-secrets-key.yaml
```

Apply it to the new cluster and restart the controller:

```shell
kubectl apply -f sealed-secrets-key.yaml
kubectl rollout restart -n sealed-secrets deployment sealed-secrets-controller
rm sealed-secrets-key.yaml
```

## Remove old ReplicaSets

List ReplicaSets with `spec.replicas == 0` and delete them:

```shell
kubectl get replicaset -A -o jsonpath='{range .items[?(@.spec.replicas==0)]}{.metadata.namespace}{" "}{.metadata.name}{"\n"}{end}' \
  | while read -r namespace name; do
      [ -n "$namespace" ] && kubectl delete replicaset -n "$namespace" "$name"
    done
```

## Talos operations

The helper scripts in `talos/` use relative paths such as `./rendered/` and `./secrets.yaml`, so run them from inside the `talos/` directory.

The scripts also inspect live cluster state with `kubectl`, so they expect the node to exist in the cluster unless the command is specifically part of first-node bootstrap.

The Talos source configs use multi-document YAML. Cluster-wide node settings are in `cluster.yaml`, control-plane-only Kubernetes bootstrap settings are in `controlplane.yaml`, and each `nodes/<node>.yaml` holds that node's role, Kubernetes labels, unattended installer configuration, hostname, and network settings.

### Update Talos config for one node

```shell
cd talos
sh ./update-config.sh -n korris-0
```

Dry-run without applying:

```shell
cd talos
sh ./update-config.sh -n korris-0 -d true
```

This regenerates the local machine config and, unless `-d true` is set, applies it with `talosctl apply`.

Validate regenerated configurations before applying them:

```shell
for config in rendered/*.yaml; do
  talosctl validate --mode metal --config "$config"
done
```

### Update Talos config for all nodes

```shell
cd talos
sh ./update-all-config.sh -s 60
```

Dry-run all nodes:

```shell
cd talos
sh ./update-all-config.sh -d true -s 60
```

This walks every Kubernetes node returned by `kubectl get nodes`, regenerates its config, applies it, and waits `-s` seconds between nodes. The default wait is 60 seconds.

### Create a new Talos node config

For a permanent node definition, add `talos/nodes/<node>.yaml` with its role, labels, installer configuration, hostname, and network settings. The same file is used by both the initial creation and regular update workflows.

Then generate and optionally apply the initial config:

```shell
cd talos
sh ./create-node.sh -n new-node-0 -t worker -i 192.168.4.50
```

Dry-run without applying:

```shell
cd talos
sh ./create-node.sh -n new-node-0 -t worker -i 192.168.4.50 -d true
```

Supported node types are `worker` and `controlplane`.

`create-node.sh` generates the initial machine config and applies it with `talosctl apply-config --insecure` unless dry-run is enabled.

After the node has joined the cluster, run `update-config.sh -n <node>` to regenerate it with the fuller patch set used by the normal day-2 workflow.

### Upgrade Talos on a node

```shell
cd talos
sh ./update-talos.sh -n korris-0 -v 1.12.5
```

This resolves the node schematic and internal IP from the live cluster, then runs `talosctl upgrade --preserve --wait`.
