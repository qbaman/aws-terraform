# aws-terraform

Terraform configuration provisioning AWS infrastructure — a VPC with public and private subnets, an EC2 instance, an S3 bucket and CloudTrail logging.

## What it provisions

- VPC with public and private subnets
- Internet gateway and NAT gateway
- Route tables
- EC2 instance with an IAM role and instance profile
- S3 bucket with versioning, encryption and a public-access block
- VPC endpoint
- CloudTrail

## Usage

AWS credentials are required, so configure them before running Terraform:

```bash
terraform init
terraform plan
terraform apply
```
