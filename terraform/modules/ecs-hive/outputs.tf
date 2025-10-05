output "hive_metastore_uri" {
  description = "Hive Metastore URI for EMR configuration"
  value       = "thrift://${aws_lb.hive.dns_name}:9083"
}

output "hive_warehouse_location" {
  description = "Hive warehouse location in S3"
  value       = "s3://${var.s3_bucket_name}/warehouse/"
}

output "ecs_cluster_arn" {
  description = "ECS Cluster ARN"
  value       = aws_ecs_cluster.hive.arn
}

output "rds_endpoint" {
  description = "RDS endpoint for Hive metastore database"
  value       = aws_db_instance.hive_metastore.endpoint
  sensitive   = true
}