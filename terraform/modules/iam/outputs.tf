output "emr_service_role_arn" {
  description = "EMR service role ARN"
  value       = aws_iam_role.emr_service_role.arn
}

output "emr_instance_profile_arn" {
  description = "EMR instance profile ARN"
  value       = aws_iam_instance_profile.emr_instance_profile.arn
}

output "emr_instance_profile_name" {
  description = "EMR instance profile name"
  value       = aws_iam_instance_profile.emr_instance_profile.name
}

output "emr_autoscaling_role_arn" {
  description = "EMR autoscaling role ARN"
  value       = aws_iam_role.emr_autoscaling_role.arn
}

output "emr_instance_role_name" {
  description = "EMR instance role name"
  value       = aws_iam_role.emr_instance_profile.name
}