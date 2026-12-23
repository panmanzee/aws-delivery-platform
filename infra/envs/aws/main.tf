# Real AWS environment. Applied once on 2026-12-23 in ap-southeast-7 (Bangkok) and destroyed the same day; see docs/evidence/aws-*.txt.
# Read docs/REAL-AWS.md and docs/adr/0004-nat-vs-vpc-endpoints.md before using it.
terraform {
  required_version = ">= 1.6"
  required_providers {
    aws = { source = "hashicorp/aws", version = "~> 5.80" }
  }
  backend "s3" {}
}

variable "region" { default = "ap-southeast-7" }
variable "budget_email" {
  description = "Email for the monthly cost budget alerts"
  type        = string
}
variable "image" {
  description = "Container image, no default on purpose (a default would go stale). GHCR works only with egress_mode = nat; an ECR image works with both. Example: ghcr.io/panmanzee/aws-delivery-platform:sha-<7>"
  type        = string
  validation {
    condition     = can(regex("^[^/]+/[^:]+:[^:]+$", var.image)) && !endswith(var.image, ":latest")
    error_message = "image must be registry/name:tag and the tag must not be latest."
  }
}
variable "egress_mode" {
  description = "nat = NAT gateway (about 43 USD/month, reaches GHCR). endpoints = VPC endpoints (only AWS services, so the image must be in ECR)."
  type        = string
  default     = "nat"
  validation {
    condition     = contains(["nat", "endpoints"], var.egress_mode)
    error_message = "egress_mode must be nat or endpoints."
  }
}
variable "certificate_arn" {
  description = "ACM certificate for HTTPS on the ALB. Empty = HTTP only."
  type        = string
  default     = ""
}

# egress_mode = endpoints reaches AWS services only, so a GHCR image would never be pulled and the instances would boot without the app.
resource "terraform_data" "image_matches_egress" {
  lifecycle {
    precondition {
      condition     = var.egress_mode == "nat" || can(regex("\\.dkr\\.ecr\\.", split("/", var.image)[0]))
      error_message = "egress_mode = endpoints needs an ECR image (<account>.dkr.ecr.<region>.amazonaws.com/...). GHCR is only reachable with egress_mode = nat."
    }
  }
}

provider "aws" {
  region = var.region
}

data "aws_ssm_parameter" "al2023" {
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64"
}

module "vpc" {
  source           = "../../modules/vpc"
  name             = "adp"
  cidr             = "10.20.0.0/16"
  azs              = ["${var.region}a", "${var.region}b"]
  region           = var.region
  enable_nat       = var.egress_mode == "nat"
  enable_endpoints = var.egress_mode == "endpoints"
}

module "ecr" {
  source = "../../modules/ecr"
  name   = "delivery-api"
}

module "compute" {
  source             = "../../modules/compute"
  name               = "adp"
  region             = var.region
  vpc_id             = module.vpc.vpc_id
  vpc_cidr           = module.vpc.vpc_cidr
  public_subnet_ids  = module.vpc.public_subnet_ids
  private_subnet_ids = module.vpc.private_subnet_ids
  ami_id             = data.aws_ssm_parameter.al2023.value
  image              = var.image
  ecr_repository_arn = module.ecr.repository_arn
  certificate_arn    = var.certificate_arn
}

module "github_oidc" {
  source             = "../../modules/github-oidc"
  repo               = "panmanzee/aws-delivery-platform"
  role_name          = "adp-github-deploy"
  ecr_repository_arn = module.ecr.repository_arn
}

resource "aws_budgets_budget" "monthly" {
  name         = "adp-monthly"
  budget_type  = "COST"
  limit_amount = "5"
  limit_unit   = "USD"
  time_unit    = "MONTHLY"
  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 50
    threshold_type             = "PERCENTAGE"
    notification_type          = "ACTUAL"
    subscriber_email_addresses = [var.budget_email]
  }
  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 100
    threshold_type             = "PERCENTAGE"
    notification_type          = "FORECASTED"
    subscriber_email_addresses = [var.budget_email]
  }
}

output "vpc_id" { value = module.vpc.vpc_id }
output "instance_ids" { value = module.compute.instance_ids }
output "alb_dns" { value = module.compute.alb_dns }
output "target_group_arn" { value = module.compute.target_group_arn }
output "ecr_repository_url" { value = module.ecr.repository_url }
output "deploy_role_arn" { value = module.github_oidc.role_arn }
output "plan_role_arn" { value = module.github_oidc.plan_role_arn }
