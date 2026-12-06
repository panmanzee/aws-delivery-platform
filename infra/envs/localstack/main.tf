terraform {
  required_version = ">= 1.6"
  required_providers {
    aws = { source = "hashicorp/aws", version = "~> 5.80" }
  }
  backend "s3" {}
}

variable "region" { default = "ap-southeast-1" }
variable "pro_services" {
  description = "ECR/ELBv2 need LocalStack Pro or real AWS"
  type        = bool
  default     = false
}

variable "image" {
  description = "Image name written into user_data. LocalStack never runs it, so any valid name works; scripts/localstack-apply.sh passes the current commit's tag."
  type        = string
  default     = "ghcr.io/panmanzee/aws-delivery-platform:sha-local"
}

locals {
  # LocalStack Community has no ECR, so the ARN is built by hand (account 000000000000 is LocalStack's default)
  ecr_repository_arn = var.pro_services ? module.ecr[0].repository_arn : "arn:aws:ecr:${var.region}:000000000000:repository/delivery-api"
}

module "vpc" {
  source = "../../modules/vpc"
  name   = "adp"
  cidr   = "10.20.0.0/16"
  azs    = ["${var.region}a", "${var.region}b"]
  region = var.region
}

module "ecr" {
  count  = var.pro_services ? 1 : 0
  source = "../../modules/ecr"
  name   = "delivery-api"
}

#trivy:ignore:AVD-AWS-0131 -- LocalStack only: it cannot read back an encrypted root volume. envs/aws keeps the default (encrypted)
module "compute" {
  source             = "../../modules/compute"
  name               = "adp"
  region             = var.region
  vpc_id             = module.vpc.vpc_id
  vpc_cidr           = module.vpc.vpc_cidr
  public_subnet_ids  = module.vpc.public_subnet_ids
  private_subnet_ids = module.vpc.private_subnet_ids
  ami_id             = "ami-df5de72bdb3b"
  image              = var.image
  ecr_repository_arn = local.ecr_repository_arn
  # LocalStack 3.8 cannot read back the root volume once root_block_device is set ("collecting instance settings: couldn't find resource")
  encrypt_root_volume = false
  create_alb          = var.pro_services
}

module "github_oidc" {
  source             = "../../modules/github-oidc"
  repo               = "panmanzee/aws-delivery-platform"
  role_name          = "adp-github-deploy"
  ecr_repository_arn = local.ecr_repository_arn
}

output "vpc_id" { value = module.vpc.vpc_id }
output "public_subnets" { value = module.vpc.public_subnet_ids }
output "private_subnets" { value = module.vpc.private_subnet_ids }
output "instance_ids" { value = module.compute.instance_ids }
output "deploy_role_arn" { value = module.github_oidc.role_arn }
output "plan_role_arn" { value = module.github_oidc.plan_role_arn }
output "alb_dns" { value = module.compute.alb_dns }
output "target_group_arn" { value = module.compute.target_group_arn }
