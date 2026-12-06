# ADR 0002: GHCR for the pipeline, ECR for real AWS

Status: accepted

## Context
CI builds one container image. Two places need to pull it: the kind cluster (Argo CD demo) and, on real AWS, EC2 instances.

## Decision
- CI pushes the image to GHCR (`ghcr.io/panmanzee/aws-delivery-platform:sha-<7>`). The repository is public, so the package is public and pulls need no login. It costs nothing and needs no AWS account.
- The real-AWS path uses ECR (`infra/modules/ecr`, immutable tags, scan on push). `deploy.yml` pushes there through OIDC with the same `sha-<7>` tag as GHCR. When the image name is an ECR address, the instance `user_data` runs `aws ecr get-login-password | docker login` before `docker run`. The instance role has an inline policy that allows pulling from that one repository (plus `ecr:GetAuthorizationToken`, which only works on `*`) instead of the account-wide `AmazonEC2ContainerRegistryReadOnly`. It is only created when the image is in ECR.
- An instance can also pull the public GHCR image, but that needs outbound internet (see ADR 0004).

## Consequences
- The GitOps demo works with no cloud account.
- Two registries mean two places to look. The tag scheme (`sha-<7>`) is the same, so the same commit is easy to find in both.
- ECR is the better choice inside AWS: pulls stay on the AWS network (VPC endpoints work), access is controlled by IAM, and there is no rate limit from an outside registry.
- A public image must never contain secrets. The image holds only the app and its dependencies.
