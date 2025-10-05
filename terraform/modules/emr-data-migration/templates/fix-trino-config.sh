#!/bin/bash
# Fix Trino configuration for EMR
# This script fixes known issues with Trino configuration that prevent startup
# NOTE: This script is optional and will not fail the bootstrap if Trino is not installed

set -e

echo "=== EMR Trino Configuration Fix ==="
echo "Timestamp: $(date)"
echo "EMR Release: $(cat /emr/instance-controller/lib/info/extraInstanceData.json 2>/dev/null | jq -r '.releaseLabel' 2>/dev/null || echo 'unknown')"

# Wait for Trino installation to complete
echo "Waiting for Trino installation to complete..."
timeout=300
elapsed=0
while [ $elapsed -lt $timeout ]; do
    if [ -f "/etc/trino/conf.dist/config.properties" ] || [ -f "/etc/trino/conf/config.properties" ]; then
        echo "Trino configuration found"
        break
    fi
    echo "Waiting for Trino configuration... ($elapsed/$timeout seconds)"
    sleep 10
    elapsed=$((elapsed + 10))
done

if [ ! -f "/etc/trino/conf.dist/config.properties" ] && [ ! -f "/etc/trino/conf/config.properties" ]; then
    echo "WARNING: Trino configuration not found after $timeout seconds"
    echo "This is not critical - Trino may not be installed or may be configured differently in this EMR version"
    echo "Bootstrap action will continue without Trino configuration fixes"
    echo "=== Trino Configuration Fix Skipped ==="
    exit 0
fi

# Determine config location
if [ -f "/etc/trino/conf.dist/config.properties" ]; then
    TRINO_CONFIG_DIR="/etc/trino/conf.dist"
else
    TRINO_CONFIG_DIR="/etc/trino/conf"
fi

echo "Using Trino config directory: $TRINO_CONFIG_DIR"

echo "Fixing Trino configuration issues..."

# 1. Remove defunct property that causes startup failure
echo "Removing defunct properties..."
sudo sed -i '/query.max-total-memory-per-node/d' "$TRINO_CONFIG_DIR/config.properties" || echo "Could not remove query.max-total-memory-per-node property"

# 2. Configure Trino ports - HTTP on 8400, HTTPS on 8443 (avoid YARN conflict on 8080)
echo "Configuring Trino ports: HTTP=8400, HTTPS=8443..."
sudo sed -i 's/http-server.http.port=8443/http-server.http.port=8400/g' "$TRINO_CONFIG_DIR/config.properties" || true
sudo sed -i 's/http-server.http.port=8080/http-server.http.port=8400/g' "$TRINO_CONFIG_DIR/config.properties" || true

# Enable HTTPS on port 8443
if ! grep -q "http-server.https.enabled" "$TRINO_CONFIG_DIR/config.properties"; then
    echo "http-server.https.enabled=true" | sudo tee -a "$TRINO_CONFIG_DIR/config.properties" >/dev/null
fi
if ! grep -q "http-server.https.port" "$TRINO_CONFIG_DIR/config.properties"; then
    echo "http-server.https.port=8443" | sudo tee -a "$TRINO_CONFIG_DIR/config.properties" >/dev/null
fi

# Set discovery URI to HTTPS on 8443
sudo sed -i 's/discovery.uri=https:\/\/localhost:8443/discovery.uri=https:\/\/localhost:8443/g' "$TRINO_CONFIG_DIR/config.properties" || true
sudo sed -i 's/discovery.uri=http:\/\/localhost:8080/discovery.uri=https:\/\/localhost:8443/g' "$TRINO_CONFIG_DIR/config.properties" || true
sudo sed -i 's/discovery.uri=http:\/\/localhost:8400/discovery.uri=https:\/\/localhost:8443/g' "$TRINO_CONFIG_DIR/config.properties" || true

# 3. Create required directories with proper permissions
echo "Creating Trino directories..."
sudo mkdir -p /usr/lib/trino/var /var/lib/trino/data /var/log/trino /var/run/trino 2>/dev/null || true
if id trino >/dev/null 2>&1; then
    sudo chown -R trino:trino /usr/lib/trino/var /var/lib/trino/data /var/log/trino /var/run/trino 2>/dev/null || true
    sudo chmod 755 /usr/lib/trino/var /var/lib/trino/data /var/log/trino /var/run/trino 2>/dev/null || true
else
    echo "WARNING: trino user does not exist, skipping permission changes"
fi

# 4. Ensure Trino service is enabled and started (optional - may not exist in all EMR versions)
echo "Attempting to start Trino service..."
if systemctl list-unit-files | grep -q trino-server; then
    echo "Trino systemd service found, configuring..."

    if sudo systemctl is-enabled trino-server >/dev/null 2>&1; then
        echo "Trino service is already enabled"
    else
        sudo systemctl enable trino-server 2>/dev/null || echo "Could not enable trino-server"
    fi

    # Stop the service first (in case it's in a restart loop)
    sudo systemctl stop trino-server 2>/dev/null || true

    # Wait a moment
    sleep 5

    # Start the service
    sudo systemctl start trino-server 2>/dev/null || echo "Could not start trino-server via systemctl"

    # Check if service started successfully
    sleep 10
    if sudo systemctl is-active --quiet trino-server 2>/dev/null; then
        echo "SUCCESS: Trino server is running"

        # Verify it's listening on port 8443 (HTTPS) or 8400 (HTTP)
        if sudo netstat -tlnp 2>/dev/null | grep -q ':8443.*java'; then
            echo "SUCCESS: Trino is listening on port 8443 (HTTPS)"
        elif sudo netstat -tlnp 2>/dev/null | grep -q ':8400.*java'; then
            echo "SUCCESS: Trino is listening on port 8400 (HTTP)"
        else
            echo "INFO: Checking for Trino process..."
            sudo netstat -tlnp 2>/dev/null | grep java || echo "No Java processes listening"
        fi
    else
        echo "WARNING: Trino server may not have started via systemctl"
        echo "This is not critical - Trino may start via a different mechanism in this EMR version"
    fi
else
    echo "INFO: trino-server systemd service not found"
    echo "Trino may be managed by EMR's application lifecycle instead of systemd"
    echo "This is normal for some EMR versions"
fi

echo "=== Trino Configuration Fix Complete ==="
echo "Trino configuration has been updated if applicable"