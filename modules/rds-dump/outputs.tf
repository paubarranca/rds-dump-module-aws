output "db_secret_arn" {
  description = "Secrets Manager secret ARN for DB credentials"
  value       = aws_secretsmanager_secret.db.arn
}

output "db_user" {
  description = "RDS dump user"
  value       = local.db_username
  sensitive   = true
}

output "db_password" {
  description = "Generated password for the RDS dump user"
  value       = random_password.db.result
  sensitive   = true
}

output "s3_bucket_arn" {
  description = "S3 bucket where dumps are stored"
  value       = aws_s3_bucket.dumps.bucket
}

output "batch_job_queue_arn" {
  description = "Batch job queue ARN"
  value       = aws_batch_job_queue.dump.arn
}

output "batch_job_definition_arn" {
  description = "Batch job definition ARN"
  value       = aws_batch_job_definition.dump.arn
}

output "cloudwatch_log_group" {
  description = "CloudWatch log group for Batch job logs"
  value       = aws_cloudwatch_log_group.dump.name
}
