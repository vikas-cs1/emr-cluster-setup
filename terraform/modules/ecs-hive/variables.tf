variable "name_prefix" {
  description = "Prefix for resource names"
  type        = string
}

variable "vpc_id" {
  description = "VPC ID where resources will be created"
  type        = string
}

variable "private_subnet_ids" {
  description = "Private subnet IDs for ECS and RDS"
  type        = list(string)
}

variable "emr_security_group_id" {
  description = "EMR security group ID for allowing access to Hive"
  type        = string
}

variable "s3_bucket_name" {
  description = "S3 bucket name for Hive warehouse"
  type        = string
}

variable "db_username" {
  description = "Database username for Hive metastore"
  type        = string
  default     = "hiveuser"
}

variable "db_password" {
  description = "Database password for Hive metastore"
  type        = string
  sensitive   = true
}

variable "tags" {
  description = "Resource tags"
  type        = map(string)
  default     = {}
}