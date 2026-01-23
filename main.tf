terraform {
  required_version = ">= 1.5.0"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 5.0"
    }
  }
}

provider "aws" {
  region = var.aws_region
}

data "aws_caller_identity" "current" {}

# -----------------------------
# Networking: VPC + Subnets
# -----------------------------
resource "aws_vpc" "main" {
  cidr_block           = "10.0.0.0/16"
  enable_dns_hostnames = true
  enable_dns_support   = true

  tags = {
    Name = "unit13-vpc"
  }
}

resource "aws_internet_gateway" "igw" {
  vpc_id = aws_vpc.main.id
  tags   = { Name = "unit13-igw" }
}

resource "aws_subnet" "public" {
  vpc_id                  = aws_vpc.main.id
  cidr_block              = "10.0.1.0/24"
  map_public_ip_on_launch = true
  availability_zone       = var.az

  tags = { Name = "unit13-public-subnet" }
}

resource "aws_subnet" "private" {
  vpc_id                  = aws_vpc.main.id
  cidr_block              = "10.0.2.0/24"
  map_public_ip_on_launch = false
  availability_zone       = var.az

  tags = { Name = "unit13-private-subnet" }
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.main.id
  tags   = { Name = "unit13-rt-public" }
}

resource "aws_route" "public_default" {
  route_table_id         = aws_route_table.public.id
  destination_cidr_block = "0.0.0.0/0"
  gateway_id             = aws_internet_gateway.igw.id
}

resource "aws_route_table_association" "public_assoc" {
  subnet_id      = aws_subnet.public.id
  route_table_id = aws_route_table.public.id
}

# NAT for private egress
resource "aws_eip" "nat" {
  domain = "vpc"
  tags   = { Name = "unit13-nat-eip" }
}

resource "aws_nat_gateway" "nat" {
  allocation_id = aws_eip.nat.id
  subnet_id     = aws_subnet.public.id
  tags          = { Name = "unit13-nat" }

  depends_on = [aws_internet_gateway.igw]
}

resource "aws_route_table" "private" {
  vpc_id = aws_vpc.main.id
  tags   = { Name = "unit13-rt-private" }
}

resource "aws_route" "private_default" {
  route_table_id         = aws_route_table.private.id
  destination_cidr_block = "0.0.0.0/0"
  nat_gateway_id         = aws_nat_gateway.nat.id
}

resource "aws_route_table_association" "private_assoc" {
  subnet_id      = aws_subnet.private.id
  route_table_id = aws_route_table.private.id
}

# -----------------------------
# VPC Endpoints (S3 + SSM)
# -----------------------------
# Gateway endpoint for S3 (keeps S3 off NAT)
resource "aws_vpc_endpoint" "s3" {
  vpc_id            = aws_vpc.main.id
  service_name      = "com.amazonaws.${var.aws_region}.s3"
  vpc_endpoint_type = "Gateway"
  route_table_ids   = [aws_route_table.private.id]

  tags = { Name = "unit13-vpce-s3" }
}

