# Immich

The Immich dependency is vendored from
[`k8s-at-our-homes/helm-charts`](https://github.com/k8s-at-our-homes/helm-charts/tree/main/charts/immich)
at chart version 12.5.2, with a local animal-ML sidecar option. Its pinned
`redis-ha` dependency is vendored alongside it.

## Animal recognition

Animal recognition is enabled as an optional sidecar in the machine-learning pod.
It uses the `ghcr.io/rtp4jc/animal-ml` image and does not require changing
Immich's machine-learning URL or other Immich settings.

The sidecar shares the pod with Immich's normal machine-learning container. The
normal container listens on the pod's internal port 3004, while the existing
machine-learning Service continues to send traffic to port 3003, now served by
the sidecar. The sidecar forwards human-face recognition and all other ML
requests to the normal container.

After enabling animal recognition, run **Administration → Job Queues → Face
Detection → Refresh** in Immich. Do not use Reset: it deletes all detected
faces. When disabling animal recognition, run Refresh again to remove animal
faces; human face data remains, but names assigned to animal clusters are not
preserved if the sidecar is later re-enabled.

The default image supports dogs and cats. Use
`immich.machineLearning.animals.image.tag` to pin a different release.
Sidecar-specific environment variables can be added using
`immich.machineLearning.animals.extraEnv`; supported settings include
`DOG_MIN_SCORE`, `DOG_MAX_DISTANCE`, `CAT_MIN_SCORE`, `CAT_MAX_DISTANCE`,
`IMMICH_MAX_DISTANCE`, `MODEL_TTL`, `UPSTREAM_TIMEOUT`, and
`UPSTREAM_PING_TIMEOUT`. The image's defaults are used unless overridden. Do
not set `KEEP_HUMAN_FACES=false`: a subsequent face-detection refresh would
remove human faces from Immich.
Changing a species' `*_MAX_DISTANCE` requires disabling animal recognition,
refreshing face detection, then re-enabling it and refreshing again to rebuild
embeddings.
