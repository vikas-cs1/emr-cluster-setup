output "cluster_id" {
  description = "EMR cluster ID"
  value       = aws_emr_cluster.data_migration.id
}

output "cluster_name" {
  description = "EMR cluster name"
  value       = aws_emr_cluster.data_migration.name
}

output "master_public_dns" {
  description = "Master node public DNS"
  value       = aws_emr_cluster.data_migration.master_public_dns
}

output "emr_master_private_dns" {
  description = "Master node private DNS (for internal access)"
  value       = aws_emr_cluster.data_migration.master_public_dns
}

output "cluster_arn" {
  description = "EMR cluster ARN"
  value       = aws_emr_cluster.data_migration.arn
}

output "applications" {
  description = "Installed applications"
  value       = aws_emr_cluster.data_migration.applications
}

output "trino_endpoint" {
  description = "Trino coordinator endpoint"
  value       = "https://${aws_emr_cluster.data_migration.master_public_dns}:8443"
}

output "spark_history_server" {
  description = "Spark history server URL"
  value       = "http://${aws_emr_cluster.data_migration.master_public_dns}:18080"
}

output "iceberg_warehouse_location" {
  description = "Iceberg warehouse location in S3"
  value       = "s3://${var.s3_bucket_name}/iceberg-warehouse/"
}

output "maintenance_toolkit_location" {
  description = "Location of Iceberg maintenance toolkit"
  value       = "s3://${var.s3_bucket_name}/scripts/iceberg-maintenance-toolkit.py"
}

output "bootstrap_scripts" {
  description = "Bootstrap script locations"
  value = {
    spark_iceberg_config = "s3://${var.s3_bucket_name}/bootstrap/spark-iceberg-config.sh"
    trino_catalog_config = "s3://${var.s3_bucket_name}/bootstrap/trino-catalog-config.sh"
  }
}

output "useful_commands" {
  description = "Useful commands for data migration and maintenance"
  value = {
    validate_iceberg_setup = "validate-iceberg-setup"
    validate_trino_setup   = "validate-trino-setup"
    trino_migrate_helper   = "trino-migrate list-catalogs"
    iceberg_maintenance    = "iceberg-maintenance"
    download_toolkit       = "aws s3 cp s3://${var.s3_bucket_name}/scripts/iceberg-maintenance-toolkit.py ."
  }
}