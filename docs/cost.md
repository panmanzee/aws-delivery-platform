# Cost note (real AWS, ap-southeast-1, on-demand, rough, prices as of 2026-12)

Nothing here runs on real AWS. Numbers are approximate list prices for planning a short demo. Check the AWS pricing calculator before use.

| Part | In code | Approx. cost if left running |
|---|---|---|
| VPC, subnets, IGW, route tables, SG | yes | free |
| NAT gateway | `enable_nat` (off; on in `infra/envs/aws` when `egress_mode = nat`) | 0.059 USD/h x 730 h, about 43 USD/month + 0.059 USD/GB processed. (In us-east-1 it is 0.045 USD/h, about 33 USD/month: the region changes the price.) |
| VPC interface endpoints (5) | `enable_endpoints` (off) | about 0.011 USD/h per endpoint per AZ, about 80 USD/month for 5 x 2 AZ. S3 gateway endpoint is free |
| 2x EC2 t3.micro | yes | ~0.013 USD/h each, about 19 USD/month for two |
| Public IPv4 (ALB, EIP) | ALB gated by `pro_services` | 0.005 USD/h per IP |
| ALB | gated | ~0.025 USD/h + LCU, about 18+ USD/month |
| ECR | gated | 0.10 USD/GB-month |
| S3 state + DynamoDB lock (on-demand) | yes | cents |
| CloudWatch logs | not yet | set retention, default never expires |

## Keeping it near zero
- Practise on LocalStack (this repo). Real AWS only for a short demo.
- Before any real run: AWS Budgets alarm at 1 USD, one region only.
- Keep NAT off until the demo. Private instances need some outbound path (see [ADR 0004](adr/0004-nat-vs-vpc-endpoints.md)): NAT for a one-day demo (about 1.4 USD per day), VPC endpoints only if the image is in ECR.
- `infra/envs/aws` creates a 5 USD monthly budget with email alerts at 50% (actual) and 100% (forecast).
- `terraform destroy` the same day. Delete, don't stop: stopped EC2 still bills EBS, idle EIPs bill.
- OIDC role instead of access keys, so there is no long-lived key to leak.
