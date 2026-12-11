# EC2 per AZ + optional ALB
variable "name" { type = string }
variable "region" { type = string }
variable "vpc_id" { type = string }
variable "vpc_cidr" {
  description = "Used to allow DNS (port 53) to the VPC resolver"
  type        = string
}
variable "public_subnet_ids" { type = list(string) }
variable "private_subnet_ids" { type = list(string) }
variable "ami_id" { type = string }
variable "instance_type" {
  type    = string
  default = "t3.micro"
}
variable "image" {
  description = "Container image. If it lives in ECR, user_data logs in to ECR before docker run."
  type        = string
}
variable "ecr_repository_arn" {
  description = "ARN of the one ECR repository the instances may pull from (only used when the image is in ECR)"
  type        = string
}
variable "encrypt_root_volume" {
  description = "Encrypt the root EBS volume. Keep true on real AWS; LocalStack cannot look up the root volume when the block is set (apply fails), so envs/localstack turns it off."
  type        = bool
  default     = true
}
variable "create_alb" {
  type    = bool
  default = true
}
variable "certificate_arn" {
  description = "ACM certificate ARN. Empty = HTTP only (default). Set = HTTPS listener on 443 and port 80 redirects to it."
  type        = string
  default     = ""
}

locals {
  image_registry = split("/", var.image)[0]
  uses_ecr       = can(regex("\\.dkr\\.ecr\\.", local.image_registry))
  https          = var.create_alb && var.certificate_arn != ""
}

# --- security groups: rules are separate resources because the two groups refer to each other
resource "aws_security_group" "alb" {
  name        = "${var.name}-alb"
  description = "ALB: internet in, app out"
  vpc_id      = var.vpc_id
}

resource "aws_security_group" "app" {
  name        = "${var.name}-app"
  description = "App: ALB in, registry and DNS out"
  vpc_id      = var.vpc_id
}

resource "aws_security_group_rule" "alb_http_in" {
  type              = "ingress"
  security_group_id = aws_security_group.alb.id
  description       = "HTTP from the internet"
  from_port         = 80
  to_port           = 80
  protocol          = "tcp"
  cidr_blocks       = ["0.0.0.0/0"]
}

resource "aws_security_group_rule" "alb_https_in" {
  count             = local.https ? 1 : 0
  type              = "ingress"
  security_group_id = aws_security_group.alb.id
  description       = "HTTPS from the internet"
  from_port         = 443
  to_port           = 443
  protocol          = "tcp"
  cidr_blocks       = ["0.0.0.0/0"]
}

resource "aws_security_group_rule" "alb_to_app" {
  type                     = "egress"
  security_group_id        = aws_security_group.alb.id
  description              = "ALB to app on 8080 only"
  from_port                = 8080
  to_port                  = 8080
  protocol                 = "tcp"
  source_security_group_id = aws_security_group.app.id
}

resource "aws_security_group_rule" "app_from_alb" {
  type                     = "ingress"
  security_group_id        = aws_security_group.app.id
  description              = "app from alb only"
  from_port                = 8080
  to_port                  = 8080
  protocol                 = "tcp"
  source_security_group_id = aws_security_group.alb.id
}

#trivy:ignore:AVD-AWS-0104 -- port 443 only. Needed to reach the registry and package repos through the NAT gateway; with egress_mode = endpoints the VPC has no route to the internet anyway
resource "aws_security_group_rule" "app_https_out" {
  type              = "egress"
  security_group_id = aws_security_group.app.id
  description       = "HTTPS out: container registry, SSM, package repos"
  from_port         = 443
  to_port           = 443
  protocol          = "tcp"
  cidr_blocks       = ["0.0.0.0/0"]
}

resource "aws_security_group_rule" "app_dns_udp_out" {
  type              = "egress"
  security_group_id = aws_security_group.app.id
  description       = "DNS to the VPC resolver"
  from_port         = 53
  to_port           = 53
  protocol          = "udp"
  cidr_blocks       = [var.vpc_cidr]
}

resource "aws_security_group_rule" "app_dns_tcp_out" {
  type              = "egress"
  security_group_id = aws_security_group.app.id
  description       = "DNS over TCP to the VPC resolver"
  from_port         = 53
  to_port           = 53
  protocol          = "tcp"
  cidr_blocks       = [var.vpc_cidr]
}

resource "aws_iam_role" "app" {
  name = "${var.name}-ec2"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "ec2.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

# Pull access to the one repository, not the account-wide AmazonEC2ContainerRegistryReadOnly.
# Only created when the image really is in ECR.
resource "aws_iam_role_policy" "ecr_pull" {
  count = local.uses_ecr ? 1 : 0
  name  = "ecr-pull-one-repo"
  role  = aws_iam_role.app.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "LoginToken"
        Effect   = "Allow"
        Action   = ["ecr:GetAuthorizationToken"]
        Resource = "*" # this action does not support resource-level permissions
      },
      {
        Sid      = "PullFromOneRepository"
        Effect   = "Allow"
        Action   = ["ecr:BatchCheckLayerAvailability", "ecr:GetDownloadUrlForLayer", "ecr:BatchGetImage"]
        Resource = var.ecr_repository_arn
      }
    ]
  })
}

