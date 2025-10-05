# EMR Configuration Module for Data Migration and Iceberg Maintenance

# Upload main bootstrap script to S3
resource "aws_s3_object" "bootstrap_minimal_script" {
  bucket = var.s3_bucket_name
  key    = "scripts/bootstrap/bootstrap-minimal.sh"
  source = "${path.root}/../scripts/bootstrap/bootstrap-minimal.sh"
  etag   = filemd5("${path.root}/../scripts/bootstrap/bootstrap-minimal.sh")
  content_type = "text/plain"
}

# Bootstrap scripts for data migration setup
resource "aws_s3_object" "spark_iceberg_config" {
  bucket = var.s3_bucket_name
  key    = "bootstrap/spark-iceberg-config.sh"
  content = templatefile("${path.module}/templates/spark-iceberg-config.sh", {
    glue_catalog_enabled      = var.enable_glue_catalog
    snowflake_account        = var.snowflake_config != null ? var.snowflake_config.account : ""
    snowflake_warehouse      = var.snowflake_config != null ? var.snowflake_config.warehouse : ""
    iceberg_warehouse_location = "s3://${var.s3_bucket_name}/iceberg-warehouse/"
  })
  content_type = "text/plain"
}

resource "aws_s3_object" "trino_fix_script" {
  bucket = var.s3_bucket_name
  key    = "bootstrap/fix-trino-config.sh"
  source = "${path.module}/templates/fix-trino-config.sh"
  etag   = filemd5("${path.module}/templates/fix-trino-config.sh")
  content_type = "text/plain"
}

resource "aws_s3_object" "trino_catalog_config" {
  bucket = var.s3_bucket_name
  key    = "bootstrap/trino-catalog-config.sh"
  content = templatefile("${path.module}/templates/trino-catalog-config.sh", {
    glue_catalog_enabled    = var.enable_glue_catalog
    hive_catalog_enabled    = var.enable_hive_catalog
    polaris_catalog_enabled = var.enable_polaris_catalog
    snowflake_config        = var.snowflake_config
    hive_metastore_uri      = var.hive_metastore_uri
    AWS_DEFAULT_REGION      = data.aws_region.current.name
  })
  content_type = "text/plain"
}

resource "aws_s3_object" "iceberg_maintenance_scripts" {
  bucket = var.s3_bucket_name
  key    = "scripts/iceberg-maintenance-toolkit.py"
  source = "${path.module}/scripts/iceberg-maintenance-toolkit.py"
  etag   = filemd5("${path.module}/scripts/iceberg-maintenance-toolkit.py")
}

