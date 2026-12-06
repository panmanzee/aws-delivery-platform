# ADR 0001: Practise on LocalStack, not on real AWS

Status: accepted

## Context
The project has no AWS account with credit. Real AWS bills by the hour (NAT gateway, ALB, EC2), and a forgotten resource costs money. The infrastructure code still has to be tested somewhere.

## Decision
Run Terraform against LocalStack Community 3.8 in CI and on a laptop. Write the real-AWS environment too (`infra/envs/aws`), but only validate it (`terraform validate`), never apply it. Be explicit about what each tool proves (README, section "Real vs emulated").

## Consequences
- Free, repeatable, and safe: no bill and no leaked credentials.
- LocalStack proves "the code is valid and applies". It does not prove "it works": security groups and IAM are not enforced, EC2 does not boot `user_data`, ECR and ALB need Pro, and `terraform plan` shows drift because `metadata_options` is not returned.
- Bugs that only appear on real AWS (no egress from a private subnet, missing registry login) cannot be found by the emulator. They were found by code review and are fixed in code, but stay unproven until a real demo is run (`docs/REAL-AWS.md`).
