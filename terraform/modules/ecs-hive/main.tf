# ECS Cluster for Hive Metastore
resource "aws_ecs_cluster" "hive" {
  name = "${substr(var.name_prefix, 0, 18)}-hive-cluster"

  setting {
    name  = "containerInsights"
    value = "enabled"
  }

  tags = var.tags
}

# Application Load Balancer for Hive Metastore
resource "aws_lb" "hive" {
  name               = "${substr(var.name_prefix, 0, 23)}-hive-alb"
  internal           = true
  load_balancer_type = "application"
  security_groups    = [aws_security_group.hive_alb.id]
  subnets            = var.private_subnet_ids

  enable_deletion_protection = false

  tags = var.tags
}

# Target Group for Hive Metastore
resource "aws_lb_target_group" "hive" {
  name        = "${substr(var.name_prefix, 0, 24)}-hive-tg"
  port        = 9083
  protocol    = "HTTP"
  vpc_id      = var.vpc_id
  target_type = "ip"

  health_check {
    enabled             = true
    healthy_threshold   = 2
    unhealthy_threshold = 2
    timeout             = 5
    interval            = 30
    path                = "/health"
    matcher             = "200"
  }

  tags = var.tags
}

# ALB Listener
resource "aws_lb_listener" "hive" {
  load_balancer_arn = aws_lb.hive.arn
  port              = "9083"
  protocol          = "HTTP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.hive.arn
  }
}

# RDS PostgreSQL for Hive Metastore DB
resource "aws_db_instance" "hive_metastore" {
  identifier = "${var.name_prefix}-hive-metastore"

  engine         = "postgres"
  engine_version = "15.7"
  instance_class = "db.t3.micro"

  allocated_storage     = 20
  max_allocated_storage = 100
  storage_encrypted     = true

  db_name  = "hivemetastore"
  username = var.db_username
  password = var.db_password

  vpc_security_group_ids = [aws_security_group.hive_db.id]
  db_subnet_group_name   = aws_db_subnet_group.hive.name

  backup_retention_period = 7
  backup_window          = "07:00-09:00"
  maintenance_window     = "sun:09:00-sun:11:00"

  skip_final_snapshot = true
  deletion_protection = false

  tags = var.tags
}

# DB Subnet Group
resource "aws_db_subnet_group" "hive" {
  name       = "${substr(var.name_prefix, 0, 11)}-hive-db-subnet"
  subnet_ids = var.private_subnet_ids

  tags = merge(var.tags, {
    Name = "${var.name_prefix}-hive-db-subnet-group"
  })
}

# Task Definition
resource "aws_ecs_task_definition" "hive" {
  family                   = "${var.name_prefix}-hive-metastore"
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = 512
  memory                   = 1024
  execution_role_arn       = aws_iam_role.ecs_execution.arn
  task_role_arn           = aws_iam_role.ecs_task.arn

  container_definitions = jsonencode([
    {
      name  = "hive-metastore"
      image = "apache/hive:3.1.3"

      portMappings = [
        {
          containerPort = 9083
          protocol      = "tcp"
        }
      ]

      environment = [
        {
          name  = "SERVICE_NAME"
          value = "metastore"
        },
        {
          name  = "DB_DRIVER"
          value = "postgres"
        },
        {
          name  = "SERVICE_OPTS"
          value = "-Djavax.jdo.option.ConnectionDriverName=org.postgresql.Driver -Djavax.jdo.option.ConnectionURL=jdbc:postgresql://${aws_db_instance.hive_metastore.endpoint}:5432/hivemetastore -Djavax.jdo.option.ConnectionUserName=${var.db_username} -Djavax.jdo.option.ConnectionPassword=${var.db_password}"
        }
      ]

      logConfiguration = {
        logDriver = "awslogs"
        options = {
          awslogs-group         = aws_cloudwatch_log_group.hive.name
          awslogs-region        = data.aws_region.current.name
          awslogs-stream-prefix = "ecs"
        }
      }

      essential = true
    }
  ])

  tags = var.tags
}

# ECS Service
resource "aws_ecs_service" "hive" {
  name            = "${substr(var.name_prefix, 0, 17)}-hive-metastore"
  cluster         = aws_ecs_cluster.hive.id
  task_definition = aws_ecs_task_definition.hive.arn
  desired_count   = 1
  launch_type     = "FARGATE"

  network_configuration {
    subnets         = var.private_subnet_ids
    security_groups = [aws_security_group.hive_service.id]
  }

  load_balancer {
    target_group_arn = aws_lb_target_group.hive.arn
    container_name   = "hive-metastore"
    container_port   = 9083
  }

  depends_on = [aws_lb_listener.hive]

  tags = var.tags
}

# CloudWatch Log Group
resource "aws_cloudwatch_log_group" "hive" {
  name              = "/ecs/${var.name_prefix}-hive-metastore"
  retention_in_days = 7

  tags = var.tags
}

data "aws_region" "current" {}