#!/usr/bin/env bash
# LocalStack up -> bootstrap state -> apply -> verify
set -euo pipefail
cd "$(dirname "$0")/.."
EV=docs/evidence
mkdir -p "$EV"
command -v aws >/dev/null || { echo "aws cli not found (pip install -r requirements-verify.txt)" >&2; exit 1; }
export AWS_ACCESS_KEY_ID=test AWS_SECRET_ACCESS_KEY=test AWS_DEFAULT_REGION=ap-southeast-1
AWS="aws --endpoint-url http://localhost:4566"
# the image name is only data for user_data; use the current commit so no stale sha is hardcoded
sha=$(git rev-parse --short=7 HEAD 2>/dev/null || echo local)
export TF_VAR_image="ghcr.io/panmanzee/aws-delivery-platform:sha-$sha"

if [ -z "${CI:-}" ]; then
  docker rm -f adp-localstack >/dev/null 2>&1 || true
  docker run -d --name adp-localstack -p 4566:4566 localstack/localstack:3.8@sha256:b279c01f4cfb8f985a482e4014cabc1e2697b9d7a6c8c8db2e40f4d9f93687c7 >/dev/null
fi
healthy=0
for _ in $(seq 1 60); do
  if curl -sf http://localhost:4566/_localstack/health >/dev/null; then healthy=1; break; fi
  sleep 2
done
if [ "$healthy" != 1 ]; then
  echo "LocalStack did not become healthy within 120 s" >&2
  exit 1
fi
curl -s http://localhost:4566/_localstack/health | python3 -m json.tool > "$EV/localstack-health.json"

terraform -chdir=infra/bootstrap init -input=false -no-color > /dev/null
terraform -chdir=infra/bootstrap apply -auto-approve -input=false -no-color 2>&1 | tee "$EV/bootstrap-apply.txt"

terraform -chdir=infra/envs/localstack init -input=false -no-color -reconfigure -backend-config=backend.hcl 2>&1 | tee "$EV/init.txt"
terraform -chdir=infra/envs/localstack apply -auto-approve -input=false -no-color 2>&1 | tee "$EV/apply.txt"
# 0 = no drift, 2 = the documented drift (LocalStack does not store metadata_options). 1 = plan error, must fail.
rc=0
terraform -chdir=infra/envs/localstack plan -detailed-exitcode -input=false -no-color > "$EV/plan-after-apply.txt" 2>&1 || rc=$?
echo "plan exit code: $rc" | tee -a "$EV/plan-after-apply.txt"
case "$rc" in
  0|2) ;;
  *) echo "terraform plan failed (exit $rc)" >&2; cat "$EV/plan-after-apply.txt" >&2; exit 1 ;;
esac

# SC2016: the backticks in the JMESPath queries are literal, not command substitution
# shellcheck disable=SC2016
{
  echo "## vpcs"; $AWS ec2 describe-vpcs --filters Name=tag:Name,Values=adp --query 'Vpcs[].[VpcId,CidrBlock]' --output text
  echo "## subnets"; $AWS ec2 describe-subnets --query 'Subnets[?starts_with(CidrBlock, `10.20.`)].[SubnetId,CidrBlock,AvailabilityZone,MapPublicIpOnLaunch]' --output text | sort -k2
  echo "## igw"; $AWS ec2 describe-internet-gateways --query 'InternetGateways[].[InternetGatewayId,Attachments[0].VpcId]' --output text
  echo "## instances"; $AWS ec2 describe-instances --query 'Reservations[].Instances[].[InstanceId,SubnetId,State.Name,Tags[?Key==`Name`]|[0].Value]' --output text
  echo "## security groups"; $AWS ec2 describe-security-groups --filters Name=group-name,Values=adp-app,adp-alb --query 'SecurityGroups[].[GroupName,GroupId]' --output text
  echo "## iam roles"; $AWS iam list-roles --query 'Roles[?starts_with(RoleName, `adp`)].[RoleName,Arn]' --output text
  echo "## oidc providers"; $AWS iam list-open-id-connect-providers --output text
  echo "## state bucket"; $AWS s3 ls s3://adp-tfstate --recursive
  echo "## lock table"; $AWS dynamodb describe-table --table-name adp-tf-lock --query 'Table.[TableName,TableStatus,KeySchema[0].AttributeName]' --output text
} 2>&1 | tee "$EV/awslocal-verify.txt"
