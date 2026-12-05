# How to run this on real AWS (not done yet)

Nothing here has been run on real AWS. Use this page only if you get credit or a free-tier account. Total cost of a one-day demo is a few USD if you follow the teardown at the end. Prices are list prices for `ap-southeast-1` and may have changed: check the AWS pricing calculator first.

## 0. Before anything else: protect the wallet

1. Sign in as the root user once, turn on MFA, and then stop using root.
2. In **Billing > Budgets**, create a monthly cost budget of 5 USD with alerts at 50% and 100% of actual spend and 100% of forecast. Send them to your email.
3. In **Billing > Billing preferences**, turn on free-tier usage alerts and PDF invoice email.
4. Create an IAM Identity Center user or an IAM user with MFA for daily use. Give it `AdministratorAccess` only for the demo day, then remove it.
5. Pick one region (`ap-southeast-1`) and use only that.

## 1. Bootstrap state (once)

The bootstrap creates the S3 bucket and the DynamoDB lock table. Bucket names are global, so change `adp-tfstate` to something unique.

```bash
export AWS_PROFILE=demo        # from "aws configure sso" or a short-lived key
aws sts get-caller-identity    # check you are in the right account
cd infra/bootstrap
terraform init
terraform apply -var state_bucket=<your-unique-name>
```

(`infra/bootstrap/providers_localstack.tf` points at LocalStack. For AWS, delete that file or move it to a `localstack` variant and let the default provider use your profile.)

## 2. Write `infra/envs/aws`

Copy `infra/envs/localstack` to `infra/envs/aws` and change:

1. Remove `providers_localstack.tf`. Add a plain `provider "aws" { region = "ap-southeast-1" }`.
2. Change `backend.hcl` to the real bucket and table, and drop `access_key`, `secret_key`, `skip_*` and `endpoints`.
3. Set `pro_services = true` so the ECR repo and the ALB are created.
4. Replace the fake `ami_id` with a real one: `aws ssm get-parameter --name /aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64 --query Parameter.Value --output text`.
5. Keep `enable_nat = false`. The instances then cannot pull from the internet. Either set `enable_nat = true` for the demo (about 0.059 USD per hour) or add VPC endpoints for ECR and S3.
6. The `github_oidc` module already targets `panmanzee/aws-delivery-platform`. Set the `image` of the `compute` module to a tag that exists in GHCR, for example `ghcr.io/panmanzee/aws-delivery-platform:sha-<7 chars>` (the current value `delivery-api:latest` does not exist).

```bash
cd infra/envs/aws
terraform init -backend-config=backend.hcl
terraform plan -out=tfplan
terraform apply tfplan
```

Read the plan before applying. Expect about 25 resources.

## 3. Wire GitHub Actions to the role (OIDC)

1. `terraform output` shows the deploy role ARN.
2. In the GitHub repo: **Settings > Secrets and variables > Actions > Variables**, add `AWS_ROLE_ARN` with that ARN. It is a variable, not a secret: an ARN is not sensitive.
3. Create a GitHub environment `prod` (the workflow uses it) and add yourself as a required reviewer.
4. Run **Actions > deploy > Run workflow**. It assumes the role through OIDC, logs in to ECR, builds and pushes `delivery-api:<sha>`.

The deploy job sets `environment: prod`. For a job with an environment, GitHub puts `environment:prod` in the token `sub` claim instead of `ref:refs/heads/main`, so the trust condition `repo:panmanzee/aws-delivery-platform:ref:refs/heads/main` in `infra/modules/github-oidc/main.tf` will not match. Either remove `environment: prod` from `deploy.yml` or change the condition to `repo:panmanzee/aws-delivery-platform:environment:prod`.

If you see `Not authorized to perform sts:AssumeRoleWithWebIdentity`, the trust policy `sub` condition does not match. Fix the module and apply again.

## 4. Check it works

```bash
aws ec2 describe-instances --filters Name=tag:Name,Values=adp-* --query 'Reservations[].Instances[].[InstanceId,State.Name,PrivateIpAddress]'
aws elbv2 describe-target-health --target-group-arn <arn from terraform output>
curl http://<alb-dns-name>/healthz
```

Targets must be `healthy`. Take screenshots for your portfolio now. Then tear down.

## 5. Teardown (the same day)

```bash
cd infra/envs/aws && terraform destroy
aws ecr describe-repositories            # must be empty or gone
aws ec2 describe-nat-gateways --filter Name=state,Values=available
aws ec2 describe-addresses               # release leftover Elastic IPs
aws elbv2 describe-load-balancers
```

Then empty and delete the state bucket and the lock table (`infra/bootstrap`: set `force_destroy` or empty the bucket versions first, then `terraform destroy`). Open **Billing > Cost Explorer** the next day and confirm the daily cost is 0.

What keeps billing if you forget it: NAT gateway, ALB, Elastic IPs that are not attached, EBS volumes of stopped instances, ECR storage, CloudWatch log groups without retention. Delete, do not stop.
