#!/bin/bash

# Enhanced EMR Log Analysis for Linux/WSL
# Analyzes both compressed and uncompressed EMR logs for subtle failure patterns

LOG_DIR="${1:-./emr-failure-logs}"

echo "=================================================="
echo "ENHANCED EMR LOG ANALYSIS - SUBTLE ISSUES"
echo "=================================================="
echo ""

if [[ ! -d "$LOG_DIR" ]]; then
    echo "ERROR: Log directory not found: $LOG_DIR"
    exit 1
fi

echo "Scanning for subtle issues and patterns in: $LOG_DIR"
echo ""

# Function to read files (handles both .gz and regular files)
read_log_file() {
    local file="$1"
    if [[ "$file" == *.gz ]]; then
        zcat "$file" 2>/dev/null || gunzip -c "$file" 2>/dev/null
    else
        cat "$file" 2>/dev/null
    fi
}

# Suspicious patterns to look for
declare -A PATTERNS=(
    ["timeout|timed out"]="Timeout issues"
    ["connection refused|connection failed|unable to connect"]="Connection failures"
    ["not found|no such file|cannot find"]="Missing files/resources"
    ["permission denied|access denied|unauthorized"]="Permission issues"
    ["out of space|disk full|no space left"]="Disk space issues"
    ["out of memory|killed|oom"]="Memory issues"
    ["exit code [1-9]|returned [1-9]|failed with code"]="Non-zero exit codes"
    ["warning|warn"]="Warnings that might indicate issues"
    ["retry|retrying|attempt"]="Retry attempts (might indicate unstable connections)"
    ["interrupted|killed|terminated"]="Process interruptions"
    ["invalid|malformed|corrupt"]="Data/config issues"
    ["unable to start|failed to start|startup failed"]="Service startup failures"
)

ISSUES_FOUND=()

echo "=== SCANNING ALL LOG FILES ==="
find "$LOG_DIR" -type f \( -name "*stderr*" -o -name "*stdout*" -o -name "*log*" \) | while read -r file; do
    relative_path="${file#$LOG_DIR/}"
    echo "Analyzing: $relative_path"

    content=$(read_log_file "$file")

    if [[ -n "$content" ]]; then
        # Check for patterns
        for pattern in "${!PATTERNS[@]}"; do
            description="${PATTERNS[$pattern]}"
            matches=$(echo "$content" | grep -iE "$pattern" | wc -l)

            if [[ $matches -gt 0 ]]; then
                echo "  [ISSUE] $description: $matches matches"
                echo "$content" | grep -iE "$pattern" | head -3 | while read -r match; do
                    echo "    Context: $match"
                done
                echo ""
            fi
        done

        # Check for success indicators
        if echo "$content" | grep -iE "success|completed|finished|done|\[OK\]" >/dev/null; then
            echo "  [INFO] Contains success indicators"
        fi

        # Check if file is empty
        if [[ -z "$(echo "$content" | tr -d '[:space:]')" ]]; then
            echo "  [WARNING] File is empty"
        fi
    else
        echo "  [WARNING] Could not read file or file is empty"
    fi
    echo ""
done

echo ""
echo "=== BOOTSTRAP SCRIPT STATUS CHECK ==="
if [[ -d "$LOG_DIR/bootstrap-actions" ]]; then
    find "$LOG_DIR/bootstrap-actions" -mindepth 1 -maxdepth 1 -type d | sort | while read -r dir; do
        action_num=$(basename "$dir")
        echo "Bootstrap Action $action_num:"

        # Check stderr
        stderr_files=$(find "$dir" -name "*stderr*" -type f)
        if [[ -n "$stderr_files" ]]; then
            for stderr_file in $stderr_files; do
                stderr_content=$(read_log_file "$stderr_file")
                if [[ -n "$(echo "$stderr_content" | tr -d '[:space:]')" ]]; then
                    echo "  [ERROR] Has stderr content:"
                    echo "$stderr_content" | head -5 | sed 's/^/    /'
                else
                    echo "  [OK] No stderr content"
                fi
            done
        fi

        # Check stdout
        stdout_files=$(find "$dir" -name "*stdout*" -type f)
        if [[ -n "$stdout_files" ]]; then
            for stdout_file in $stdout_files; do
                stdout_content=$(read_log_file "$stdout_file")
                if [[ -n "$stdout_content" ]]; then
                    echo "  Last output lines:"
                    echo "$stdout_content" | tail -3 | sed 's/^/    /'

                    # Check if script completed
                    if echo "$stdout_content" | grep -iE "success|completed|finished|done|\[OK\]" >/dev/null; then
                        echo "  [OK] Contains completion indicators"
                    else
                        echo "  [WARNING] No clear completion indicators"
                    fi
                else
                    echo "  [WARNING] No stdout content"
                fi
            done
        fi
        echo ""
    done
else
    echo "No bootstrap action directories found"
fi

echo ""
echo "=== PROVISION-NODE APPLICATION LOGS ==="
if [[ -d "$LOG_DIR/provision-node" ]]; then
    find "$LOG_DIR/provision-node" -name "*stderr*" -type f | while read -r file; do
        relative_path="${file#$LOG_DIR/}"
        echo "File: $relative_path"
        content=$(read_log_file "$file")
        if [[ -n "$(echo "$content" | tr -d '[:space:]')" ]]; then
            echo "$content" | head -10
        else
            echo "[Empty or no errors]"
        fi
        echo ""
    done
else
    echo "No provision-node logs found"
fi

echo ""
echo "=================================================="
echo "ENHANCED ANALYSIS COMPLETED"
echo "=================================================="