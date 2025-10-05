terraform {
  required_version = ">= 1.0"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.1"
    }
  }
}

provider "aws" {
  region = var.region

  default_tags {
    tags = merge({
      Project     = var.project_name
      Environment = var.environment
      ManagedBy   = "Terraform"
    }, var.tags)
  }
}

locals {
  name_prefix = "${var.project_name}-${var.environment}"
  common_tags = {
    Project     = var.project_name
    Environment = var.environment
    ManagedBy   = "Terraform"
  }
}

data "aws_caller_identity" "current" {}
data "aws_region" "current" {}

module "vpc" {
  source = "./modules/vpc"

  name_prefix            = local.name_prefix
  vpc_cidr              = var.vpc_cidr
  availability_zones    = var.availability_zones
  private_subnet_cidrs  = var.private_subnet_cidrs
  public_subnet_cidrs   = var.public_subnet_cidrs
  tags                  = local.common_tags
}

module "security" {
  source = "./modules/security"

  name_prefix         = local.name_prefix
  vpc_id             = module.vpc.vpc_id
  vpc_cidr           = var.vpc_cidr
  allowed_cidr_blocks = var.allowed_cidr_blocks
  tags               = local.common_tags
}

module "iam" {
  source = "./modules/iam"

  name_prefix    = local.name_prefix
  s3_bucket_name = var.s3_bucket_name
  tags           = local.common_tags
}

# S3 Bucket Module - References existing bucket created by setup script
module "s3" {
  source = "./modules/s3"

  name_prefix    = local.name_prefix
  s3_bucket_name = var.s3_bucket_name
  tags           = local.common_tags
}

# Feature Flags Module
module "feature_flags" {
  source = "./modules/feature-flags"

  environment_features = var.feature_flags
}

# Credentials Management Module
module "credentials" {
  source = "./modules/credentials-manager"
  depends_on = [module.s3]

  name_prefix    = local.name_prefix
  s3_bucket_name = var.s3_bucket_name

  # Enable credential management based on feature flags
  enable_snowflake = module.feature_flags.enable_snowflake_migration
  enable_polaris   = module.feature_flags.enable_polaris_catalog
  enable_ldap      = module.feature_flags.enable_ldap_auth
  enable_hive      = module.feature_flags.enable_hive_catalog

  # Snowflake credentials
  snowflake_username  = var.snowflake_username
  snowflake_password  = var.snowflake_password
  snowflake_account   = var.snowflake_config != null ? var.snowflake_config.account : ""
  snowflake_warehouse = var.snowflake_config != null ? var.snowflake_config.warehouse : ""
  snowflake_database  = var.snowflake_config != null ? var.snowflake_config.database : ""
  snowflake_schema    = var.snowflake_config != null ? var.snowflake_config.schema : "PUBLIC"

  # Polaris credentials
  polaris_uri            = var.polaris_uri
  polaris_token_endpoint = var.polaris_token_endpoint
  polaris_client_id      = var.polaris_client_id
  polaris_client_secret  = var.polaris_client_secret

  # LDAP credentials
  ldap_bind_dn       = var.ldap_config != null ? var.ldap_config.bind_dn : ""
  ldap_bind_password = var.ldap_bind_password
  ldap_url           = var.ldap_config != null ? var.ldap_config.url : ""
  ldap_user_base_dn  = var.ldap_config != null ? var.ldap_config.user_base_dn : ""
  ldap_group_base_dn = var.ldap_config != null ? var.ldap_config.group_base_dn : ""

  # Hive credentials
  hive_db_password   = var.hive_db_password
  hive_metastore_uri = module.feature_flags.enable_hive_catalog ? module.external_hive[0].hive_metastore_uri : ""

  tags = local.common_tags
}

# External Hive Metastore (ECS-based) - Conditional for progressive catalog support
module "external_hive" {
  source = "./modules/ecs-hive"
  count  = module.feature_flags.enable_hive_catalog ? 1 : 0

  name_prefix            = local.name_prefix
  vpc_id                = module.vpc.vpc_id
  private_subnet_ids    = module.vpc.private_subnet_ids
  emr_security_group_id = module.security.emr_master_security_group_id
  s3_bucket_name        = var.s3_bucket_name
  db_password           = var.hive_db_password

  tags = local.common_tags
}

# EMR Data Migration Cluster - Primary workload
module "emr_data_migration" {
  source = "./modules/emr-data-migration"
  depends_on = [
    module.s3,
    module.credentials,
    module.security,  # Ensure all security group rules are created first
    module.vpc        # Ensure VPC, subnets, NAT gateways, and route tables are ready
  ]

  name_prefix                   = local.name_prefix
  emr_release_label            = var.emr_release_label
  emr_applications             = var.emr_applications

  master_instance_type         = var.master_instance_type
  core_instance_type           = var.core_instance_type
  core_instance_count          = var.core_instance_count
  task_instance_type           = var.task_instance_type
  task_instance_count_min      = var.task_instance_count_min
  task_instance_count_max      = var.task_instance_count_max

  key_name                     = var.key_name
  subnet_id                    = module.vpc.private_subnet_ids[0]

  service_role_arn             = module.iam.emr_service_role_arn
  instance_profile_arn         = module.iam.emr_instance_profile_arn
  autoscaling_role_arn         = module.iam.emr_autoscaling_role_arn

  master_security_group_id     = module.security.emr_master_security_group_id
  slave_security_group_id      = module.security.emr_slave_security_group_id
  service_access_security_group_id = module.security.emr_service_access_security_group_id

  s3_bucket_name               = var.s3_bucket_name
  enable_termination_protection = var.enable_termination_protection
  auto_termination_policy      = var.auto_termination_policy

  encryption_at_rest           = var.encryption_at_rest
  encryption_in_transit        = var.encryption_in_transit

  # Data migration and catalog configurations
  snowflake_config             = var.snowflake_config
  enable_glue_catalog          = module.feature_flags.enable_glue_catalog
  enable_iceberg_support       = module.feature_flags.enable_iceberg_support
  enable_snowflake_migration   = module.feature_flags.enable_snowflake_migration
  enable_hive_catalog          = module.feature_flags.enable_hive_catalog
  enable_polaris_catalog       = module.feature_flags.enable_polaris_catalog

  # External Hive Metastore URI (when enabled)
  hive_metastore_uri           = module.feature_flags.enable_hive_catalog ? module.external_hive[0].hive_metastore_uri : null

  # Credential management integration
  credentials_bootstrap_script = module.credentials.credentials_bootstrap_script

  tags                         = local.common_tags
}

# ===========================================================================
# Bastion Host (Optional - for external access to EMR cluster)
# ===========================================================================

module "bastion" {
  source = "./modules/bastion"
  count  = var.enable_bastion ? 1 : 0

  name_prefix             = local.name_prefix
  vpc_id                  = module.vpc.vpc_id
  public_subnet_id        = module.vpc.public_subnet_ids[0]
  key_name                = var.key_name
  allowed_cidr_blocks     = var.allowed_cidr_blocks
  emr_master_private_dns  = module.emr_data_migration.emr_master_private_dns

  tags = local.common_tags

  depends_on = [
    module.emr_data_migration
  ]
}