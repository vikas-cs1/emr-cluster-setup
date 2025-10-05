# Production Environment Configuration

# Basic Configuration
project_name = "ambari-emr-infra"
environment  = "prod"
region       = "us-east-1"

# Network Configuration
vpc_cidr               = "10.0.0.0/16"
availability_zones     = ["us-east-1a", "us-east-1b", "us-east-1c"]
private_subnet_cidrs   = ["10.0.1.0/24", "10.0.2.0/24", "10.0.3.0/24"]
public_subnet_cidrs    = ["10.0.101.0/24", "10.0.102.0/24", "10.0.103.0/24"]

# EMR Configuration
emr_release_label = "emr-6.15.0"
emr_applications  = ["Hadoop", "Hive", "Spark", "Trino", "JupyterEnterpriseGateway", "Livy"]

# Instance Configuration
master_instance_type     = "m5.2xlarge"
core_instance_type       = "m5.xlarge"
core_instance_count      = 3
task_instance_type       = "m5.xlarge"
task_instance_count_min  = 0
task_instance_count_max  = 20

# Security
key_name = "your-production-key-pair"
allowed_cidr_blocks = [
  "10.0.0.0/8",    # Internal network
  "172.16.0.0/12", # VPN network
  # Add your office IP ranges here
]

# Operational Settings
enable_termination_protection = true
auto_termination_policy       = null  # Disabled for production

# Storage
s3_bucket_name = "ambari-im-emr-prod-ap-southeast-1"

# Security Settings
encryption_at_rest    = true
encryption_in_transit = true

# Snowflake Configuration
snowflake_config = {
  account   = "your-snowflake-account"
  database  = "PRODUCTION_DB"
  warehouse = "COMPUTE_WH"
  schema    = "PUBLIC"
}

# LDAP Configuration
ldap_config = {
  url                  = "ldaps://your-ldap-server:636"
  bind_dn             = "CN=TrinoService,OU=ServiceAccounts,DC=yourcompany,DC=com"
  user_base_dn        = "OU=Users,DC=yourcompany,DC=com"
  group_base_dn       = "OU=Groups,DC=yourcompany,DC=com"
  user_search_filter  = "(&(objectClass=person)(sAMAccountName=${USER}))"
  group_search_filter = "(&(objectClass=group)(member=${USER_DN}))"
}

# Tags
tags = {
  Environment    = "production"
  Owner         = "data-engineering"
  Project       = "ambari-emr-infra"
  CostCenter    = "engineering"
  Backup        = "required"
  Monitoring    = "enabled"
  Compliance    = "sox-gdpr"
}