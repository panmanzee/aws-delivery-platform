# ADR 0001: Practise on LocalStack, prove on real AWS once

Status: accepted

## Context
The project has no AWS account with credit. Real AWS bills by the hour (NAT gateway, ALB, EC2), and a forgotten resource costs money. The infrastructure code still has to be tested somewhere.

## Decision
Run Terraform against LocalStack Community 3.8 in CI and on a laptop. Write the real-AWS environment too (`infra/envs/aws`), validate it in CI, and apply it on real AWS only as a short same-day demo with a budget alarm and a destroy at the end. Be explicit about what each tool proves (README, section "Real vs emulated").

## Consequences
- Free, repeatable, and safe: no bill and no leaked credentials.
- LocalStack proves "the code is valid and applies". It does not prove "it works": security groups and IAM are not enforced, EC2 does not boot `user_data`, ECR and ALB need Pro, and `terraform plan` shows drift because `metadata_options` is not returned.
- Bugs that only appear on real AWS (no egress from a private subnet, missing registry login) cannot be found by the emulator. They were found by code review and are fixed in code, but were then checked by the real demo on 2026-12-23 (Bangkok): both instances booted, pulled the GHCR image through the NAT gateway and became healthy (`docs/evidence/aws-apply-health.txt`).
