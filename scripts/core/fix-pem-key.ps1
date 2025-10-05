# Quick PEM Key Format Fixer
# This script fixes the PEM key format to work with SSH

$KeyFile = "ambari-emr-dev-key.pem"

Write-Host "Fixing PEM key format..." -ForegroundColor Yellow

if (-not (Test-Path $KeyFile)) {
    Write-Host "ERROR: Key file not found: $KeyFile" -ForegroundColor Red
    exit 1
}

# Read the key
$KeyContent = Get-Content $KeyFile -Raw

# Check if already has line breaks
$LineCount = ($KeyContent -split "`n").Count
if ($LineCount -gt 5) {
    Write-Host "Key already has proper format ($LineCount lines)" -ForegroundColor Green
    exit 0
}

Write-Host "Key is on one line, fixing..." -ForegroundColor Yellow

# Remove all newlines
$KeyContent = $KeyContent -replace "`r`n", "" -replace "`n", "" -replace "`r", ""

# Extract the key data
if ($KeyContent -match '-----BEGIN RSA PRIVATE KEY-----(.*?)-----END RSA PRIVATE KEY-----') {
    $KeyData = $Matches[1]

    # Split into 64-character lines
    $Lines = @()
    for ($i = 0; $i -lt $KeyData.Length; $i += 64) {
        $Length = [Math]::Min(64, $KeyData.Length - $i)
        $Lines += $KeyData.Substring($i, $Length)
    }

    # Reconstruct with proper format
    $FormattedKey = "-----BEGIN RSA PRIVATE KEY-----`n"
    $FormattedKey += ($Lines -join "`n")
    $FormattedKey += "`n-----END RSA PRIVATE KEY-----`n"

    # Create temp file
    $TempFile = "ambari-emr-dev-key-temp.pem"
    $FormattedKey | Out-File -FilePath $TempFile -Encoding ASCII -NoNewline -Force

    # Remove old file and rename
    Remove-Item $KeyFile -Force
    Rename-Item $TempFile $KeyFile

    Write-Host "SUCCESS: Key format fixed!" -ForegroundColor Green
    Write-Host "Key now has $($Lines.Count + 2) lines" -ForegroundColor Green
    Write-Host ""
    Write-Host "You can now SSH:" -ForegroundColor Cyan
    Write-Host "  ssh -i $KeyFile ec2-user@54.255.114.125" -ForegroundColor Yellow

} else {
    Write-Host "ERROR: Could not parse key format" -ForegroundColor Red
    exit 1
}
