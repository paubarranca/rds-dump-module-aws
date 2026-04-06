locals {
  full_name           = "rds-dump-${var.db.name}"
  job_vcpu            = 1
  job_memory          = 2048
  job_timeout_seconds = 7200
  job_retry_attempts  = 3
  dump_image          = "alpine:3"
  db_username         = "rds_dump_user"
  tags                = "${var.environment}, ${local.full_name}"


  # Install required packages based on RDS engine and dump execution
  dump_command_postgres = join(" && ", [
    "apk add --no-cache aws-cli python3 postgresql-client",
    "export SECRET=$(aws secretsmanager get-secret-value --secret-id ${aws_secretsmanager_secret.db.id} --region ${var.region} --query SecretString --output text)",
    "export PGUSER=$(echo $SECRET | python3 -c \"import sys,json; print(json.load(sys.stdin)['username'])\")",
    "export PGPASSWORD=$(echo $SECRET | python3 -c \"import sys,json; print(json.load(sys.stdin)['password'])\")",
    "pg_dump -h ${var.db.endpoint} -p ${var.db.port} -d ${var.db.name} | gzip | aws s3 cp - s3://${aws_s3_bucket.dumps.bucket}/${local.full_name}/$(date +%Y-%m)/$(date +%Y-%m-%dT%H).sql.gz --region ${var.region}"
  ])

  dump_command_mysql = join(" && ", [
    "apk add --no-cache aws-cli python3 mysql-client",
    "export SECRET=$(aws secretsmanager get-secret-value --secret-id ${aws_secretsmanager_secret.db.id} --region ${var.region} --query SecretString --output text)",
    "export DB_USER=$(echo $SECRET | python3 -c \"import sys,json; print(json.load(sys.stdin)['username'])\")",
    "export DB_PASS=$(echo $SECRET | python3 -c \"import sys,json; print(json.load(sys.stdin)['password'])\")",
    "mysqldump -h ${var.db.endpoint} -P ${var.db.port} -u $DB_USER -p$DB_PASS ${var.db.name} | gzip | aws s3 cp - s3://${aws_s3_bucket.dumps.bucket}/${local.full_name}/$(date +%Y-%m)/$(date +%Y-%m-%dT%H).sql.gz --region ${var.region}"
  ])

  dump_command = var.db.engine == "postgres" ? local.dump_command_postgres : local.dump_command_mysql
}

data "aws_caller_identity" "current" {}

data "aws_iam_policy_document" "ecs_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ecs-tasks.amazonaws.com"]
    }
  }
}

data "aws_iam_policy_document" "batch_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["batch.amazonaws.com"]
    }
  }
}

data "aws_iam_policy_document" "scheduler_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["scheduler.amazonaws.com"]
    }
  }
}

# Secrets Manager

resource "random_password" "db" {
  length           = 32
  special          = true
  override_special = "!#$%&*()-_=+[]{}<>?"
}

resource "aws_secretsmanager_secret" "db" {
  name                    = "${local.full_name}/db-credentials"
  recovery_window_in_days = 7
  tags                    = local.tags
}

resource "aws_secretsmanager_secret_version" "db" {
  secret_id = aws_secretsmanager_secret.db.id
  secret_string = jsonencode({
    username = local.db_username
    password = random_password.db.result
  })
}

# S3

resource "aws_s3_bucket" "dumps" {
  bucket        = "${local.full_name}-${data.aws_caller_identity.current.account_id}"
  force_destroy = false
  tags          = local.tags
}

resource "aws_s3_bucket_lifecycle_configuration" "dumps" {
  bucket = aws_s3_bucket.dumps.id
  rule {
    id     = "expire-dumps"
    status = "Enabled"
    filter { prefix = "" }
    expiration { days = var.s3_retention_days }
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "dumps" {
  bucket = aws_s3_bucket.dumps.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_public_access_block" "dumps" {
  bucket                  = aws_s3_bucket.dumps.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# IAM

resource "aws_iam_role" "execution" {
  name               = "${local.full_name}-execution"
  assume_role_policy = data.aws_iam_policy_document.ecs_assume.json
  tags               = local.tags
}

resource "aws_iam_role_policy_attachment" "execution" {
  role       = aws_iam_role.execution.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}

resource "aws_iam_role" "job" {
  name               = "${local.full_name}-job"
  assume_role_policy = data.aws_iam_policy_document.ecs_assume.json
  tags               = local.tags
}

resource "aws_iam_role_policy" "job" {
  name = "${local.full_name}-job-policy"
  role = aws_iam_role.job.id
  depends_on = [aws_secretsmanager_secret.db]
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["s3:PutObject"]
        Resource = "${aws_s3_bucket.dumps.arn}/*"
      },
      {
        Effect   = "Allow"
        Action   = ["secretsmanager:GetSecretValue"]
        Resource = aws_secretsmanager_secret.db.arn
      }
    ]
  })
}

