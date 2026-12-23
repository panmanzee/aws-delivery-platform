# ADR 0004: Outbound access for private subnets: NAT gateway or VPC endpoints

Status: accepted

## Context
The EC2 instances sit in private subnets (no public IP, nothing from the internet can reach them). At boot, `user_data` must install Docker (package repository) and pull the image. Without any outbound path it fails silently, and the ALB target stays unhealthy. The original code had `enable_nat = false` and no endpoints, so it could never work on real AWS.

## Options and cost (ap-southeast-1 list prices, checked 2026-12; Bangkok `ap-southeast-7` not checked, verify before use)
| Option | Reaches | Cost |
|---|---|---|
| NAT gateway | whole internet (GHCR, package mirrors) | 0.059 USD/h x 730 h, about 43 USD/month, plus 0.059 USD per GB processed. One per AZ for full resilience. |
| Interface VPC endpoints (ecr.api, ecr.dkr, ssm, ssmmessages, ec2messages) | AWS services only | about 0.011 USD/h per endpoint per AZ: 5 endpoints x 2 AZ is about 80 USD/month. More than one NAT. |
| S3 gateway endpoint | S3 (ECR layers) | free |
| Public subnet + public IP | internet | no NAT cost, but the instance is exposed. Rejected. |

## Decision
- `infra/modules/vpc` has two switches: `enable_nat` and `enable_endpoints`. Both default to `false`, so LocalStack and any accidental apply cost nothing.
- `infra/envs/aws` has one variable `egress_mode`. Default `nat`: one NAT gateway, instances can pull the public GHCR image. `endpoints` creates the endpoints and only works with an image in ECR (GHCR is not an AWS service).
- For a one-day demo NAT is cheapest (about 1.4 USD per day). For a long-running production workload with only AWS traffic, endpoints are the usual choice because traffic stays inside AWS; with many instances, NAT data charges grow.
- The NAT gateway has `depends_on` the internet gateway (it needs it to exist first).
- The app security group only allows outbound 443 (registry, SSM, packages) and DNS to the VPC resolver.

## Consequences
- The real-AWS environment is coherent: egress exists and is documented.
- NAT is a single point of failure in this layout (one gateway in the first public subnet). Acceptable for a demo; production needs one per AZ.
- Teardown must check for NAT gateways and Elastic IPs (`docs/REAL-AWS.md`).
