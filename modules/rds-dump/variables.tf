variable "region" {
  description = "AWS region"
  type        = string
  validation {
    condition     = length(trimspace(var.region)) > 0
    error_message = "region must not be empty."
  }
}

variable "environment" {
  description = "Environment tags to apply to all resources"
  type        = string
  validation {
    condition     = length(trimspace(var.environment)) > 0
    error_message = "environment must not be empty."
  }
}

variable "vpc_id" {
  description = "VPC ID where the Batch job will run"
  type        = string
  validation {
    condition     = can(regex("^vpc-[a-z0-9]+$", var.vpc_id))
    error_message = "vpc_id must be a valid VPC ID (e.g. vpc-0abc1234)."
  }
}

variable "subnet_ids" {
  description = "Subnet IDs for the Batch compute environment (must have RDS access)"
  type        = list(string)
  validation {
    condition     = length(var.subnet_ids) > 0 && alltrue([for s in var.subnet_ids : can(regex("^subnet-[a-z0-9]+$", s))])
    error_message = "subnet_ids must be a non-empty list of valid subnet IDs (e.g. subnet-0abc1234)."
  }
}

variable "db" {
  description = "RDS connection details"
  type = object({
    endpoint = string
    name     = string
    port     = optional(number, 5432)
    engine   = optional(string, "postgres")
  })
  validation {
    condition     = length(trimspace(var.db.endpoint)) > 0
    error_message = "db.endpoint must not be empty."
  }
  validation {
    condition     = length(trimspace(var.db.name)) > 0
    error_message = "db.name must not be empty."
  }
  validation {
    condition     = var.db.port == floor(var.db.port) && var.db.port > 0 && var.db.port <= 65535
    error_message = "db.port must be a whole number between 1 and 65535."
  }
  validation {
    condition     = contains(["postgres", "mysql"], var.db.engine)
    error_message = "db.engine must be 'postgres' or 'mysql'."
  }
}

variable "schedule_expression" {
  description = "EventBridge cron execution time (DEFAULT: 0 2 * * ? *)"
  type        = string
  default     = "cron(0 2 * * ? *)"
  validation {
    condition     = can(regex("^(cron|rate)\\(.+\\)$", var.schedule_expression))
    error_message = "schedule_expression must be a valid EventBridge expression, e.g. cron(0 2 * * ? *) or rate(1 day)."
  }
}

variable "s3_retention_days" {
  description = "Days before dump objects expire in S3"
  type        = number
  default     = 90
  validation {
    condition     = var.s3_retention_days == floor(var.s3_retention_days) && var.s3_retention_days >= 1
    error_message = "s3_retention_days must be a whole number >= 1."
  }
}