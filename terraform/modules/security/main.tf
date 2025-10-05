resource "aws_security_group" "emr_master" {
  name_prefix = "${var.name_prefix}-emr-master"
  vpc_id      = var.vpc_id

  ingress {
    description = "SSH from allowed CIDR blocks"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = var.allowed_cidr_blocks
  }

  ingress {
    description = "Trino UI"
    from_port   = 8443
    to_port     = 8443
    protocol    = "tcp"
    cidr_blocks = var.allowed_cidr_blocks
  }

  ingress {
    description = "Spark History Server"
    from_port   = 18080
    to_port     = 18080
    protocol    = "tcp"
    cidr_blocks = var.allowed_cidr_blocks
  }

  ingress {
    description = "JupyterHub"
    from_port   = 9443
    to_port     = 9443
    protocol    = "tcp"
    cidr_blocks = var.allowed_cidr_blocks
  }

  ingress {
    description = "Yarn ResourceManager"
    from_port   = 8088
    to_port     = 8088
    protocol    = "tcp"
    cidr_blocks = var.allowed_cidr_blocks
  }

  ingress {
    description = "HDFS NameNode"
    from_port   = 9870
    to_port     = 9870
    protocol    = "tcp"
    cidr_blocks = var.allowed_cidr_blocks
  }

  ingress {
    description = "All traffic from VPC"
    from_port   = 0
    to_port     = 65535
    protocol    = "tcp"
    cidr_blocks = [var.vpc_cidr]
  }

  ingress {
    description = "All traffic from self"
    from_port   = 0
    to_port     = 65535
    protocol    = "tcp"
    self        = true
  }

  egress {
    description = "All outbound traffic"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = merge({
    Name = "${var.name_prefix}-emr-master-sg"
  }, var.tags)

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_security_group" "emr_slave" {
  name_prefix = "${var.name_prefix}-emr-slave"
  vpc_id      = var.vpc_id

  ingress {
    description = "SSH from allowed CIDR blocks"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = var.allowed_cidr_blocks
  }

  ingress {
    description = "All traffic from VPC"
    from_port   = 0
    to_port     = 65535
    protocol    = "tcp"
    cidr_blocks = [var.vpc_cidr]
  }

  ingress {
    description = "All traffic from self"
    from_port   = 0
    to_port     = 65535
    protocol    = "tcp"
    self        = true
  }

  egress {
    description = "All outbound traffic"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = merge({
    Name = "${var.name_prefix}-emr-slave-sg"
  }, var.tags)

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_security_group" "emr_service_access" {
  name_prefix = "${var.name_prefix}-emr-service-access"
  vpc_id      = var.vpc_id

  # NOTE: Do NOT add inline ingress rules here!
  # All ingress rules are managed by separate aws_security_group_rule resources below
  # to ensure proper dependencies and allow EMR service to master security group communication

  egress {
    description = "All outbound traffic"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = merge({
    Name = "${var.name_prefix}-emr-service-access-sg"
  }, var.tags)

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_security_group_rule" "emr_master_to_slave" {
  type                     = "ingress"
  from_port               = 0
  to_port                 = 65535
  protocol                = "tcp"
  source_security_group_id = aws_security_group.emr_master.id
  security_group_id       = aws_security_group.emr_slave.id
  description             = "Master to Slave communication"
}

resource "aws_security_group_rule" "emr_slave_to_master" {
  type                     = "ingress"
  from_port               = 0
  to_port                 = 65535
  protocol                = "tcp"
  source_security_group_id = aws_security_group.emr_slave.id
  security_group_id       = aws_security_group.emr_master.id
  description             = "Slave to Master communication"
}

# EMR requires this specific security group rule for proper communication
# AWS EMR Documentation: ServiceAccessSecurityGroup MUST allow ingress from EmrManagedMasterSecurityGroup on port 9443
resource "aws_security_group_rule" "emr_master_to_service_access_9443" {
  type                     = "ingress"
  from_port               = 9443
  to_port                 = 9443
  protocol                = "tcp"
  source_security_group_id = aws_security_group.emr_master.id
  security_group_id       = aws_security_group.emr_service_access.id
  description             = "REQUIRED: EMR Service Access allows ingress from Master on port 9443"

  depends_on = [
    aws_security_group.emr_master,
    aws_security_group.emr_service_access
  ]
}

resource "aws_security_group_rule" "emr_master_to_service_access_8443" {
  type                     = "ingress"
  from_port               = 8443
  to_port                 = 8443
  protocol                = "tcp"
  source_security_group_id = aws_security_group.emr_master.id
  security_group_id       = aws_security_group.emr_service_access.id
  description             = "EMR Service Access allows ingress from Master on port 8443"

  depends_on = [
    aws_security_group.emr_master,
    aws_security_group.emr_service_access
  ]
}

resource "aws_security_group_rule" "emr_service_access_to_master" {
  type                     = "ingress"
  from_port               = 0
  to_port                 = 65535
  protocol                = "tcp"
  source_security_group_id = aws_security_group.emr_service_access.id
  security_group_id       = aws_security_group.emr_master.id
  description             = "Service Access to Master communication"
}

resource "aws_security_group_rule" "emr_service_access_to_slave" {
  type                     = "ingress"
  from_port               = 0
  to_port                 = 65535
  protocol                = "tcp"
  source_security_group_id = aws_security_group.emr_service_access.id
  security_group_id       = aws_security_group.emr_slave.id
  description             = "Service Access to Slave communication"
}

# Note: VPC CIDR ingress rule already exists in AWS from previous inline rules
# Note: EMR Master to Service Access on port 9443 rule already defined above
# All ingress rules are now managed as separate resources for proper dependency handling