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

module "vpc" {
  source = "../../modules/vpc"
  name   = "adp"
  cidr   = "10.20.0.0/16"
  azs    = ["${var.region}a", "${var.region}b"]
}

module "ecr" {
  count  = var.pro_services ? 1 : 0
  source = "../../modules/ecr"
  name   = "delivery-api"
}

module "compute" {
  source             = "../../modules/compute"
  name               = "adp"
  vpc_id             = module.vpc.vpc_id
  public_subnet_ids  = module.vpc.public_subnet_ids
  private_subnet_ids = module.vpc.private_subnet_ids
  ami_id             = "ami-df5de72bdb3b"
  image              = "ghcr.io/panmanzee/aws-delivery-platform:sha-1c50a5b"
  create_alb         = var.pro_services
}

module "github_oidc" {
  source    = "../../modules/github-oidc"
  repo      = "panmanzee/aws-delivery-platform"
  role_name = "adp-github-deploy"
}

output "vpc_id" { value = module.vpc.vpc_id }
output "public_subnets" { value = module.vpc.public_subnet_ids }
output "private_subnets" { value = module.vpc.private_subnet_ids }
output "instance_ids" { value = module.compute.instance_ids }
output "deploy_role_arn" { value = module.github_oidc.role_arn }
