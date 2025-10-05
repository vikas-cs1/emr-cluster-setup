# Bastion Host for EMR Access
# Provides secure jump host to access EMR cluster in private subnet

resource "aws_instance" "bastion" {
  ami           = data.aws_ami.amazon_linux_2.id
  instance_type = "t3.micro"

  subnet_id                   = var.public_subnet_id
  vpc_security_group_ids      = [aws_security_group.bastion.id]
  key_name                    = var.key_name
  associate_public_ip_address = true

  user_data = <<-EOF
              #!/bin/bash
              # Bastion User Data - Install and configure nginx proxy for EMR Trino
              # Do NOT use set -e - we want to continue even if some steps fail

              # Log everything
              exec > >(tee /var/log/user-data.log)
              exec 2>&1

              echo "========================================="
              echo "Starting bastion configuration..."
              echo "Timestamp: $(date)"
              echo "========================================="

              # Update system
              echo "Updating system packages..."
              yum update -y || echo "Warning: yum update had issues, continuing..."

              # Install required packages
              echo "Installing required packages..."
              yum install -y aws-cli jq openssh-clients net-tools || echo "Warning: some package installations failed"

              # Set up SSH directory and proper permissions
              echo "Setting up SSH configuration..."
              mkdir -p /home/ec2-user/.ssh
              chown ec2-user:ec2-user /home/ec2-user/.ssh
              chmod 700 /home/ec2-user/.ssh

              # Install nginx (Amazon Linux 2 requires amazon-linux-extras)
              echo "========================================="
              echo "Installing nginx via amazon-linux-extras..."
              echo "========================================="

              # Enable amazon-linux-extras and install nginx
              if amazon-linux-extras list | grep -q nginx1; then
                echo "nginx1 topic found, installing..."
                amazon-linux-extras enable nginx1
                amazon-linux-extras install -y nginx1
              else
                echo "nginx1 topic not found, trying direct yum install..."
                yum install -y nginx
              fi

              # Verify nginx is installed
              if ! command -v nginx &> /dev/null; then
                echo "ERROR: nginx installation failed!"
                echo "Attempting alternative installation method..."
                yum install -y nginx || {
                  echo "CRITICAL: Could not install nginx by any method"
                  echo "BASTION_SETUP_FAILED: nginx installation failed" > /var/log/bastion-setup-failed
                  exit 1
                }
              fi

              echo "SUCCESS: nginx installed successfully"
              nginx -v

              # Get EMR Master DNS from the EMR cluster
              EMR_MASTER_DNS="${var.emr_master_private_dns}"

              echo "========================================="
              echo "EMR Master DNS: $EMR_MASTER_DNS"
              echo "========================================="

              # Validate EMR Master DNS is set
              if [ -z "$EMR_MASTER_DNS" ] || [ "$EMR_MASTER_DNS" == "" ]; then
                echo "ERROR: EMR_MASTER_DNS is not set!"
                echo "This means the EMR cluster was not created before bastion"
                echo "BASTION_SETUP_FAILED: EMR_MASTER_DNS not set" > /var/log/bastion-setup-failed
                exit 1
              fi

              # Generate self-signed certificate
              echo "Generating SSL certificate..."
              mkdir -p /etc/nginx/ssl
              openssl req -x509 -nodes -days 365 -newkey rsa:2048 \
                -keyout /etc/nginx/ssl/key.pem \
                -out /etc/nginx/ssl/cert.pem \
                -subj "/C=US/ST=State/L=City/O=Org/CN=bastion" 2>/dev/null

              chmod 600 /etc/nginx/ssl/key.pem
              chmod 644 /etc/nginx/ssl/cert.pem
              echo "SSL certificate generated successfully"

              # Configure nginx as reverse proxy for Trino
              echo "Configuring nginx..."
              cat > /etc/nginx/nginx.conf <<'NGINX'
user nginx;
worker_processes auto;
error_log /var/log/nginx/error.log;
pid /run/nginx.pid;

include /usr/share/nginx/modules/*.conf;

events {
    worker_connections 1024;
}

http {
    log_format main '$remote_addr - $remote_user [$time_local] "$request" '
                    '$status $body_bytes_sent "$http_referer" '
                    '"$http_user_agent" "$http_x_forwarded_for"';

    access_log /var/log/nginx/access.log main;

    sendfile on;
    tcp_nopush on;
    tcp_nodelay on;
    keepalive_timeout 65;
    types_hash_max_size 2048;

    include /etc/nginx/mime.types;
    default_type application/octet-stream;

    server {
        listen 8443 ssl default_server;
        listen [::]:8443 ssl default_server;
        server_name _;

        ssl_certificate /etc/nginx/ssl/cert.pem;
        ssl_certificate_key /etc/nginx/ssl/key.pem;
        ssl_session_cache shared:SSL:1m;
        ssl_session_timeout 10m;
        ssl_ciphers HIGH:!aNULL:!MD5;
        ssl_prefer_server_ciphers on;

        # Proxy to EMR Trino (HTTPS with proper SSL configuration)
        location / {
            # Use HTTPS to connect to Trino on EMR 7.x
            proxy_pass https://EMR_MASTER_DNS_PLACEHOLDER:8443;

            # SSL settings for backend connection
            proxy_ssl_verify off;                          # Disable certificate verification for self-signed certs
            proxy_ssl_server_name on;                      # Enable SNI
            proxy_ssl_session_reuse on;                    # Reuse SSL sessions for performance
            proxy_ssl_protocols TLSv1.2 TLSv1.3;          # Only use secure protocols

            # Standard proxy headers - use backend host for proper routing
            proxy_set_header Host EMR_MASTER_DNS_PLACEHOLDER:8443;
            proxy_set_header X-Real-IP $remote_addr;
            proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
            proxy_set_header X-Forwarded-Proto $scheme;
            proxy_set_header X-Forwarded-Host $host:$server_port;
            proxy_set_header X-Forwarded-Server $host;

            # Handle WebSocket connections for Trino UI
            proxy_http_version 1.1;
            proxy_set_header Upgrade $http_upgrade;
            proxy_set_header Connection "upgrade";

            # Timeouts
            proxy_connect_timeout 60s;
            proxy_send_timeout 60s;
            proxy_read_timeout 60s;

            # Handle redirects properly - IMPORTANT: These rules rewrite Location headers
            # Convert any HTTP redirect from backend to HTTPS for client
            proxy_redirect ~^http://([^/]+)/(.*) https://$host:$server_port/$2;
            proxy_redirect ~^http://([^/]+):8080/(.*) https://$host:$server_port/$2;
            proxy_redirect http:// https://;
        }

        # Health check endpoint
        location /health {
            return 200 "Bastion nginx proxy is healthy";
            add_header Content-Type text/plain;
        }
    }
}
NGINX

              # Replace placeholder with actual EMR master DNS
              echo "Replacing EMR master DNS placeholder with: $EMR_MASTER_DNS"
              sed -i "s/EMR_MASTER_DNS_PLACEHOLDER/$EMR_MASTER_DNS/g" /etc/nginx/nginx.conf

              # Test nginx configuration
              echo "========================================="
              echo "Testing nginx configuration..."
              echo "========================================="
              if nginx -t; then
                echo "SUCCESS: Nginx configuration is valid"
              else
                echo "ERROR: Nginx configuration test failed!"
                cat /etc/nginx/nginx.conf
                exit 1
              fi

              # Enable nginx to start on boot
              echo "Enabling nginx service..."
              systemctl enable nginx || echo "Warning: could not enable nginx"

              # Start nginx
              echo "========================================="
              echo "Starting nginx service..."
              echo "========================================="

              systemctl start nginx
              NGINX_START_EXIT=$?

              if [ $NGINX_START_EXIT -eq 0 ]; then
                echo "SUCCESS: nginx start command completed"
              else
                echo "ERROR: nginx start command failed with exit code $NGINX_START_EXIT"
                echo "Checking systemd logs..."
                journalctl -u nginx -n 50 --no-pager
              fi

              # Wait a moment for nginx to fully start
              sleep 3

              # Verify nginx is running
              echo "Verifying nginx service status..."
              if systemctl is-active --quiet nginx; then
                echo "SUCCESS: Nginx service is active and running"
              else
                echo "ERROR: Nginx is not running!"
                echo "Attempting to get status and logs..."
                systemctl status nginx --no-pager || true
                journalctl -u nginx -n 50 --no-pager || true

                echo "Attempting to start nginx again..."
                systemctl restart nginx
                sleep 3

                if systemctl is-active --quiet nginx; then
                  echo "SUCCESS: Nginx started on second attempt"
                else
                  echo "CRITICAL: Nginx failed to start after multiple attempts"
                  echo "BASTION_SETUP_FAILED: nginx failed to start" > /var/log/bastion-setup-failed
                  exit 1
                fi
              fi

              # Verify nginx is listening on port 8443
              echo "========================================="
              echo "Checking if nginx is listening on port 8443..."
              echo "========================================="
              sleep 2

              if netstat -tuln | grep -q ':8443'; then
                echo "SUCCESS: Nginx is listening on port 8443"
                netstat -tuln | grep ':8443'
              else
                echo "WARNING: Nginx may not be listening on port 8443"
                echo "All listening ports:"
                netstat -tuln | grep LISTEN
                # Don't fail - nginx might be running but not bound yet
              fi

              echo "========================================="
              echo "Bastion configuration complete!"
              echo "Timestamp: $(date)"
              echo "EMR Master DNS: $EMR_MASTER_DNS"
              echo "Nginx is proxying to: http://$EMR_MASTER_DNS:8080"
              echo "Access Trino UI at: https://$(curl -s http://169.254.169.254/latest/meta-data/public-ipv4):8443"
              echo "========================================="

              # Create completion marker
              echo "BASTION_CONFIGURED_SUCCESSFULLY" > /var/log/bastion-setup-complete
              echo "Configuration completed at: $(date)" >> /var/log/bastion-setup-complete
              EOF

  tags = merge({
    Name = "${var.name_prefix}-bastion"
    Role = "bastion-host"
  }, var.tags)

  # Force replacement when user_data changes (including EMR master DNS)
  lifecycle {
    create_before_destroy = true
  }

  # Make user_data changes trigger replacement
  user_data_replace_on_change = true

  # Upload SSH key for EMR access
  provisioner "file" {
    source      = "${path.root}/../keys/${var.key_name}.pem"
    destination = "/tmp/${var.key_name}.pem"

    connection {
      type        = "ssh"
      host        = self.public_ip
      user        = "ec2-user"
      private_key = file("${path.root}/../keys/${var.key_name}.pem")
      timeout     = "2m"
    }
  }

  # Set up SSH key with proper permissions
  provisioner "remote-exec" {
    inline = [
      "echo 'Setting up SSH key for EMR access...'",
      "mkdir -p ~/.ssh",
      "mv /tmp/${var.key_name}.pem ~/.ssh/",
      "chmod 700 ~/.ssh",
      "chmod 600 ~/.ssh/${var.key_name}.pem",
      "echo 'SSH key setup complete'",
      "ls -la ~/.ssh/",
      "echo 'Testing key format...'",
      "ssh-keygen -l -f ~/.ssh/${var.key_name}.pem || echo 'Key validation failed - may need manual fix'"
    ]

    connection {
      type        = "ssh"
      host        = self.public_ip
      user        = "ec2-user"
      private_key = file("${path.root}/../keys/${var.key_name}.pem")
      timeout     = "2m"
    }
  }
}

# Elastic IP for bastion
resource "aws_eip" "bastion" {
  instance = aws_instance.bastion.id
  domain   = "vpc"

  tags = merge({
    Name = "${var.name_prefix}-bastion-eip"
  }, var.tags)

  depends_on = [aws_instance.bastion]
}

# Security group for bastion
resource "aws_security_group" "bastion" {
  name_prefix = "${var.name_prefix}-bastion-sg"
  vpc_id      = var.vpc_id
  description = "Security group for bastion host"

  # SSH from anywhere (or restrict to your IP)
  ingress {
    description = "SSH access"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = var.allowed_cidr_blocks
  }

  # Trino UI proxy
  ingress {
    description = "Trino UI proxy"
    from_port   = 8443
    to_port     = 8443
    protocol    = "tcp"
    cidr_blocks = var.allowed_cidr_blocks
  }

  # All outbound
  egress {
    description = "All outbound"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = merge({
    Name = "${var.name_prefix}-bastion-sg"
  }, var.tags)

  lifecycle {
    create_before_destroy = true
  }
}

# Data source for Amazon Linux 2 AMI
data "aws_ami" "amazon_linux_2" {
  most_recent = true
  owners      = ["amazon"]

  filter {
    name   = "name"
    values = ["amzn2-ami-hvm-*-x86_64-gp2"]
  }

  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
}
