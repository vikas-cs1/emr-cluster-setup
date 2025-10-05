output "bastion_public_ip" {
  description = "Bastion host public IP (Elastic IP)"
  value       = aws_eip.bastion.public_ip
}

output "bastion_public_dns" {
  description = "Bastion host public DNS"
  value       = aws_instance.bastion.public_dns
}

output "ssh_command" {
  description = "SSH command to connect to bastion"
  value       = "ssh -i ${var.key_name}.pem ec2-user@${aws_eip.bastion.public_ip}"
}

output "trino_ui_url" {
  description = "Trino UI URL via bastion proxy"
  value       = "https://${aws_eip.bastion.public_ip}:8443"
}
