data "aws_region" "current" {}

locals {
  bootstrap_script_path = "s3://${var.s3_bucket_name}/scripts/bootstrap/bootstrap-minimal.sh"

  configurations = [
    {
      classification = "trino-config"
      properties = {
        "http-server.http.port"                     = "8080"
        "http-server.https.port"                    = "8443"
        "http-server.https.enabled"                 = "true"
        "http-server.https.keystore.path"          = "/etc/trino/keystore.jks"
        "http-server.https.keystore.key"           = "changeit"
        "http-server.authentication.type"          = "PASSWORD"
        "http-server.authentication.allow-insecure-over-http" = "false"
        "query.max-memory"                          = "50GB"
        "query.max-memory-per-node"                 = "1GB"
        "query.max-total-memory-per-node"          = "2GB"
        "discovery.uri"                            = "https://localhost:8443"
      }
    },
    {
      classification = "trino-password-authenticator"
      properties = {
        "password-authenticator.name" = "ldap"
        "ldap.url"                   = var.ldap_config.url
        "ldap.user-bind-pattern"     = "${var.ldap_config.bind_dn}"
        "ldap.user-base-dn"          = var.ldap_config.user_base_dn
        "ldap.group-base-dn"         = var.ldap_config.group_base_dn
      }
    },
    {
      classification = "trino-access-control"
      properties = {
        "access-control.name"              = "file"
        "security.config-file"             = "/etc/trino/access-control.properties"
        "access-control.config-file"       = "/etc/trino/rules.json"
      }
    },
    {
      classification = "trino-jvm-config"
      properties = {
        "-Xmx" = "8G"
        "-XX:+UseG1GC"
        "-XX:G1HeapRegionSize" = "32M"
        "-XX:+UseGCOverheadLimit"
        "-XX:+ExplicitGCInvokesConcurrent"
        "-XX:+HeapDumpOnOutOfMemoryError"
        "-XX:+ExitOnOutOfMemoryError"
      }
    },
    {
      classification = "spark-defaults"
      properties = {
        "spark.serializer"                           = "org.apache.spark.serializer.KryoSerializer"
        "spark.sql.adaptive.enabled"                 = "true"
        "spark.sql.adaptive.coalescePartitions.enabled" = "true"
        "spark.sql.adaptive.skewJoin.enabled"       = "true"
        "spark.sql.extensions"                       = "org.apache.iceberg.spark.extensions.IcebergSparkSessionExtensions"
        "spark.sql.catalog.iceberg"                  = "org.apache.iceberg.spark.SparkCatalog"
        "spark.sql.catalog.iceberg.type"            = "hive"
        "spark.sql.catalog.iceberg.uri"             = "thrift://localhost:9083"
        "spark.sql.catalog.glue_catalog"            = "org.apache.iceberg.spark.SparkCatalog"
        "spark.sql.catalog.glue_catalog.warehouse"  = "s3://${var.s3_bucket_name}/warehouse/"
        "spark.sql.catalog.glue_catalog.catalog-impl" = "org.apache.iceberg.aws.glue.GlueCatalog"
        "spark.sql.catalog.glue_catalog.io-impl"    = "org.apache.iceberg.aws.s3.S3FileIO"
        "spark.eventLog.enabled"                     = "true"
        "spark.eventLog.dir"                         = "s3://${var.s3_bucket_name}/spark-logs/"
        "spark.history.fs.logDirectory"              = "s3://${var.s3_bucket_name}/spark-logs/"
        "spark.hadoop.mapreduce.fileoutputcommitter.algorithm.version" = "2"
      }
    },
    {
      classification = "hive-site"
      properties = {
        "javax.jdo.option.ConnectionURL"             = "jdbc:mysql://localhost:3306/hive?createDatabaseIfNotExist=true"
        "javax.jdo.option.ConnectionDriverName"     = "org.mariadb.jdbc.Driver"
        "javax.jdo.option.ConnectionUserName"       = "hive"
        "javax.jdo.option.ConnectionPassword"       = "hive"
        "hive.metastore.warehouse.dir"             = "s3://${var.s3_bucket_name}/warehouse/"
        "hive.metastore.schema.verification"       = "false"
        "hive.metastore.schema.verification.record.version" = "false"
        "hive.exec.dynamic.partition.mode"         = "nonstrict"
        "hive.exec.max.dynamic.partitions"         = "1000"
        "hive.exec.max.dynamic.partitions.pernode" = "100"
      }
    },
    {
      classification = "core-site"
      properties = {
        "hadoop.proxyuser.root.hosts" = "*"
        "hadoop.proxyuser.root.groups" = "*"
        "hadoop.proxyuser.livy.hosts" = "*"
        "hadoop.proxyuser.livy.groups" = "*"
      }
    },
    {
      classification = "yarn-site"
      properties = {
        "yarn.nodemanager.vmem-check-enabled" = "false"
        "yarn.nodemanager.pmem-check-enabled" = "false"
      }
    }
  ]

  security_configuration = var.encryption_at_rest || var.encryption_in_transit ? aws_emr_security_configuration.main[0].name : null
}

