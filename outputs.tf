output "vpc_id" {
  value = aws_vpc.main.id
}

output "dept_bucket" {
  value = aws_s3_bucket.dept.bucket
}

output "personal_bucket" {
  value = aws_s3_bucket.personal.bucket
}

output "student_role_arn" {
  value = aws_iam_role.student.arn
}

output "staff_role_arn" {
  value = aws_iam_role.staff.arn
}

output "private_instance_id" {
  value = aws_instance.private.id
}
