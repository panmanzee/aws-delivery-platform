# ADR 0005: GitHub OIDC role instead of stored access keys

Status: accepted

## Context
`deploy.yml` needs AWS permissions to push an image. The usual shortcut is an IAM user with an access key stored in GitHub secrets. That key is long-lived: if it leaks, it works until someone notices and rotates it.

## Decision
GitHub signs a short-lived token for each workflow run. AWS trusts GitHub as an OIDC identity provider, and the token can assume one role (`infra/modules/github-oidc`). No secret is stored anywhere. The role ARN is not secret and is kept in a repository variable.

Trust policy (who may assume the role):
- `aud` equals `sts.amazonaws.com`.
- `sub` equals `repo:panmanzee/aws-delivery-platform:environment:prod`, matched with `StringEquals` (exact match, no wildcards).

Why `environment:prod` and not `ref:refs/heads/main`: `deploy.yml` runs with `environment: prod`. For such a job GitHub puts `environment:prod` in `sub` and no longer the branch. Allowing only the environment is the exact claim the job sends. The earlier version also allowed the `main` ref, which this workflow never uses.

Branch limit: the environment name alone does not restrict the branch. A workflow started from another branch also gets `environment:prod`. The branch limit is therefore set in GitHub: Settings > Environments > prod > "Deployment branches" = `main` only, plus a required reviewer. The trust policy cannot enforce it by itself.

Permissions (what the role may do): `ecr:GetAuthorizationToken` on `*` (this action does not support resource-level permissions) and the push actions only on the ARN of the `delivery-api` repository.

Plan role: `deploy.yml` also runs `terraform plan` for `infra/envs/aws`. The push role cannot read the account, so a second role (`adp-github-deploy-plan`, same trust, AWS managed `ReadOnlyAccess`) is used for the plan step, with `-lock=false` so it needs no write access to the lock table. The role is created by `infra/envs/aws` itself, so the very first plan has to be run by hand with your own credentials (REAL-AWS.md).

## Consequences
- Nothing to rotate or leak. Tokens last minutes.
- Safety depends on a GitHub setting that Terraform does not manage. This is written down in `docs/REAL-AWS.md` as a required step.
- A mistake in the `sub` string shows up as `Not authorized to perform sts:AssumeRoleWithWebIdentity`.