# EMR Configuration for data migration workloads
locals {
  emr_configurations = [
    # Spark Configuration for Iceberg
    {
      classification = "spark-defaults"
      properties = merge({
        "spark.sql.extensions" = "org.apache.iceberg.spark.extensions.IcebergSparkSessionExtensions"
        "spark.sql.catalog.spark_catalog" = "org.apache.iceberg.spark.SparkSessionCatalog"
        "spark.sql.catalog.spark_catalog.type" = var.enable_hive_catalog ? "hive" : "hadoop"
        "spark.serializer" = "org.apache.spark.serializer.KryoSerializer"
        "spark.sql.adaptive.enabled" = "true"
        "spark.sql.adaptive.coalescePartitions.enabled" = "true"
        "spark.dynamicAllocation.enabled" = "true"
        "spark.dynamicAllocation.minExecutors" = "2"
        "spark.dynamicAllocation.maxExecutors" = "20"
        "spark.executor.memory" = "4g"
        "spark.executor.cores" = "2"
        "spark.driver.memory" = "2g"
      }, var.enable_glue_catalog ? {
        # AWS Glue Catalog Configuration
        "spark.sql.catalog.glue" = "org.apache.iceberg.spark.SparkCatalog"
        "spark.sql.catalog.glue.catalog-impl" = "org.apache.iceberg.aws.glue.GlueCatalog"
        "spark.sql.catalog.glue.io-impl" = "org.apache.iceberg.aws.s3.S3FileIO"
        "spark.sql.catalog.glue.warehouse" = "s3://${var.s3_bucket_name}/iceberg-warehouse/"
      } : {}, var.enable_snowflake_migration ? {
        # Snowflake Configuration
        "spark.jars.packages" = "net.snowflake:snowflake-jdbc:3.14.3,net.snowflake:spark-snowflake_2.12:2.12.0-spark_3.4"
      } : {})
    },

    # Trino Configuration
    # NOTE: Detailed Trino configuration is in configs/trino/config/config.properties
    # This Terraform config is minimal - EMR bootstrap scripts will apply the full config
    {
      classification = "trino-config"
      properties = {
        "coordinator" = "true"
        "node-scheduler.include-coordinator" = "false"
        "http-server.http.port" = "8400"
        "http-server.https.port" = "8443"
        "http-server.https.enabled" = "true"
        "discovery.uri" = "https://localhost:8443"
        "query.max-memory" = "50GB"
        "query.max-memory-per-node" = "8GB"
        "query.max-total-memory-per-node" = "10GB"
        "memory.heap-headroom-per-node" = "2GB"
      }
    },

    # JVM Configuration for better Iceberg performance
    {
      classification = "spark-env"
      configurations = [
        {
          classification = "export"
          properties = {
            "SPARK_DAEMON_JAVA_OPTS" = "-Dcom.amazonaws.services.s3.enableV4=true"
          }
        }
      ]
    },

    # Hadoop Configuration for S3
    {
      classification = "core-site"
      properties = {
        "fs.s3a.fast.upload" = "true"
        "fs.s3a.fast.upload.buffer" = "bytebuffer"
        "fs.s3a.fast.upload.active.blocks" = "8"
        "fs.s3a.multipart.size" = "134217728"
        "fs.s3a.multipart.threshold" = "268435456"
        "fs.s3a.connection.maximum" = "200"
        "fs.s3a.threads.max" = "64"
      }
    }
  ]

  # Additional configurations based on enabled catalogs
  hive_configurations = var.enable_hive_catalog ? [
    {
      classification = "hive-site"
      properties = {
        "javax.jdo.option.ConnectionURL" = "jdbc:postgresql://${split(":", var.hive_metastore_uri)[1]}:5432/hivemetastore"
        "javax.jdo.option.ConnectionDriverName" = "org.postgresql.Driver"
        "hive.metastore.uris" = var.hive_metastore_uri
      }
    }
  ] : []

  # Final configurations combining base + conditional
  final_configurations = concat(local.emr_configurations, local.hive_configurations)
}

