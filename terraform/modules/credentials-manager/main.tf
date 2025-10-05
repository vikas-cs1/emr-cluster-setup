# Credentials Management Module
# Securely manages credentials for Snowflake, Polaris, LDAP, and other external systems

# Snowflake credentials
resource "aws_secretsmanager_secret" "snowflake_credentials" {
  count = var.enable_snowflake ? 1 : 0

  name        = "${var.name_prefix}-snowflake-credentials"
  description = "Snowflake connection credentials for data migration"

  tags = var.tags
}

resource "aws_secretsmanager_secret_version" "snowflake_credentials" {
  count = var.enable_snowflake ? 1 : 0

  secret_id = aws_secretsmanager_secret.snowflake_credentials[0].id
  secret_string = jsonencode({
    username  = var.snowflake_username
    password  = var.snowflake_password
    account   = var.snowflake_account
    warehouse = var.snowflake_warehouse
    database  = var.snowflake_database
    schema    = var.snowflake_schema
    role      = var.snowflake_role
  })
}

# Polaris credentials
resource "aws_secretsmanager_secret" "polaris_credentials" {
  count = var.enable_polaris ? 1 : 0

  name        = "${var.name_prefix}-polaris-credentials"
  description = "Polaris catalog credentials"

  tags = var.tags
}

resource "aws_secretsmanager_secret_version" "polaris_credentials" {
  count = var.enable_polaris ? 1 : 0

  secret_id = aws_secretsmanager_secret.polaris_credentials[0].id
  secret_string = jsonencode({
    uri           = var.polaris_uri
    token_endpoint = var.polaris_token_endpoint
    client_id     = var.polaris_client_id
    client_secret = var.polaris_client_secret
    scope         = var.polaris_scope
  })
}

# LDAP credentials
resource "aws_secretsmanager_secret" "ldap_credentials" {
  count = var.enable_ldap ? 1 : 0

  name        = "${var.name_prefix}-ldap-credentials"
  description = "LDAP authentication credentials"

  tags = var.tags
}

resource "aws_secretsmanager_secret_version" "ldap_credentials" {
  count = var.enable_ldap ? 1 : 0

  secret_id = aws_secretsmanager_secret.ldap_credentials[0].id
  secret_string = jsonencode({
    bind_dn       = var.ldap_bind_dn
    bind_password = var.ldap_bind_password
    url           = var.ldap_url
    user_base_dn  = var.ldap_user_base_dn
    group_base_dn = var.ldap_group_base_dn
    user_search_filter  = var.ldap_user_search_filter
    group_search_filter = var.ldap_group_search_filter
  })
}

# Hive Metastore credentials
resource "aws_secretsmanager_secret" "hive_credentials" {
  count = var.enable_hive ? 1 : 0

  name        = "${var.name_prefix}-hive-credentials"
  description = "External Hive Metastore credentials"

  tags = var.tags
}

resource "aws_secretsmanager_secret_version" "hive_credentials" {
  count = var.enable_hive ? 1 : 0

  secret_id = aws_secretsmanager_secret.hive_credentials[0].id
  secret_string = jsonencode({
    db_username = var.hive_db_username
    db_password = var.hive_db_password
    metastore_uri = var.hive_metastore_uri
  })
}

# IAM policy for EMR to access secrets
resource "aws_iam_policy" "secrets_access" {
  name        = "${var.name_prefix}-secrets-access-policy"
  description = "Policy to allow EMR access to credential secrets"

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "secretsmanager:GetSecretValue",
          "secretsmanager:DescribeSecret"
        ]
        Resource = concat(
          var.enable_snowflake ? [aws_secretsmanager_secret.snowflake_credentials[0].arn] : [],
          var.enable_polaris ? [aws_secretsmanager_secret.polaris_credentials[0].arn] : [],
          var.enable_ldap ? [aws_secretsmanager_secret.ldap_credentials[0].arn] : [],
          var.enable_hive ? [aws_secretsmanager_secret.hive_credentials[0].arn] : []
        )
      },
      {
        Effect = "Allow"
        Action = [
          "kms:Decrypt"
        ]
        Resource = "*"
        Condition = {
          StringEquals = {
            "kms:ViaService" = "secretsmanager.${data.aws_region.current.name}.amazonaws.com"
          }
        }
      }
    ]
  })

  tags = var.tags
}

# Bootstrap script for credential setup
resource "aws_s3_object" "credentials_bootstrap" {
  bucket = var.s3_bucket_name
  key    = "bootstrap/setup-credentials.sh"
  content = templatefile("${path.module}/templates/setup-credentials.sh", {
    snowflake_secret_arn = var.enable_snowflake ? aws_secretsmanager_secret.snowflake_credentials[0].arn : ""
    polaris_secret_arn   = var.enable_polaris ? aws_secretsmanager_secret.polaris_credentials[0].arn : ""
    ldap_secret_arn      = var.enable_ldap ? aws_secretsmanager_secret.ldap_credentials[0].arn : ""
    hive_secret_arn      = var.enable_hive ? aws_secretsmanager_secret.hive_credentials[0].arn : ""
    enable_snowflake     = var.enable_snowflake
    enable_polaris       = var.enable_polaris
    enable_ldap          = var.enable_ldap
    enable_hive          = var.enable_hive
  })
  content_type = "text/plain"

  tags = var.tags
}

# Credential helper script
resource "aws_s3_object" "credential_helper" {
  bucket = var.s3_bucket_name
  key    = "scripts/credential-helper.py"
  source = "${path.module}/scripts/credential-helper.py"
  etag   = filemd5("${path.module}/scripts/credential-helper.py")

  tags = var.tags
}

data "aws_region" "current" {}