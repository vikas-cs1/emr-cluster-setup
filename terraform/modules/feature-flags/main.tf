locals {
  feature_flags = merge(
    var.default_features,
    var.environment_features
  )
}

# Feature flag outputs for conditional resource creation
output "features" {
  value = local.feature_flags
  description = "Feature flags for conditional resource creation"
}

# Base features (always enabled for data migration use case)
output "enable_glue_catalog" {
  value = lookup(local.feature_flags, "glue_catalog", true)
}

output "enable_iceberg_support" {
  value = lookup(local.feature_flags, "iceberg_support", true)
}

output "enable_snowflake_migration" {
  value = lookup(local.feature_flags, "snowflake_migration", true)
}

# Progressive catalog features
output "enable_hive_catalog" {
  value = lookup(local.feature_flags, "hive_catalog", false)
}

output "enable_polaris_catalog" {
  value = lookup(local.feature_flags, "polaris_catalog", false)
}

# Authentication and authorization features
output "enable_ldap_auth" {
  value = lookup(local.feature_flags, "ldap_auth", false)
}

output "enable_ranger_auth" {
  value = lookup(local.feature_flags, "ranger_auth", false)
}

# Monitoring (always enabled)
output "enable_monitoring" {
  value = lookup(local.feature_flags, "monitoring", true)
}