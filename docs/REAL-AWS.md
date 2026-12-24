# How to run this on real AWS (done once: 2026-12-23, Bangkok)

This was run once on real AWS in `ap-southeast-7` (Bangkok) on 2026-12-23: 42 resources applied, both targets `healthy`, `/healthz` returned 200 through the ALB, then destroyed the same day (`docs/evidence/aws-*.txt`). Use it only with an AWS account where you accept a small bill. Prices quoted here are `ap-southeast-1` list prices (checked 2026-12); Bangkok prices were not checked, and the measured cost of the run was 0.19 USD month-to-date (see `docs/cost.md`). Check the AWS pricing calculator first. Decisions behind this page: `docs/adr/`.

## 0. Before anything else: protect the wallet

1. Sign in as the root user once, turn on MFA, and then stop using root.
2. In **Billing > Budgets**, create a monthly cost budget of 5 USD with alerts at 50% of actual spend and 100% of forecast. (`infra/envs/aws` also creates this budget; a second one made by hand protects you before the first `apply`.)
3. In **Billing > Billing preferences**, turn on free-tier usage alerts and PDF invoice email.
4. Create an IAM Identity Center user or an IAM user with MFA for daily use. Give it `AdministratorAccess` only for the demo day, then remove it.
5. Pick one region (the demo used `ap-southeast-7`, Bangkok; it is an opt-in region, enable it first) and use only that.

## 1. Bootstrap state (once)

The bootstrap creates the S3 bucket and the DynamoDB lock table. Bucket names are global, so change `adp-tfstate` to something unique.

```bash
export AWS_PROFILE=demo        # from "aws configure sso" or a short-lived key
aws sts get-caller-identity    # check you are in the right account
cd infra/bootstrap
terraform init
terraform apply -var state_bucket=<your-unique-name>
```

`infra/bootstrap/providers_localstack.tf` points at LocalStack. For AWS, move that file out of the folder, and make sure the folder still has a real `provider "aws"` block using `var.region` (the plain default provider needs a region: set `AWS_REGION` or add the block). Pass `-var region=ap-southeast-7`; the default in `main.tf` is still `ap-southeast-1`, so the bucket and table would otherwise land in the wrong region.

## 2. Use `infra/envs/aws`

The environment passes `terraform validate` (CI and `verify-all.sh`) and was applied once on real AWS (see above). It differs from `infra/envs/localstack` in these ways:

- Plain `provider "aws"`, no endpoints, and the AMI comes from the SSM public parameter for Amazon Linux 2023.
- ECR repository, ALB, and the budget alarm are always created (no `pro_services` switch).
- `egress_mode`: how private instances reach the internet. This is what lets the instances boot. Without any outbound path `dnf install docker` and `docker run` fail and the target never becomes healthy.
  - `nat` (default): one NAT gateway. About 0.059 USD/h, about 43 USD/month if left running, about 1.4 USD for one day. Reaches the public GHCR image.
  - `endpoints`: interface VPC endpoints for ECR, SSM and related services, plus a free S3 gateway endpoint. About 80 USD/month. Reaches AWS services only, so `image` must be an ECR image.
- `image` (required, no default so it cannot go stale): pass the current tag, e.g. `-var image=ghcr.io/panmanzee/aws-delivery-platform:sha-<7>` (works with `nat`). `egress_mode = endpoints` with a non-ECR image is rejected at plan time. If the image name is an ECR address, `user_data` runs `aws ecr get-login-password | docker login` before `docker run`, and the instance role may pull from that one repository.
- `certificate_arn` (optional): see "HTTPS" below.

```bash
cd infra/envs/aws
cp backend.hcl.example backend.hcl      # edit the bucket name
terraform init -backend-config=backend.hcl
terraform plan -var region=ap-southeast-7 -var budget_email=you@example.com -var image=<registry>/<name>:sha-<7> -var egress_mode=nat -out=tfplan
terraform apply tfplan
```

Read the plan before applying. The demo plan said `42 to add, 0 to change, 0 to destroy`.

## 3. Wire GitHub Actions to the role (OIDC)

