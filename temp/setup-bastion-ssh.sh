#!/bin/bash
# Setup SSH key properly on bastion host

echo "Setting up SSH key on bastion host..."

# Create .ssh directory if it doesn't exist
mkdir -p ~/.ssh

# Move key from /tmp to .ssh
if [ -f /tmp/ambari-emr-dev-key.pem ]; then
    mv /tmp/ambari-emr-dev-key.pem ~/.ssh/
    echo "Moved SSH key to ~/.ssh/"
else
    echo "SSH key not found in /tmp/"
    exit 1
fi

# Set correct permissions
chmod 700 ~/.ssh
chmod 600 ~/.ssh/ambari-emr-dev-key.pem

echo "SSH key setup complete!"
echo "You can now use: ssh -i ~/.ssh/ambari-emr-dev-key.pem hadoop@<emr-node-ip>"

# Test key permissions
ls -la ~/.ssh/ambari-emr-dev-key.pem