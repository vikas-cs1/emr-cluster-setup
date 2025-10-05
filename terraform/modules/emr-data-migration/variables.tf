variable "name_prefix" {
  description = "Prefix for resource names"
  type        = string
}

variable "emr_release_label" {
  description = "EMR release label"
  type        = string
  default     = "emr-7.0.0"
}

variable "emr_applications" {
  description = "EMR applications to install"
  type        = list(string)
  default     = ["Spark", "Trino", "Hadoop"]
}

variable "master_instance_type" {
  description = "Master node instance type"
  type        = string
  default     = "m5.xlarge"
}

variable "core_instance_type" {
  description = "Core node instance type"
  type        = string
  default     = "m5.xlarge"
}

variable "core_instance_count" {
  description = "Number of core instances"
  type        = number
  default     = 2
}

variable "task_instance_type" {
  description = "Task node instance type"
  type        = string
  default     = "m5.xlarge"  # m5.large not available in ap-southeast-1
}

variable "task_instance_count_min" {
  description = "Minimum number of task instances"
  type        = number
  default     = 0
}

variable "task_instance_count_max" {
  description = "Maximum number of task instances"
  type        = number
  default     = 10
}

variable "key_name" {
  description = "EC2 Key Pair name"
  type        = string
}

variable "subnet_id" {
  description = "Subnet ID for EMR cluster"
  type        = string
}

variable "additional_info" {
  description = "Additional info for EMR cluster"
  type        = string
  default     = null
}

variable "service_role_arn" {
  description = "EMR service role ARN"
  type        = string
}

variable "instance_profile_arn" {
  description = "EMR instance profile ARN"
  type        = string
}

variable "autoscaling_role_arn" {
  description = "EMR autoscaling role ARN"
  type        = string
}

variable "master_security_group_id" {
  description = "Master security group ID"
  type        = string
}

variable "slave_security_group_id" {
  description = "Slave security group ID"
  type        = string
}

variable "service_access_security_group_id" {
  description = "Service access security group ID"
  type        = string
}

variable "s3_bucket_name" {
  description = "S3 bucket for EMR logs and configurations"
  type        = string
}

variable "enable_termination_protection" {
  description = "Enable termination protection"
  type        = bool
  default     = true
}

variable "auto_termination_policy" {
  description = "Auto termination policy in seconds"
  type        = number
  default     = null
}

variable "encryption_at_rest" {
  description = "Enable encryption at rest"
  type        = bool
  default     = true
}

variable "encryption_in_transit" {
  description = "Enable encryption in transit"
  type        = bool
  default     = true
}

variable "snowflake_config" {
  description = "Snowflake connection configuration"
  type = object({
    account   = string
    database  = string
    warehouse = string
    schema    = string
  })
  default = null
}

# Feature flags
variable "enable_glue_catalog" {
  description = "Enable AWS Glue catalog integration"
  type        = bool
  default     = true
}

variable "enable_iceberg_support" {
  description = "Enable Iceberg support"
  type        = bool
  default     = true
}

variable "enable_snowflake_migration" {
  description = "Enable Snowflake data migration support"
  type        = bool
  default     = true
}

variable "enable_hive_catalog" {
  description = "Enable external Hive catalog"
  type        = bool
  default     = false
}

variable "enable_polaris_catalog" {
  description = "Enable Polaris catalog"
  type        = bool
  default     = false
}

variable "hive_metastore_uri" {
  description = "Hive Metastore URI (when Hive catalog is enabled)"
  type        = string
  default     = null
}

variable "credentials_bootstrap_script" {
  description = "S3 path to credentials bootstrap script"
  type        = string
  default     = ""
}

variable "tags" {
  description = "Resource tags"
  type        = map(string)
  default     = {}
}