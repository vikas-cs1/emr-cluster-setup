output "vpc_id" {
  description = "VPC ID"
  value       = module.vpc.vpc_id
}

output "private_subnet_ids" {
  description = "Private subnet IDs"
  value       = module.vpc.private_subnet_ids
}

output "public_subnet_ids" {
  description = "Public subnet IDs"
  value       = module.vpc.public_subnet_ids
}

output "emr_cluster_id" {
  description = "EMR cluster ID"
  value       = module.emr_data_migration.cluster_id
}

output "emr_master_public_dns" {
  description = "EMR master public DNS"
  value       = module.emr_data_migration.master_public_dns
}

output "emr_cluster_name" {
  description = "EMR cluster name"
  value       = module.emr_data_migration.cluster_name
}

output "trino_ui_url" {
  description = "Trino Web UI URL"
  value       = "https://${module.emr_data_migration.master_public_dns}:8443"
}

output "spark_history_server_url" {
  description = "Spark History Server URL"
  value       = "https://${module.emr_data_migration.master_public_dns}:18080"
}

output "jupyter_url" {
  description = "JupyterHub URL"
  value       = "https://${module.emr_data_migration.master_public_dns}:9443"
}

output "s3_bucket_name" {
  description = "S3 bucket for EMR"
  value       = var.s3_bucket_name
}

output "emr_service_role_arn" {
  description = "EMR service role ARN"
  value       = module.iam.emr_service_role_arn
}

output "emr_instance_profile_arn" {
  description = "EMR instance profile ARN"
  value       = module.iam.emr_instance_profile_arn
}

output "bastion_public_ip" {
  description = "Bastion host public IP (use this to access EMR cluster)"
  value       = var.enable_bastion ? module.bastion[0].bastion_public_ip : "Bastion not enabled"
}

output "bastion_ssh_command" {
  description = "SSH command to connect to bastion"
  value       = var.enable_bastion ? module.bastion[0].ssh_command : "Bastion not enabled"
}

output "trino_ui_public_url" {
  description = "Public Trino UI URL via bastion proxy"
  value       = var.enable_bastion ? module.bastion[0].trino_ui_url : "Bastion not enabled - use SSH tunnel"
}

output "key_name" {
  description = "SSH key pair name"
  value       = var.key_name
}

output "emr_master_private_dns" {
  description = "EMR master private DNS"
  value       = module.emr_data_migration.emr_master_private_dns
}
