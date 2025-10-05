#!/bin/bash
# Helper script to create PowerShell scripts without BOM encoding issues
# Usage: ./create-clean-script.sh script-name.ps1

if [ $# -eq 0 ]; then
    echo "Usage: $0 script-name.ps1"
    exit 1
fi

SCRIPT_NAME="$1"

echo "Creating clean PowerShell script: $SCRIPT_NAME"
echo "Enter your PowerShell code (press Ctrl+D when done):"

# Read input and write directly to file (no BOM)
cat > "$SCRIPT_NAME"

echo "Script created successfully with clean encoding (no BOM)"
echo "File can be executed directly in PowerShell"

# Show encoding verification
echo "Encoding verification:"
head -1 "$SCRIPT_NAME" | hexdump -C | head -1