# Security group for interface endpoints
resource "aws_security_group" "vpce_sg" {
  name        = "unit13-vpce-sg"
  description = "Allow HTTPS from VPC to Interface Endpoints"
  vpc_id      = aws_vpc.main.id

  ingress {
    description = "HTTPS from VPC"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = [aws_vpc.main.cidr_block]
  }

  egress {
    description = "All egress"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = { Name = "unit13-vpce-sg" }
}

# Interface endpoints for SSM (no SSH/RDP needed)
locals {
  ssm_endpoints = [
    "com.amazonaws.${var.aws_region}.ssm",
    "com.amazonaws.${var.aws_region}.ec2messages",
    "com.amazonaws.${var.aws_region}.ssmmessages"
  ]
}

resource "aws_vpc_endpoint" "ssm" {
  for_each            = toset(local.ssm_endpoints)
  vpc_id              = aws_vpc.main.id
  service_name        = each.value
  vpc_endpoint_type   = "Interface"
  subnet_ids          = [aws_subnet.private.id]
  security_group_ids  = [aws_security_group.vpce_sg.id]
  private_dns_enabled = true

  tags = { Name = "unit13-vpce-${replace(each.value, "com.amazonaws.${var.aws_region}.", "")}" }
}

# -----------------------------
# S3 Buckets (dept + personal)
# -----------------------------
resource "aws_s3_bucket" "dept" {
  bucket = "${var.name_prefix}-dept-materials-${data.aws_caller_identity.current.account_id}"
  tags   = { Name = "unit13-dept-materials" }
}

resource "aws_s3_bucket_public_access_block" "dept" {
  bucket                  = aws_s3_bucket.dept.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_versioning" "dept" {
  bucket = aws_s3_bucket.dept.id
  versioning_configuration { status = "Enabled" }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "dept" {
  bucket = aws_s3_bucket.dept.id
  rule {
    apply_server_side_encryption_by_default { sse_algorithm = "AES256" }
  }
}

resource "aws_s3_bucket" "personal" {
  bucket = "${var.name_prefix}-personal-${data.aws_caller_identity.current.account_id}"
  tags   = { Name = "unit13-personal" }
}

resource "aws_s3_bucket_public_access_block" "personal" {
  bucket                  = aws_s3_bucket.personal.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_versioning" "personal" {
  bucket = aws_s3_bucket.personal.id
  versioning_configuration { status = "Enabled" }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "personal" {
  bucket = aws_s3_bucket.personal.id
  rule {
    apply_server_side_encryption_by_default { sse_algorithm = "AES256" }
  }
}

# -----------------------------
# IAM Roles: Student + Staff (role-based proof)
# Uses aws:userid in prefix so each assumed-role session is scoped.
# -----------------------------
data "aws_iam_policy_document" "student_s3" {
  statement {
    sid       = "StudentReadDept"
    effect    = "Allow"
    actions   = ["s3:ListBucket"]
    resources = [aws_s3_bucket.dept.arn]
  }

  statement {
    sid       = "StudentGetDeptObjects"
    effect    = "Allow"
    actions   = ["s3:GetObject"]
    resources = ["${aws_s3_bucket.dept.arn}/*"]
  }

  # Personal bucket: allow list at bucket level, but restricted to prefix
  statement {
    sid       = "StudentListPersonalPrefix"
    effect    = "Allow"
    actions   = ["s3:ListBucket"]
    resources = [aws_s3_bucket.personal.arn]
    condition {
      test     = "StringLike"
      variable = "s3:prefix"
      values   = ["students/$${aws:userid}/*"]
    }
  }

  statement {
    sid       = "StudentRWPersonalPrefix"
    effect    = "Allow"
    actions   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
    resources = ["${aws_s3_bucket.personal.arn}/students/$${aws:userid}/*"]
  }
}

resource "aws_iam_role" "student" {
  name               = "${var.name_prefix}-student-role"
  assume_role_policy = data.aws_iam_policy_document.assume_role_any_principal.json
}

resource "aws_iam_role_policy" "student_s3" {
  name   = "${var.name_prefix}-student-s3"
  role   = aws_iam_role.student.id
  policy = data.aws_iam_policy_document.student_s3.json
}

data "aws_iam_policy_document" "staff_s3" {
  statement {
    sid       = "StaffListDept"
    effect    = "Allow"
    actions   = ["s3:ListBucket"]
    resources = [aws_s3_bucket.dept.arn]
  }

  statement {
    sid       = "StaffRWDeptObjects"
    effect    = "Allow"
    actions   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
    resources = ["${aws_s3_bucket.dept.arn}/*"]
  }

  statement {
    sid       = "StaffListPersonalPrefix"
    effect    = "Allow"
    actions   = ["s3:ListBucket"]
    resources = [aws_s3_bucket.personal.arn]
    condition {
      test     = "StringLike"
      variable = "s3:prefix"
      values   = ["staff/$${aws:userid}/*"]
    }
  }

  statement {
    sid       = "StaffRWPersonalPrefix"
    effect    = "Allow"
    actions   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
    resources = ["${aws_s3_bucket.personal.arn}/staff/$${aws:userid}/*"]
  }
}

resource "aws_iam_role" "staff" {
  name               = "${var.name_prefix}-staff-role"
  assume_role_policy = data.aws_iam_policy_document.assume_role_any_principal.json
}

resource "aws_iam_role_policy" "staff_s3" {
  name   = "${var.name_prefix}-staff-s3"
  role   = aws_iam_role.staff.id
  policy = data.aws_iam_policy_document.staff_s3.json
}

# Simplified trust policy so you can assume these roles from your own IAM user for the demo.
# In real design you’d use IAM Identity Center / SSO integration.
data "aws_iam_policy_document" "assume_role_any_principal" {
  statement {
    effect = "Allow"
    principals {
      type        = "AWS"
      identifiers = ["arn:aws:iam::${data.aws_caller_identity.current.account_id}:root"]
    }
    actions = ["sts:AssumeRole"]
  }
}

# -----------------------------
# Private EC2 instance managed via SSM (no inbound)
# -----------------------------
data "aws_ami" "al2023" {
  most_recent = true
  owners      = ["amazon"]
  filter {
    name   = "name"
    values = ["al2023-ami-*-x86_64"]
  }
}

resource "aws_security_group" "private_instance" {
  name        = "unit13-private-instance-sg"
  description = "No inbound, outbound allowed"
  vpc_id      = aws_vpc.main.id

  # No ingress rules = no inbound allowed

  egress {
    description = "All egress"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = { Name = "unit13-private-instance-sg" }
}

resource "aws_iam_role" "ec2_ssm_role" {
  name = "${var.name_prefix}-ec2-ssm-role"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "ec2.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy_attachment" "ssm_core" {
  role       = aws_iam_role.ec2_ssm_role.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "ec2_profile" {
  name = "${var.name_prefix}-ec2-profile"
  role = aws_iam_role.ec2_ssm_role.name
}

resource "aws_instance" "private" {
  ami                         = data.aws_ami.al2023.id
  instance_type               = "t3.micro"
  subnet_id                   = aws_subnet.private.id
  vpc_security_group_ids      = [aws_security_group.private_instance.id]
  associate_public_ip_address = false
  iam_instance_profile        = aws_iam_instance_profile.ec2_profile.name

  user_data = <<-EOF
              #!/bin/bash
              dnf update -y
              echo "Unit 13 private instance via SSM" > /etc/motd
              EOF

  tags = {
    Name = "unit13-private-ssm-instance"
  }
}

# -----------------------------
# CloudTrail (audit evidence)
# -----------------------------
resource "aws_s3_bucket" "cloudtrail" {
  bucket = "${var.name_prefix}-cloudtrail-${data.aws_caller_identity.current.account_id}"
  tags   = { Name = "unit13-cloudtrail-logs" }
}

resource "aws_s3_bucket_public_access_block" "cloudtrail" {
  bucket                  = aws_s3_bucket.cloudtrail.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "cloudtrail" {
  bucket = aws_s3_bucket.cloudtrail.id
  rule {
    apply_server_side_encryption_by_default { sse_algorithm = "AES256" }
  }
}

resource "aws_s3_bucket_policy" "cloudtrail" {
  bucket = aws_s3_bucket.cloudtrail.id
  policy = jsonencode({
    Version = "2012-10-17",
    Statement = [
      {
        Sid       = "AWSCloudTrailWrite",
        Effect    = "Allow",
        Principal = { Service = "cloudtrail.amazonaws.com" },
        Action    = "s3:PutObject",
        Resource  = "${aws_s3_bucket.cloudtrail.arn}/AWSLogs/${data.aws_caller_identity.current.account_id}/*",
        Condition = { StringEquals = { "s3:x-amz-acl" = "bucket-owner-full-control" } }
      },
      {
        Sid       = "AWSCloudTrailAclCheck",
        Effect    = "Allow",
        Principal = { Service = "cloudtrail.amazonaws.com" },
        Action    = "s3:GetBucketAcl",
        Resource  = aws_s3_bucket.cloudtrail.arn
      }
    ]
  })
}

resource "aws_cloudtrail" "main" {
  name                          = "${var.name_prefix}-trail"
  s3_bucket_name                = aws_s3_bucket.cloudtrail.id
  include_global_service_events = true
  is_multi_region_trail         = true
  enable_log_file_validation    = true
  depends_on                    = [aws_s3_bucket_policy.cloudtrail]
}
