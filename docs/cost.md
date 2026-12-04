# Cost note (real AWS, ap-southeast-1, on-demand, rough)

Nothing here runs on real AWS. Numbers are approximate list prices for planning a short demo. Check the AWS pricing calculator before use.

| Part | In code | Approx. cost if left running |
|---|---|---|
| VPC, subnets, IGW, route tables, SG | yes | free |
| NAT gateway | `enable_nat` (off) | ~0.059 USD/h, about 43 USD/month + data |
| 2x EC2 t3.micro | yes | ~0.013 USD/h each, about 19 USD/month for two |
| Public IPv4 (ALB, EIP) | ALB gated by `pro_services` | 0.005 USD/h per IP |
| ALB | gated | ~0.025 USD/h + LCU, about 18+ USD/month |
| ECR | gated | 0.10 USD/GB-month |
| S3 state + DynamoDB lock (on-demand) | yes | cents |
| CloudWatch logs | not yet | set retention, default never expires |

## Keeping it near zero
- Practise on LocalStack (this repo). Real AWS only for a short demo.
- Before any real run: AWS Budgets alarm at 1 USD, one region only.
- Keep NAT off. Private instances can reach ECR/SSM through VPC endpoints instead (interface endpoints also cost ~0.01 USD/h each, so only for the demo).
- `terraform destroy` the same day. Delete, don't stop: stopped EC2 still bills EBS, idle EIPs bill.
- OIDC role instead of access keys, so there is no long-lived key to leak.
