output "secrets_access_policy_arn" {
  description = "ARN of the IAM policy for accessing credential secrets"
  value       = aws_iam_policy.secrets_access.arn
}

output "snowflake_secret_arn" {
  description = "ARN of Snowflake credentials secret"
  value       = var.enable_snowflake ? aws_secretsmanager_secret.snowflake_credentials[0].arn : null
}

output "polaris_secret_arn" {
  description = "ARN of Polaris credentials secret"
  value       = var.enable_polaris ? aws_secretsmanager_secret.polaris_credentials[0].arn : null
}

output "ldap_secret_arn" {
  description = "ARN of LDAP credentials secret"
  value       = var.enable_ldap ? aws_secretsmanager_secret.ldap_credentials[0].arn : null
}

output "hive_secret_arn" {
  description = "ARN of Hive credentials secret"
  value       = var.enable_hive ? aws_secretsmanager_secret.hive_credentials[0].arn : null
}

output "credentials_bootstrap_script" {
  description = "S3 location of credentials bootstrap script"
  value       = "s3://${var.s3_bucket_name}/bootstrap/setup-credentials.sh"
}

output "credential_helper_script" {
  description = "S3 location of credential helper script"
  value       = "s3://${var.s3_bucket_name}/scripts/credential-helper.py"
}