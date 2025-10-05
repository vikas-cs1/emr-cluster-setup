data "aws_iam_policy_document" "emr_service_role" {
  statement {
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["elasticmapreduce.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "emr_service_role" {
  name               = "${var.name_prefix}-emr-service-role"
  assume_role_policy = data.aws_iam_policy_document.emr_service_role.json

  tags = var.tags
}

resource "aws_iam_role_policy_attachment" "emr_service_role" {
  role       = aws_iam_role.emr_service_role.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonElasticMapReduceRole"
}

data "aws_iam_policy_document" "emr_instance_profile" {
  statement {
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "emr_instance_profile" {
  name               = "${var.name_prefix}-emr-instance-profile-role"
  assume_role_policy = data.aws_iam_policy_document.emr_instance_profile.json

  tags = var.tags
}

resource "aws_iam_role_policy_attachment" "emr_instance_profile" {
  role       = aws_iam_role.emr_instance_profile.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonElasticMapReduceforEC2Role"
}

data "aws_iam_policy_document" "emr_s3_access" {
  statement {
    effect = "Allow"
    actions = [
      "s3:GetObject",
      "s3:GetObjectVersion",
      "s3:PutObject",
      "s3:DeleteObject",
      "s3:ListBucket",
      "s3:ListBucketVersions",
      "s3:GetBucketLocation",
      "s3:ListAllMyBuckets"
    ]
    resources = [
      "arn:aws:s3:::${var.s3_bucket_name}",
      "arn:aws:s3:::${var.s3_bucket_name}/*"
    ]
  }

  statement {
    effect = "Allow"
    actions = [
      "s3:ListBucket",
      "s3:GetObject",
      "s3:PutObject",
      "s3:DeleteObject"
    ]
    resources = [
      "arn:aws:s3:::aws-logs-*",
      "arn:aws:s3:::aws-logs-*/*"
    ]
  }
}

resource "aws_iam_role_policy" "emr_s3_access" {
  name   = "${var.name_prefix}-emr-s3-access"
  role   = aws_iam_role.emr_instance_profile.id
  policy = data.aws_iam_policy_document.emr_s3_access.json
}

data "aws_iam_policy_document" "emr_glue_access" {
  statement {
    effect = "Allow"
    actions = [
      "glue:CreateDatabase",
      "glue:UpdateDatabase",
      "glue:DeleteDatabase",
      "glue:GetDatabase",
      "glue:GetDatabases",
      "glue:CreateTable",
      "glue:UpdateTable",
      "glue:DeleteTable",
      "glue:GetTable",
      "glue:GetTables",
      "glue:GetPartition",
      "glue:GetPartitions",
      "glue:CreatePartition",
      "glue:BatchCreatePartition",
      "glue:UpdatePartition",
      "glue:DeletePartition",
      "glue:BatchDeletePartition",
      "glue:BatchGetPartition"
    ]
    resources = ["*"]
  }
}

resource "aws_iam_role_policy" "emr_glue_access" {
  name   = "${var.name_prefix}-emr-glue-access"
  role   = aws_iam_role.emr_instance_profile.id
  policy = data.aws_iam_policy_document.emr_glue_access.json
}

data "aws_iam_policy_document" "emr_secrets_access" {
  statement {
    effect = "Allow"
    actions = [
      "secretsmanager:GetSecretValue",
      "secretsmanager:DescribeSecret"
    ]
    resources = [
      "arn:aws:secretsmanager:*:*:secret:${var.name_prefix}-*"
    ]
  }
}

resource "aws_iam_role_policy" "emr_secrets_access" {
  name   = "${var.name_prefix}-emr-secrets-access"
  role   = aws_iam_role.emr_instance_profile.id
  policy = data.aws_iam_policy_document.emr_secrets_access.json
}

resource "aws_iam_instance_profile" "emr_instance_profile" {
  name = "${var.name_prefix}-emr-instance-profile"
  role = aws_iam_role.emr_instance_profile.name

  tags = var.tags
}

data "aws_iam_policy_document" "emr_autoscaling_role" {
  statement {
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["application-autoscaling.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "emr_autoscaling_role" {
  name               = "${var.name_prefix}-emr-autoscaling-role"
  assume_role_policy = data.aws_iam_policy_document.emr_autoscaling_role.json

  tags = var.tags
}

resource "aws_iam_role_policy_attachment" "emr_autoscaling_role" {
  role       = aws_iam_role.emr_autoscaling_role.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonElasticMapReduceforAutoScalingRole"
}

data "aws_iam_policy_document" "emr_cloudwatch_access" {
  statement {
    effect = "Allow"
    actions = [
      "cloudwatch:PutMetricData",
      "ec2:DescribeVolumes",
      "ec2:DescribeTags",
      "logs:PutLogEvents",
      "logs:CreateLogGroup",
      "logs:CreateLogStream",
      "logs:DescribeLogStreams",
      "logs:DescribeLogGroups"
    ]
    resources = ["*"]
  }
}

resource "aws_iam_role_policy" "emr_cloudwatch_access" {
  name   = "${var.name_prefix}-emr-cloudwatch-access"
  role   = aws_iam_role.emr_instance_profile.id
  policy = data.aws_iam_policy_document.emr_cloudwatch_access.json
}