resource "aws_iam_role_policy_attachment" "ssm" {
  role       = aws_iam_role.app.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "app" {
  name = "${var.name}-ec2"
  role = aws_iam_role.app.name
}

resource "aws_instance" "app" {
  count                       = length(var.private_subnet_ids)
  ami                         = var.ami_id
  instance_type               = var.instance_type
  subnet_id                   = var.private_subnet_ids[count.index]
  vpc_security_group_ids      = [aws_security_group.app.id]
  iam_instance_profile        = aws_iam_instance_profile.app.name
  user_data_replace_on_change = true
  metadata_options { http_tokens = "required" }
  # dynamic: with encrypt_root_volume = false no root_block_device block is written at all (LocalStack fails on any such block)
  dynamic "root_block_device" {
    for_each = var.encrypt_root_volume ? [1] : []
    content {
      encrypted = true
    }
  }
  # Needs outbound HTTPS (NAT gateway or VPC endpoints) to install docker and pull the image.
  user_data = <<-EOT
    #!/bin/bash
    set -euo pipefail
    dnf install -y docker
    systemctl enable --now docker
    %{if local.uses_ecr~}
    aws ecr get-login-password --region ${var.region} | docker login --username AWS --password-stdin ${local.image_registry}
    %{endif~}
    docker run -d --restart always -p 8080:8080 ${var.image}
  EOT
  tags      = { Name = "${var.name}-app-${count.index}" }
}

#trivy:ignore:AVD-AWS-0053 -- internet-facing on purpose: this is the public entry point, the instances stay in private subnets
resource "aws_lb" "this" {
  count                      = var.create_alb ? 1 : 0
  name                       = "${var.name}-alb"
  load_balancer_type         = "application"
  drop_invalid_header_fields = true
  subnets                    = var.public_subnet_ids
  security_groups            = [aws_security_group.alb.id]
}

resource "aws_lb_target_group" "app" {
  count    = var.create_alb ? 1 : 0
  name     = "${var.name}-tg"
  port     = 8080
  protocol = "HTTP"
  vpc_id   = var.vpc_id
  health_check { path = "/healthz" }
}

resource "aws_lb_target_group_attachment" "app" {
  count            = var.create_alb ? length(aws_instance.app) : 0
  target_group_arn = aws_lb_target_group.app[0].arn
  target_id        = aws_instance.app[count.index].id
}

#trivy:ignore:AVD-AWS-0054 -- plain HTTP only while certificate_arn is empty; with a certificate this listener only redirects to 443 (ADR 0007)
resource "aws_lb_listener" "http" {
  count             = var.create_alb ? 1 : 0
  load_balancer_arn = aws_lb.this[0].arn
  port              = 80
  protocol          = "HTTP"
  default_action {
    type             = local.https ? "redirect" : "forward"
    target_group_arn = local.https ? null : aws_lb_target_group.app[0].arn
    dynamic "redirect" {
      for_each = local.https ? [1] : []
      content {
        port        = "443"
        protocol    = "HTTPS"
        status_code = "HTTP_301"
      }
    }
  }
}

resource "aws_lb_listener" "https" {
  count             = local.https ? 1 : 0
  load_balancer_arn = aws_lb.this[0].arn
  port              = 443
  protocol          = "HTTPS"
  ssl_policy        = "ELBSecurityPolicy-TLS13-1-2-2021-06"
  certificate_arn   = var.certificate_arn
  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.app[0].arn
  }
}

# /metrics is for the in-cluster Prometheus scrape only: the public ALB answers 404 instead of forwarding it.
resource "aws_lb_listener_rule" "block_metrics" {
  count        = var.create_alb ? 1 : 0
  listener_arn = local.https ? aws_lb_listener.https[0].arn : aws_lb_listener.http[0].arn
  priority     = 1
  action {
    type = "fixed-response"
    fixed_response {
      content_type = "text/plain"
      message_body = "Not Found"
      status_code  = "404"
    }
  }
  condition {
    path_pattern {
      values = ["/metrics"]
    }
  }
}

output "instance_ids" { value = aws_instance.app[*].id }
output "app_sg_id" { value = aws_security_group.app.id }
output "alb_dns" { value = var.create_alb ? aws_lb.this[0].dns_name : null }
output "target_group_arn" { value = var.create_alb ? aws_lb_target_group.app[0].arn : null }
