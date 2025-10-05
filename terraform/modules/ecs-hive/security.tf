# Security Group for ALB
resource "aws_security_group" "hive_alb" {
  name_prefix = "${var.name_prefix}-hive-alb-"
  vpc_id      = var.vpc_id

  ingress {
    from_port       = 9083
    to_port         = 9083
    protocol        = "tcp"
    security_groups = [var.emr_security_group_id]
    description     = "Hive Metastore from EMR"
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
    description = "All outbound traffic"
  }

  tags = merge(var.tags, {
    Name = "${var.name_prefix}-hive-alb-sg"
  })
}

# Security Group for Hive Service
resource "aws_security_group" "hive_service" {
  name_prefix = "${var.name_prefix}-hive-service-"
  vpc_id      = var.vpc_id

  ingress {
    from_port       = 9083
    to_port         = 9083
    protocol        = "tcp"
    security_groups = [aws_security_group.hive_alb.id]
    description     = "Hive Metastore from ALB"
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
    description = "All outbound traffic"
  }

  tags = merge(var.tags, {
    Name = "${var.name_prefix}-hive-service-sg"
  })
}

# Security Group for RDS
resource "aws_security_group" "hive_db" {
  name_prefix = "${var.name_prefix}-hive-db-"
  vpc_id      = var.vpc_id

  ingress {
    from_port       = 5432
    to_port         = 5432
    protocol        = "tcp"
    security_groups = [aws_security_group.hive_service.id]
    description     = "PostgreSQL from Hive service"
  }

  tags = merge(var.tags, {
    Name = "${var.name_prefix}-hive-db-sg"
  })
}