output "cluster_id" {
  description = "EMR cluster ID"
  value       = aws_emr_cluster.main.id
}

output "cluster_name" {
  description = "EMR cluster name"
  value       = aws_emr_cluster.main.name
}

output "master_public_dns" {
  description = "EMR master public DNS"
  value       = aws_emr_cluster.main.master_public_dns
}

output "cluster_arn" {
  description = "EMR cluster ARN"
  value       = aws_emr_cluster.main.arn
}

output "log_uri" {
  description = "EMR log URI"
  value       = aws_emr_cluster.main.log_uri
}

output "security_configuration" {
  description = "Security configuration name"
  value       = try(aws_emr_security_configuration.main[0].name, null)
}