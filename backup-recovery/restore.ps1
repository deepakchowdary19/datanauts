param(
    [Parameter(Mandatory = $true)]
    [string]$BackupFile,
    [string]$ProjectDirectory = "C:\Shruti_SJSU\Sem1\OSproject\datanauts",
    [switch]$KeepServicesRunning
)

$ErrorActionPreference = "Stop"

$resolvedBackupFile = [System.IO.Path]::GetFullPath($BackupFile)
if (-not (Test-Path -LiteralPath $resolvedBackupFile -PathType Leaf)) {
    throw "Backup file not found: $resolvedBackupFile"
}
if ((Get-Item -LiteralPath $resolvedBackupFile).Length -eq 0) {
    throw "Backup file is empty: $resolvedBackupFile"
}
if (-not (Test-Path -LiteralPath $ProjectDirectory)) {
    throw "Project directory not found: $ProjectDirectory"
}
$containerBackupFile = "/tmp/restore-$([Guid]::NewGuid().ToString('N')).dump"

Push-Location $ProjectDirectory
try {
    docker compose up -d db
    docker compose exec -T db pg_isready -U postgres -d blood_bank | Out-Null

    if (-not $KeepServicesRunning) {
        docker compose stop api ui 2>$null
    }

    docker cp $resolvedBackupFile "blood-bank-db:$containerBackupFile"

    # --clean removes objects that exist in the target database and --if-exists
    # prevents errors when an object is absent. The database itself is preserved.
    docker compose exec -T db pg_restore `
        -U postgres `
        -d blood_bank `
        --clean `
        --if-exists `
        --no-owner `
        --exit-on-error $containerBackupFile

    docker compose exec -T db rm -f $containerBackupFile | Out-Null

    if (-not $KeepServicesRunning) {
        docker compose start api ui
    }
}
finally {
    Pop-Location
}

Write-Host "Restore completed from: $resolvedBackupFile"
