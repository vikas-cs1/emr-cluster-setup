output "emr_master_security_group_id" {
  description = "EMR Master security group ID"
  value       = aws_security_group.emr_master.id
}

output "emr_slave_security_group_id" {
  description = "EMR Slave security group ID"
  value       = aws_security_group.emr_slave.id
}

output "emr_service_access_security_group_id" {
  description = "EMR Service Access security group ID"
  value       = aws_security_group.emr_service_access.id
  depends_on = [
    aws_security_group_rule.emr_master_to_service_access_9443,
    aws_security_group_rule.emr_master_to_service_access_8443,
    aws_security_group_rule.emr_service_access_to_master,
    aws_security_group_rule.emr_service_access_to_slave
  ]
}