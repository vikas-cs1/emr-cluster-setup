variable "project_name" {
  description = "Name of the project"
  type        = string
  default     = "ambari-emr-infra"
}

variable "environment" {
  description = "Environment (dev, staging, prod)"
  type        = string
}

variable "region" {
  description = "AWS region"
  type        = string
  default     = "us-east-1"
}

variable "availability_zones" {
  description = "Availability zones - single AZ for cost optimization"
  type        = list(string)
  default     = ["us-east-1a"]  # Single AZ deployment
}

variable "vpc_cidr" {
  description = "VPC CIDR block"
  type        = string
  default     = "10.0.0.0/16"
}

variable "private_subnet_cidrs" {
  description = "Private subnet CIDR blocks - single subnet"
  type        = list(string)
  default     = ["10.0.1.0/24"]  # Single subnet for single AZ
}

variable "public_subnet_cidrs" {
  description = "Public subnet CIDR blocks - single subnet"
  type        = list(string)
  default     = ["10.0.101.0/24"]  # Single subnet for single AZ
}

variable "emr_release_label" {
  description = "EMR release label (7.10.0 recommended for latest Spark 3.5.5, Trino 470, Iceberg 1.8.1)"
  type        = string
  default     = "emr-7.10.0"  # Latest EMR with Spark 3.5.5, Trino 470, Iceberg 1.8.1, S3A connector
}

variable "emr_applications" {
  description = "EMR applications for data migration and Iceberg maintenance"
  type        = list(string)
  default     = ["Spark", "Trino", "Hadoop", "Hive"]  # Trino works in EMR 7.x (don't use Presto)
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

variable "allowed_cidr_blocks" {
  description = "CIDR blocks allowed to access the cluster"
  type        = list(string)
  default     = []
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

variable "s3_bucket_name" {
  description = "S3 bucket for EMR logs and configurations"
  type        = string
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

variable "feature_flags" {
  description = "Feature flags for incremental catalog and authentication additions"
  type        = map(bool)
  default = {
    # Base features (always enabled)
    glue_catalog     = true   # Primary catalog - AWS Glue
    iceberg_support  = true   # Base Iceberg support
    snowflake_migration = true # Snowflake data migration

    # Progressive features
    hive_catalog     = false  # Add Hive Metastore catalog
    polaris_catalog  = false  # Add Polaris catalog
    ldap_auth        = false  # Add LDAP authentication
    ranger_auth      = false  # Add Apache Ranger authorization
  }
}

# Snowflake Credentials
variable "snowflake_username" {
  description = "Snowflake username for data migration"
  type        = string
  sensitive   = true
  default     = ""
}

variable "snowflake_password" {
  description = "Snowflake password for data migration"
  type        = string
  sensitive   = true
  default     = ""
}

# Polaris Credentials
variable "polaris_uri" {
  description = "Polaris catalog URI"
  type        = string
  default     = ""
}

variable "polaris_token_endpoint" {
  description = "Polaris OAuth2 token endpoint"
  type        = string
  default     = ""
}

variable "polaris_client_id" {
  description = "Polaris OAuth2 client ID"
  type        = string
  sensitive   = true
  default     = ""
}

variable "polaris_client_secret" {
  description = "Polaris OAuth2 client secret"
  type        = string
  sensitive   = true
  default     = ""
}

# LDAP Credentials
variable "ldap_bind_password" {
  description = "LDAP bind password for service account"
  type        = string
  sensitive   = true
  default     = ""
}

# Hive Credentials
variable "hive_db_password" {
  description = "Password for external Hive metastore database"
  type        = string
  sensitive   = true
  default     = ""
}

variable "tags" {
  description = "Resource tags"
  type        = map(string)
  default     = {}
}

variable "enable_bastion" {
  description = "Enable bastion host for external access to EMR cluster"
  type        = bool
  default     = false
}
