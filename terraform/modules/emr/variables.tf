variable "name_prefix" {
  description = "Name prefix for resources"
  type        = string
}

variable "emr_release_label" {
  description = "EMR release label"
  type        = string
}

variable "emr_applications" {
  description = "EMR applications to install"
  type        = list(string)
}

variable "master_instance_type" {
  description = "Master node instance type"
  type        = string
}

variable "core_instance_type" {
  description = "Core node instance type"
  type        = string
}

variable "core_instance_count" {
  description = "Number of core instances"
  type        = number
}

variable "task_instance_type" {
  description = "Task node instance type"
  type        = string
}

variable "task_instance_count_min" {
  description = "Minimum number of task instances"
  type        = number
}

variable "task_instance_count_max" {
  description = "Maximum number of task instances"
  type        = number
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
  description = "Additional information for EMR cluster"
  type        = string
  default     = ""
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
  description = "S3 bucket name for EMR"
  type        = string
}

variable "enable_termination_protection" {
  description = "Enable termination protection"
  type        = bool
}

variable "auto_termination_policy" {
  description = "Auto termination policy in seconds"
  type        = number
}

variable "encryption_at_rest" {
  description = "Enable encryption at rest"
  type        = bool
}

variable "encryption_in_transit" {
  description = "Enable encryption in transit"
  type        = bool
}

variable "snowflake_config" {
  description = "Snowflake connection configuration"
  type = object({
    account   = string
    database  = string
    warehouse = string
    schema    = string
  })
  sensitive = true
}

variable "ldap_config" {
  description = "LDAP configuration for authentication"
  type = object({
    url              = string
    bind_dn          = string
    user_base_dn     = string
    group_base_dn    = string
    user_search_filter = string
    group_search_filter = string
  })
  sensitive = true
}

variable "tags" {
  description = "Resource tags"
  type        = map(string)
  default     = {}
}