1. `terraform output deploy_role_arn` shows the role ARN.
2. In the GitHub repo: **Settings > Secrets and variables > Actions > Variables**, add `AWS_ROLE_ARN` with that ARN. It is a variable, not a secret: an ARN is not sensitive.
3. Create the GitHub environment `prod`: **Settings > Environments > New environment**. Set **Deployment branches and tags** to `main` only, and add yourself as a required reviewer. This step is required for the safety claim below.
4. For the plan step add three more variables: `AWS_PLAN_ROLE_ARN` (`terraform output plan_role_arn`, a read-only role: AWS `ReadOnlyAccess`, same `environment:prod` trust), `TF_STATE_BUCKET` and `BUDGET_EMAIL`. Without them the plan step is skipped.
5. Run **Actions > deploy > Run workflow**. It assumes the push role through OIDC, logs in to ECR, builds and pushes `delivery-api:sha-<7>`, then runs `terraform plan` of `infra/envs/aws` with the read-only role (the push role cannot read the account).

What the trust policy allows (`infra/modules/github-oidc/main.tf`, [ADR 0005](adr/0005-oidc-instead-of-access-keys.md)): only a token whose `sub` is exactly `repo:panmanzee/aws-delivery-platform:environment:prod`, with audience `sts.amazonaws.com`. A job that declares `environment: prod` gets that `sub` instead of `ref:refs/heads/main`. The role is therefore **not** limited to `main` by AWS. The branch limit comes from the deployment-branch rule on the GitHub environment in step 3. Without that rule, a workflow run from any branch could use the role.

What the role may do: log in to ECR (`ecr:GetAuthorizationToken` on `*`, because that action has no resource-level form) and push to the one `delivery-api` repository.

If you see `Not authorized to perform sts:AssumeRoleWithWebIdentity`, the `sub` does not match. Check the repository name and the environment name.

## 4. Check it works

```bash
cd infra/envs/aws
TG=$(terraform output -raw target_group_arn)
ALB=$(terraform output -raw alb_dns)
aws ec2 describe-instances --filters Name=tag:Name,Values=adp-app-* --query 'Reservations[].Instances[].[InstanceId,State.Name,PrivateIpAddress]'
aws elbv2 describe-target-health --target-group-arn "$TG"
curl http://$ALB/healthz
```

Targets must be `healthy`. This can take 3 to 5 minutes after `apply` (install, pull, start). If they stay `unhealthy`, connect with SSM Session Manager (no SSH key and no open port 22 needed) and read `/var/log/cloud-init-output.log`. Take screenshots for the portfolio, then tear down.

## HTTPS (optional)

HTTP-only is acceptable for a short demo with no real data. For anything else, request an ACM certificate for a domain you own, then:

```bash
terraform apply -var budget_email=you@example.com -var certificate_arn=arn:aws:acm:<region>:<account>:certificate/<id>
```

The ALB then listens on 443, redirects port 80 to it, and its security group opens 443. See [ADR 0007](adr/0007-https-on-the-alb.md).

## 5. Teardown (the same day)

```bash
cd infra/envs/aws && terraform destroy -var region=ap-southeast-7 -var budget_email=you@example.com -var image=<registry>/<name>:sha-<7> -var egress_mode=nat
aws ecr describe-repositories            # must be empty or gone
aws ec2 describe-nat-gateways --filter Name=state,Values=available
aws ec2 describe-addresses               # release leftover Elastic IPs
aws ec2 describe-vpc-endpoints
aws elbv2 describe-load-balancers
```

Then empty and delete the state bucket and the lock table (`infra/bootstrap`: empty the bucket versions first, then `terraform destroy`). The ECR repository holds images, so `destroy` can refuse to delete it: delete the images first. Open **Billing > Cost Explorer** the next day and confirm the daily cost is 0.

What keeps billing if forgotten: NAT gateway, VPC interface endpoints, ALB, Elastic IPs that are not attached, EBS volumes of stopped instances, ECR storage, CloudWatch log groups without retention. Delete, do not stop.
