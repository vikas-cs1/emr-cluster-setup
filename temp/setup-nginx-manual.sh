#!/bin/bash
# Manual nginx setup script for bastion
set -e

EMR_MASTER_DNS="ip-10-1-1-7.ap-southeast-1.compute.internal"

echo "=== Bastion Nginx Setup ==="
echo "EMR Master DNS: $EMR_MASTER_DNS"

# Update system
echo "Updating system packages..."
sudo yum update -y

# Install nginx
echo "Installing nginx..."
if ! sudo amazon-linux-extras list | grep nginx; then
    echo "nginx not available via amazon-linux-extras, trying yum..."
    sudo yum install -y nginx
else
    sudo amazon-linux-extras install -y nginx1
fi

# Check if nginx installed
if ! which nginx; then
    echo "ERROR: nginx installation failed!"
    exit 1
fi

echo "nginx installed successfully"

# Generate SSL certificate
echo "Generating SSL certificate..."
sudo mkdir -p /etc/nginx/ssl
sudo openssl req -x509 -nodes -days 365 -newkey rsa:2048 \
  -keyout /etc/nginx/ssl/key.pem \
  -out /etc/nginx/ssl/cert.pem \
  -subj "/C=US/ST=State/L=City/O=Org/CN=bastion" 2>/dev/null

sudo chmod 600 /etc/nginx/ssl/key.pem
sudo chmod 644 /etc/nginx/ssl/cert.pem
echo "SSL certificate generated"

# Create nginx configuration
echo "Creating nginx configuration..."
sudo tee /etc/nginx/nginx.conf > /dev/null <<'EOF'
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
        listen 8443 ssl http2 default_server;
        listen [::]:8443 ssl http2 default_server;
        server_name _;
        
        ssl_certificate /etc/nginx/ssl/cert.pem;
        ssl_certificate_key /etc/nginx/ssl/key.pem;
        ssl_session_cache shared:SSL:1m;
        ssl_session_timeout 10m;
        ssl_ciphers HIGH:!aNULL:!MD5;
        ssl_prefer_server_ciphers on;

        # Proxy to EMR Trino
        location / {
            proxy_pass https://ip-10-1-1-7.ap-southeast-1.compute.internal:8443;
            proxy_set_header Host $host;
            proxy_set_header X-Real-IP $remote_addr;
            proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
            proxy_set_header X-Forwarded-Proto $scheme;
            
            # Disable SSL verification for EMR self-signed certs
            proxy_ssl_verify off;
            proxy_ssl_server_name off;
            
            # Handle WebSocket connections
            proxy_http_version 1.1;
            proxy_set_header Upgrade $http_upgrade;
            proxy_set_header Connection "upgrade";
            
            # Timeouts
            proxy_connect_timeout 60s;
            proxy_send_timeout 60s;
            proxy_read_timeout 60s;
        }
        
        # Health check endpoint
        location /health {
            return 200 "OK";
            add_header Content-Type text/plain;
        }
    }
}
EOF

# Test nginx configuration
echo "Testing nginx configuration..."
if sudo nginx -t; then
    echo "Nginx configuration is valid"
else
    echo "ERROR: Nginx configuration test failed!"
    exit 1
fi

# Start and enable nginx
echo "Starting nginx service..."
sudo systemctl daemon-reload
sudo systemctl enable nginx
sudo systemctl start nginx

# Check if nginx is running
if sudo systemctl is-active --quiet nginx; then
    echo "SUCCESS: Nginx is running"
else
    echo "ERROR: Nginx failed to start"
    sudo systemctl status nginx
    exit 1
fi

# Check if nginx is listening on port 8443
echo "Checking if nginx is listening on port 8443..."
sleep 2
if sudo netstat -tlnp | grep -q ':8443'; then
    echo "SUCCESS: Nginx is listening on port 8443"
    sudo netstat -tlnp | grep ':8443'
else
    echo "WARNING: Nginx may not be listening on port 8443"
    sudo netstat -tlnp | grep nginx || echo "No nginx processes found in netstat"
fi

# Show nginx status
echo ""
echo "=== Nginx Status ==="
sudo systemctl status nginx --no-pager -l

echo ""
echo "=== Setup Complete ==="
echo "Nginx proxy configured for: https://ip-10-1-1-7.ap-southeast-1.compute.internal:8443"
echo "Access via: https://54.169.97.75:8443"