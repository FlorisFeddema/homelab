# Homelab

This repository manages `gerador`, a Talos-based Kubernetes homelab.

The cluster is deployed GitOps-style with Argo CD. The top-level chart in `chart/` renders Argo CD `Application` objects, and those applications point at the per-product Helm charts under `products/`. Today, `chart/values.yaml` defines 54 deployable products grouped into `core`, `connectivity`, `development`, `deviceOperators` (kebab-cased on disk as `products/device-operators/`), `home`, `iot`, `media`, `monitoring`, `security`, and `storage`.

Talos provides the node and cluster machine configuration, `templates/` holds shared Helm dependencies, and `unifi/` contains network-related configuration alongside the cluster manifests. Core platform components such as Cilium, CoreDNS, Argo CD, Sealed Secrets, and the rest of the workload stack are then reconciled from this repo by Argo CD.

## Overview

At a high level, this repo is split into three concerns:

- Talos machine configuration in `talos/`
- Argo CD app-of-apps generation in `chart/`
- Individual workload charts in `products/`

The repo is concrete and environment-specific on purpose. Cluster names, domains, node names, and operational commands here reflect the live homelab setup.

## How The Repo Is Organized

- `chart/`
  The top-level Helm chart. It renders one Argo CD `Application` per enabled product entry in `chart/values.yaml`.
- `chart/values.yaml`
  The source of truth for enabled products, target namespaces, sync behavior, and a few Argo CD sync options such as server-side apply and ignore-differences rules.
- `products/<group>/<product>/`
  The per-application Helm charts that Argo CD syncs into the cluster.
- `products/_base/`
  Scaffolding used when creating product charts.
- `templates/`
  Shared dependency charts, such as `templates/gatus-monitor/`.
- `talos/`
  Cluster-wide Talos config, node definitions, and helper scripts for node creation and upgrades.
- `talos/nodes/<node>.yaml`
  Per-node machine config, including role, labels, install disk, hostname, and network settings.
- `unifi/`
  Additional network-related configuration.

## Deployment Model

Argo CD bootstraps this repo by syncing the top-level `chart/` chart. That chart renders Argo CD `Application` resources from `chart/templates/product-applications.yaml`, and each enabled entry in `chart/values.yaml` maps to a workload chart under `products/<group>/<product>/`.

That means `chart/values.yaml` is the authoritative inventory of what this homelab deploys. A directory existing under `products/` does not automatically mean it is active; only products referenced in `chart/values.yaml` are part of the active app-of-apps model.

## Operations

Prerequisites, tooling, and operational procedures, including Kubernetes API access with break-glass admin
credentials, Sealed Secrets, and Talos node workflows, are in [`docs/operations.md`](docs/operations.md).

## Cluster / Hardware Snapshot

- Cluster name: `gerador`
- Control plane endpoint: `https://gerador.feddema.dev:6443`
- Talos node definitions live in `talos/nodes/`
- Current node inventory: 3 control-plane nodes and 6 workers