resource "aws_iam_role" "batch_service" {
  name               = "${local.full_name}-batch-service"
  assume_role_policy = data.aws_iam_policy_document.batch_assume.json
  tags               = local.tags
}

resource "aws_iam_role_policy_attachment" "batch_service" {
  role       = aws_iam_role.batch_service.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSBatchServiceRole"
}

resource "aws_iam_role" "scheduler" {
  name               = "${local.full_name}-scheduler"
  assume_role_policy = data.aws_iam_policy_document.scheduler_assume.json
  tags               = local.tags
}

resource "aws_iam_role_policy" "scheduler" {
  name = "${local.full_name}-scheduler-policy"
  role = aws_iam_role.scheduler.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["batch:SubmitJob"]
      Resource = [
        aws_batch_job_definition.dump.arn,
        aws_batch_job_queue.dump.arn
      ]
    }]
  })
}

# Networking

resource "aws_security_group" "batch" {
  name        = "${local.full_name}-batch"
  description = "RDS dump Batch compute environment"
  vpc_id      = var.vpc_id
  tags        = local.tags

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

# CloudWatch

resource "aws_cloudwatch_log_group" "dump" {
  name              = "/aws/batch/${local.full_name}"
  retention_in_days = 14
  tags              = local.tags
}

# AWS Batch

resource "aws_batch_compute_environment" "dump" {
  compute_environment_name = local.full_name
  type                     = "MANAGED"
  service_role             = aws_iam_role.batch_service.arn
  state                    = "ENABLED"

  compute_resources {
    type               = "FARGATE_SPOT"
    max_vcpus          = 4
    subnets            = var.subnet_ids
    security_group_ids = [aws_security_group.batch.id]
  }

  tags = local.tags
}

resource "aws_batch_job_queue" "dump" {
  name     = local.full_name
  state    = "ENABLED"
  priority = 1

  compute_environment_order {
    order               = 1
    compute_environment = aws_batch_compute_environment.dump.arn
  }

  tags = local.tags
}

resource "aws_batch_job_definition" "dump" {
  name = local.full_name
  type = "container"

  depends_on = [aws_secretsmanager_secret_version.db]

  platform_capabilities = ["FARGATE"]

  container_properties = jsonencode({
    image            = local.dump_image
    command          = ["sh", "-c", local.dump_command]
    jobRoleArn       = aws_iam_role.job.arn
    executionRoleArn = aws_iam_role.execution.arn

    fargatePlatformConfiguration = {
      platformVersion = "LATEST"
    }

    resourceRequirements = [
      { type = "VCPU",   value = tostring(local.job_vcpu) },
      { type = "MEMORY", value = tostring(local.job_memory) }
    ]

    networkConfiguration = {
      assignPublicIp = "DISABLED"
    }

    logConfiguration = {
      logDriver = "awslogs"
      options = {
        "awslogs-group"         = aws_cloudwatch_log_group.dump.name
        "awslogs-region"        = var.region
        "awslogs-stream-prefix" = "batch"
      }
    }
  })

  retry_strategy {
    attempts = local.job_retry_attempts
  }

  timeout {
    attempt_duration_seconds = local.job_timeout_seconds
  }

  tags = local.tags
}

# EventBridge Scheduler

resource "aws_scheduler_schedule" "dump" {
  name       = local.full_name
  group_name = "default"

  flexible_time_window { mode = "OFF" }
  schedule_expression = var.schedule_expression

  target {
    arn      = "arn:aws:scheduler:::aws-sdk:batch:submitJob"
    role_arn = aws_iam_role.scheduler.arn

    input = jsonencode({
      JobName       = local.full_name
      JobDefinition = aws_batch_job_definition.dump.arn
      JobQueue      = aws_batch_job_queue.dump.arn
    })
  }
}
