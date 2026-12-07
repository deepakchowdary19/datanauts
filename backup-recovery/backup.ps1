param(
    [string]$BackupDirectory = ".\backups",
    [string]$ProjectDirectory = "C:\Shruti_SJSU\Sem1\OSproject\datanauts",
    [switch]$Verify
)

$ErrorActionPreference = "Stop"

if (-not (Test-Path -LiteralPath $ProjectDirectory)) {
    throw "Project directory not found: $ProjectDirectory"
}

$resolvedBackupDirectory = [System.IO.Path]::GetFullPath($BackupDirectory)
New-Item -ItemType Directory -Force -Path $resolvedBackupDirectory | Out-Null

$stamp = Get-Date -Format "yyyyMMdd-HHmmss"
$dumpPath = Join-Path $resolvedBackupDirectory "blood_bank-$stamp.dump"
$manifestPath = Join-Path $resolvedBackupDirectory "blood_bank-$stamp.manifest.txt"
$containerDumpPath = "/tmp/blood_bank-$stamp.dump"

Push-Location $ProjectDirectory
try {
    # PostgreSQL custom format is compressed and can be restored selectively with pg_restore.
    docker compose exec -T db pg_dump `
        -U postgres `
        -d blood_bank `
        --format=custom `
        --compress=9 `
        --blobs `
        --file=$containerDumpPath

    docker cp "blood-bank-db:$containerDumpPath" $dumpPath

    if ((Get-Item -LiteralPath $dumpPath).Length -eq 0) {
        throw "Backup file is empty: $dumpPath"
    }

    docker compose exec -T db pg_restore `
        -U postgres `
        -d blood_bank `
        --list $containerDumpPath > $manifestPath

    if ($Verify) {
        docker compose exec -T db pg_restore `
            -U postgres `
            -d blood_bank `
            --list $containerDumpPath | Out-Null
    }

    docker compose exec -T db rm -f $containerDumpPath | Out-Null
}
finally {
    Pop-Location
}

Write-Host "Backup created: $dumpPath"
Write-Host "Manifest created: $manifestPath"
