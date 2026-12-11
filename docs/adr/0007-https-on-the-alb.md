# ADR 0007: HTTPS on the ALB is optional and off by default

Status: accepted

## Context
The ALB listens on port 80 only, so traffic between the internet and the load balancer is not encrypted. HTTPS needs an ACM certificate, and ACM validates a certificate for a domain name you own. This project has no domain and no AWS account.

## Decision
`infra/modules/compute` has a variable `certificate_arn` (default empty).
- Empty: HTTP listener on 80 forwards to the target group. Fine for a short demo with no real data.
- Set: HTTPS listener on 443 (policy `ELBSecurityPolicy-TLS13-1-2-2021-06`), port 80 redirects to it with a 301, and the ALB security group opens 443.

Traffic from the ALB to the instances stays HTTP on port 8080 inside the VPC. The ALB security group only allows egress to the app group on 8080.

## Consequences
- The code path for HTTPS exists and is validated, but never applied, because no certificate exists.
- Any real deployment with user data must set `certificate_arn` and own a domain.
- `/metrics` is not public: a listener rule on the forwarding listener answers it with a fixed 404, so only the in-cluster Prometheus scrape reaches it.
- End-to-end encryption to the instance (TLS on 8080) is not done; for most apps TLS ending at the ALB is accepted.
