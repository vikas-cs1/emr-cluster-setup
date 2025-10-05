# Development Environment - Data Migration and Iceberg Maintenance

# Basic Configuration
project_name = "iceberg-data-migration"
environment  = "dev"
region       = "ap-southeast-1"

# Network Configuration - Multi-AZ for ELB and RDS requirements
vpc_cidr               = "10.1.0.0/16"
availability_zones     = ["ap-southeast-1a", "ap-southeast-1b"] # Two AZ deployment for ELB/RDS
private_subnet_cidrs   = ["10.1.1.0/24", "10.1.2.0/24"]       # Two private subnets
public_subnet_cidrs    = ["10.1.101.0/24", "10.1.102.0/24"]   # Two public subnets

# EMR Configuration for Data Migration
# Using emr-7.10.0 for:
# - Latest Spark 3.5.5 (improved performance and bug fixes)
# - Latest Trino 470 (better query performance)
# - Latest Iceberg 1.8.1 (critical for Iceberg maintenance operations)
# - S3A connector (replaces EMRFS, better S3 performance)
# - Hadoop 3.4.1 (latest stable version)
emr_release_label = "emr-7.10.0"                           # Latest EMR with Spark 3.5.5, Trino 470, Iceberg 1.8.1
emr_applications  = ["Spark", "Trino", "Hadoop", "Hive"]  # Core applications for data migration

# Instance Configuration optimized for data processing
master_instance_type     = "m5.xlarge"                     # Coordinator node
core_instance_type       = "m5.xlarge"                     # Data processing nodes
core_instance_count      = 2                               # Minimal for dev
task_instance_type       = "m5.xlarge"                     # Elastic scaling (m5.large not supported in ap-southeast-1)
task_instance_count_min  = 0                               # Scale to zero when idle
task_instance_count_max  = 8                               # Scale up for large migrations

# Security
key_name = "ambari-emr-dev-key"
allowed_cidr_blocks = [
  "0.0.0.0/0"  # More permissive for development
]

# Operational Settings
enable_termination_protection = false
auto_termination_policy       = 3600  # 1 hour auto-termination
enable_bastion                = true  # Enable bastion for external access to Trino UI

# Storage
s3_bucket_name = "ambari-im-emr-dev-ap-southeast-1"

# Security Settings (less strict for dev)
encryption_at_rest    = false
encryption_in_transit = false

# Snowflake Configuration
snowflake_config = {
  account   = "your-snowflake-account"
  database  = "DEV_DB"
  warehouse = "DEV_WH"
  schema    = "PUBLIC"
}

# LDAP Configuration
ldap_config = {
  url                  = "ldaps://your-ldap-server:636"
  bind_dn             = "CN=TrinoService,OU=ServiceAccounts,DC=yourcompany,DC=com"
  user_base_dn        = "OU=Users,DC=yourcompany,DC=com"
  group_base_dn       = "OU=Groups,DC=yourcompany,DC=com"
  user_search_filter  = "(&(objectClass=person)(sAMAccountName=$${USER}))"
  group_search_filter = "(&(objectClass=group)(member=$${USER_DN}))"
}

# Feature Flags - Data Migration Focus with Progressive Catalog Support
feature_flags = {
  # Base features (always enabled)
  glue_catalog         = true   # Primary catalog - AWS Glue
  iceberg_support      = true   # Base Iceberg support
  snowflake_migration  = true   # Snowflake data migration

  # Progressive features (enable incrementally)
  hive_catalog         = false  # Add external Hive Metastore later
  polaris_catalog      = false  # Add Polaris catalog later
  ldap_auth           = false   # Add LDAP authentication later
  ranger_auth         = false   # Add Apache Ranger later
}

# Hive Database Password (only needed when hive_catalog = true)
hive_db_password = "SecureDevPassword123!"

# Snowflake Credentials (required variables - empty for dev)
snowflake_username = ""
snowflake_password = ""

# Polaris Credentials (required variables - empty for dev)
polaris_uri = ""
polaris_token_endpoint = ""
polaris_client_id = ""
polaris_client_secret = ""

# LDAP Credentials (required variables - empty for dev)
ldap_bind_password = ""

# Tags
tags = {
  Environment    = "development"
  Owner         = "data-engineering"
  Project       = "ambari-emr-infra"
  CostCenter    = "engineering"
  Backup        = "not-required"
  Monitoring    = "basic"
}