# S3 Bucket for EMR and data migration resources
# References existing bucket created by setup script
data "aws_s3_bucket" "main" {
  bucket = var.s3_bucket_name
}

# S3 bucket configuration is managed by setup script
# Terraform will only reference the existing bucket and its configurations

# Note: The setup script handles:
# - Bucket creation
# - Versioning configuration  
# - Server-side encryption
# - Public access blocking
# - Lifecycle policies
# - Bucket tagging
#
# If needed, these can be imported into Terraform state later