resource "aws_emr_security_configuration" "main" {
  count = var.encryption_at_rest || var.encryption_in_transit ? 1 : 0
  name  = "${var.name_prefix}-security-config"

  configuration = jsonencode({
    EncryptionConfiguration = {
      AtRestEncryptionConfiguration = var.encryption_at_rest ? {
        S3EncryptionConfiguration = {
          EncryptionMode = "SSE-S3"
        }
        LocalDiskEncryptionConfiguration = {
          EncryptionKeyProviderType = "AwsKms"
          AwsKmsKey = "alias/aws/elasticmapreduce"
        }
      } : null
      InTransitEncryptionConfiguration = var.encryption_in_transit ? {
        TLSEncryptionConfiguration = {
          CertificateProviderType = "PEM"
          S3Object = "s3://${var.s3_bucket_name}/certificates/"
        }
      } : null
    }
  })
}

resource "aws_emr_cluster" "main" {
  name          = "${var.name_prefix}-cluster"
  release_label = var.emr_release_label
  applications  = var.emr_applications

  additional_info = var.additional_info

  termination_protection            = var.enable_termination_protection
  keep_job_flow_alive_when_no_steps = true

  auto_termination_policy {
    idle_timeout = var.auto_termination_policy
  }

  ec2_attributes {
    key_name                          = var.key_name
    subnet_id                        = var.subnet_id
    emr_managed_master_security_group = var.master_security_group_id
    emr_managed_slave_security_group  = var.slave_security_group_id
    service_access_security_group    = var.service_access_security_group_id
    instance_profile                 = var.instance_profile_arn
  }

  master_instance_group {
    instance_type = var.master_instance_type
  }

  core_instance_group {
    instance_type  = var.core_instance_type
    instance_count = var.core_instance_count

    ebs_config {
      size                 = 32
      type                 = "gp3"
      volumes_per_instance = 1
    }
  }

  dynamic "master_instance_group" {
    for_each = var.task_instance_count_max > 0 ? [1] : []
    content {
      instance_type = var.task_instance_type
      bid_price     = "0.30"

      ebs_config {
        size                 = 32
        type                 = "gp3"
        volumes_per_instance = 1
      }

      auto_scaling_policy = jsonencode({
        Constraints = {
          MinCapacity = var.task_instance_count_min
          MaxCapacity = var.task_instance_count_max
        }
        Rules = [
          {
            Name = "ScaleOutMemoryPercentage"
            Description = "Scale out if YARNMemoryAvailablePercentage is less than 15"
            Action = {
              SimpleScalingPolicyConfiguration = {
                AdjustmentType = "CHANGE_IN_CAPACITY"
                ScalingAdjustment = 1
                CoolDown = 300
              }
            }
            Trigger = {
              CloudWatchAlarmDefinition = {
                ComparisonOperator = "LESS_THAN"
                EvaluationPeriods = 1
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
            Description = "Scale in if YARNMemoryAvailablePercentage is greater than 75"
            Action = {
              SimpleScalingPolicyConfiguration = {
                AdjustmentType = "CHANGE_IN_CAPACITY"
                ScalingAdjustment = -1
                CoolDown = 300
              }
            }
            Trigger = {
              CloudWatchAlarmDefinition = {
                ComparisonOperator = "GREATER_THAN"
                EvaluationPeriods = 1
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
  }

  dynamic "configurations" {
    for_each = local.configurations
    content {
      classification = configurations.value.classification
      properties     = configurations.value.properties
    }
  }

  service_role     = var.service_role_arn
  autoscaling_role = var.autoscaling_role_arn

  security_configuration = local.security_configuration

  bootstrap_action {
    path = local.bootstrap_script_path
    name = "Setup Trino and Spark configurations"
    args = [
      "--snowflake-account", var.snowflake_config.account,
      "--snowflake-database", var.snowflake_config.database,
      "--snowflake-warehouse", var.snowflake_config.warehouse,
      "--snowflake-schema", var.snowflake_config.schema,
      "--s3-bucket", var.s3_bucket_name
    ]
  }

  log_uri = "s3://${var.s3_bucket_name}/logs/"

  tags = var.tags

  depends_on = [aws_emr_security_configuration.main]
}