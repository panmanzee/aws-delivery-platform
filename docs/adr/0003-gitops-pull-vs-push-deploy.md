# ADR 0003: GitOps pull (Argo CD) instead of CI pushing to the cluster

Status: accepted

## Context
After CI builds an image, something must roll it out. Option A (push): the CI job runs `kubectl apply` with cluster credentials. Option B (pull): a controller in the cluster watches Git and applies it.

## Decision
Option B. A CI `bump` job commits the new image tag into `k8s/base/kustomization.yaml`. Argo CD (`k8s/argocd/application.yaml`, `automated` with `prune` and `selfHeal`) syncs it.

## Consequences
- CI never holds cluster credentials. A leaked CI token cannot touch the cluster.
- Git is the audit trail and the rollback tool: `git revert` rolled back the drill release (`docs/postmortem-2026-12-05.md`).
- `selfHeal` undoes manual `kubectl` edits (drift).
- Argo CD polls Git every 3 minutes, so a release reaches the pods about 4 minutes after the push. A GitHub webhook would cut that; it is not set up.
- The bump commit is made with `GITHUB_TOKEN`, which does not trigger a new workflow run, so there is no loop. The side effect: CI does not run on the bump commit itself, which only changes a tag.
- The EC2 path has no pull-based tool here; it would be a redeploy of the previous image tag.
- The bump job writes the mutable-looking tag `sha-<7>`, not `tag@digest`. The tag is what Argo CD shows and what a person reads in `git log`; the CI job pushes each tag once and never reuses it. A digest pin would need the digest passed from the `image` job to `bump` and would hide the commit in the diff. This is accepted for a public demo image; for production use `newTag` plus `digest` in the kustomization.
- The `bump` job needs every other job to pass and runs in a `concurrency` group (`cancel-in-progress: false`), so two quick pushes bump one after the other. It rebases onto `main` before it edits the file.
- The bump commit is authored as the repository owner (`panmanzee`), not `github-actions[bot]`. All commits in this repository are under that one identity on purpose (owner's decision), so the history reads the same way for human and automated commits. The `deploy: image sha-<7>` message marks the automated ones.
- Trade-off: the `bump` job pushes straight to `main`, so `main` is not branch-protected (a required-PR rule would block the bot push).
