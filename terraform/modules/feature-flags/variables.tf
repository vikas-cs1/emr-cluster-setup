variable "default_features" {
  description = "Default feature flags for data migration and Iceberg maintenance"
  type        = map(bool)
  default = {
    # Core infrastructure
    monitoring          = true
    encryption          = true
    s3_storage         = true

    # Base data migration features
    glue_catalog       = true   # AWS Glue as primary catalog
    iceberg_support    = true   # Apache Iceberg support
    snowflake_migration = true  # Snowflake data migration

    # Progressive catalog additions
    hive_catalog       = false  # External Hive Metastore
    polaris_catalog    = false  # Polaris catalog

    # Security and authentication
    ldap_auth          = false  # LDAP authentication
    ranger_auth        = false  # Apache Ranger authorization
  }
}

variable "environment_features" {
  description = "Environment-specific feature overrides"
  type        = map(bool)
  default     = {}
}