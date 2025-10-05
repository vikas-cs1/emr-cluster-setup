variable "name_prefix" {
  description = "Prefix for resource names"
  type        = string
}

variable "s3_bucket_name" {
  description = "S3 bucket for scripts and configurations"
  type        = string
}

# Feature flags
variable "enable_snowflake" {
  description = "Enable Snowflake credential management"
  type        = bool
  default     = false
}

variable "enable_polaris" {
  description = "Enable Polaris credential management"
  type        = bool
  default     = false
}

variable "enable_ldap" {
  description = "Enable LDAP credential management"
  type        = bool
  default     = false
}

variable "enable_hive" {
  description = "Enable Hive credential management"
  type        = bool
  default     = false
}

# Snowflake credentials
variable "snowflake_username" {
  description = "Snowflake username"
  type        = string
  default     = ""
  sensitive   = true
}

variable "snowflake_password" {
  description = "Snowflake password"
  type        = string
  default     = ""
  sensitive   = true
}

variable "snowflake_account" {
  description = "Snowflake account identifier"
  type        = string
  default     = ""
}

variable "snowflake_warehouse" {
  description = "Snowflake warehouse name"
  type        = string
  default     = ""
}

variable "snowflake_database" {
  description = "Snowflake database name"
  type        = string
  default     = ""
}

variable "snowflake_schema" {
  description = "Snowflake schema name"
  type        = string
  default     = "PUBLIC"
}

variable "snowflake_role" {
  description = "Snowflake role name"
  type        = string
  default     = "PUBLIC"
}

# Polaris credentials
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
  default     = ""
  sensitive   = true
}

variable "polaris_client_secret" {
  description = "Polaris OAuth2 client secret"
  type        = string
  default     = ""
  sensitive   = true
}

variable "polaris_scope" {
  description = "Polaris OAuth2 scope"
  type        = string
  default     = "PRINCIPAL_ROLE:ALL"
}

# LDAP credentials
variable "ldap_bind_dn" {
  description = "LDAP bind DN for service account"
  type        = string
  default     = ""
  sensitive   = true
}

variable "ldap_bind_password" {
  description = "LDAP bind password"
  type        = string
  default     = ""
  sensitive   = true
}

variable "ldap_url" {
  description = "LDAP server URL"
  type        = string
  default     = ""
}

variable "ldap_user_base_dn" {
  description = "LDAP user base DN"
  type        = string
  default     = ""
}

variable "ldap_group_base_dn" {
  description = "LDAP group base DN"
  type        = string
  default     = ""
}

variable "ldap_user_search_filter" {
  description = "LDAP user search filter"
  type        = string
  default     = ""
}

variable "ldap_group_search_filter" {
  description = "LDAP group search filter"
  type        = string
  default     = ""
}

# Hive credentials
variable "hive_db_username" {
  description = "Hive Metastore database username"
  type        = string
  default     = "hiveuser"
  sensitive   = true
}

variable "hive_db_password" {
  description = "Hive Metastore database password"
  type        = string
  default     = ""
  sensitive   = true
}

variable "hive_metastore_uri" {
  description = "Hive Metastore URI"
  type        = string
  default     = ""
}

variable "tags" {
  description = "Resource tags"
  type        = map(string)
  default     = {}
}