# Bootstrap actions for EMR
resource "aws_emr_cluster" "data_migration" {
  name          = "${var.name_prefix}-data-migration-cluster"
  release_label = var.emr_release_label
  applications  = var.emr_applications

  termination_protection            = var.enable_termination_protection
  keep_job_flow_alive_when_no_steps = true

  # Single AZ deployment
  ec2_attributes {
    key_name                          = var.key_name
    subnet_id                         = var.subnet_id
    instance_profile                  = var.instance_profile_arn
    emr_managed_master_security_group = var.master_security_group_id
    emr_managed_slave_security_group  = var.slave_security_group_id
    service_access_security_group     = var.service_access_security_group_id
  }

  # Master node - optimized for coordination
  master_instance_group {
    instance_type = var.master_instance_type
    instance_count = 1
  }

  # Core nodes - optimized for data processing
  core_instance_group {
    instance_type  = var.core_instance_type
    instance_count = var.core_instance_count

    ebs_config {
      size                 = 100
      type                 = "gp3"
      volumes_per_instance = 2
    }
  }


  configurations_json = jsonencode(local.final_configurations)

  service_role     = var.service_role_arn
  autoscaling_role = var.autoscaling_role_arn

  # Bootstrap actions for data migration setup
  bootstrap_action {
    path = var.credentials_bootstrap_script
    name = "Setup Credentials"
  }

  bootstrap_action {
    path = "s3://${var.s3_bucket_name}/bootstrap/spark-iceberg-config.sh"
    name = "Configure Spark for Iceberg"
  }

  bootstrap_action {
    path = "s3://${var.s3_bucket_name}/bootstrap/trino-catalog-config.sh"
    name = "Configure Trino Catalogs"
  }

  bootstrap_action {
    path = "s3://${var.s3_bucket_name}/bootstrap/fix-trino-config.sh"
    name = "Fix Trino Configuration"
  }

  # Auto-termination policy for cost optimization
  dynamic "auto_termination_policy" {
    for_each = var.auto_termination_policy != null ? [var.auto_termination_policy] : []
    content {
      idle_timeout = auto_termination_policy.value
    }
  }

  # Root volume size
  ebs_root_volume_size = 20

  log_uri = "s3://${var.s3_bucket_name}/emr-logs/"

  tags = var.tags

  depends_on = [
    aws_s3_object.bootstrap_minimal_script,
    aws_s3_object.spark_iceberg_config,
    aws_s3_object.trino_catalog_config,
    aws_s3_object.trino_fix_script,
    aws_s3_object.iceberg_maintenance_scripts
  ]

  # Note: Security group dependencies are implicit through security_group_id variables
  # The security module must complete before EMR can reference the security group IDs
  lifecycle {
    create_before_destroy = true
  }
}

# Task Instance Group for auto-scaling workloads
resource "aws_emr_instance_group" "task" {
  count          = var.task_instance_count_max > 0 ? 1 : 0
  cluster_id     = aws_emr_cluster.data_migration.id
  instance_type  = var.task_instance_type
  instance_count = var.task_instance_count_min
  name          = "data-migration-task"

  ebs_config {
    size                 = 32
    type                 = "gp3"
    volumes_per_instance = 1
  }

  autoscaling_policy = jsonencode({
    Constraints = {
      MinCapacity = var.task_instance_count_min
      MaxCapacity = var.task_instance_count_max
    }
    Rules = [
      {
        Name = "ScaleOutMemoryPercentage"
        Description = "Scale out if memory usage is high"
        Action = {
          # NOTE: Do NOT include "Market" parameter for Instance Groups (only for Instance Fleets)
          SimpleScalingPolicyConfiguration = {
            AdjustmentType = "CHANGE_IN_CAPACITY"
            ScalingAdjustment = 2
            CoolDown = 300
          }
        }
        Trigger = {
          CloudWatchAlarmDefinition = {
            ComparisonOperator = "GREATER_THAN"
            EvaluationPeriods = 2
            MetricName = "YARNMemoryAvailablePercentage"
            Namespace = "AWS/ElasticMapReduce"
            Period = 300
            Statistic = "AVERAGE"
            Threshold = 15.0
            Unit = "PERCENT"
          }
        }
      },
      {
        Name = "ScaleInMemoryPercentage"
        Description = "Scale in if memory usage is low"
        Action = {
          SimpleScalingPolicyConfiguration = {
            AdjustmentType = "CHANGE_IN_CAPACITY"
            ScalingAdjustment = -1
            CoolDown = 300
          }
        }
        Trigger = {
          CloudWatchAlarmDefinition = {
            ComparisonOperator = "LESS_THAN"
            EvaluationPeriods = 2
            MetricName = "YARNMemoryAvailablePercentage"
            Namespace = "AWS/ElasticMapReduce"
            Period = 300
            Statistic = "AVERAGE"
            Threshold = 75.0
            Unit = "PERCENT"
          }
        }
      }
    ]
  })
}

# Data source for current AWS region
data "aws_region" "current" {}