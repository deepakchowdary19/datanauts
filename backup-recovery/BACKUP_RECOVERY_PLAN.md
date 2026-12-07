# Backup and Recovery Plan

## Project-specific database assessment

This project is PostgreSQL-based, despite the requested reference to MySQL tools:

- `docker-compose.yml` runs `postgres:16-alpine`.
- The API uses the Node `pg` driver.
- The documented commands use `psql`.
- The database contains PostgreSQL functions, triggers, views, `BIGSERIAL`, `TIMESTAMPTZ`, and PL/pgSQL.

Therefore, `mysqldump` is not compatible with this project. The operational equivalents are `pg_dump` for backup and `pg_restore` for recovery.

## Backup strategy

1. Create a nightly full logical backup in PostgreSQL custom format.
2. Retain at least 14 daily backups and 8 weekly backups.
3. Store a second copy outside the Docker host or workstation.
4. Protect backup files because they contain donor, patient, hospital, and request data.
5. Record the backup timestamp, file size, SHA-256 hash, and success/failure status.
6. Test a restore monthly in a disposable PostgreSQL environment.
7. Before a schema migration or destructive maintenance, create an on-demand backup.

The scripts use the existing Docker Compose database service and the credentials currently defined in `docker-compose.yml`. For production, move credentials to a protected environment or Docker secret rather than keeping them in the compose file.

## Create a backup

From PowerShell:

```powershell
Set-Location C:\Shruti_SJSU\Sem1\OSproject\datanauts
& .\outputs\backup-recovery\backup.ps1 -BackupDirectory .\backups -Verify
```

The script creates:

- `blood_bank-YYYYMMDD-HHmmss.dump`: compressed custom-format full backup.
- `blood_bank-YYYYMMDD-HHmmss.manifest.txt`: object manifest generated from the dump.

The backup includes schema, table data, sequences, views, functions, triggers, and large objects. It does not include Docker volumes or application source code; those should be protected separately through source control and infrastructure backups.

## Restore a backup

Restoration replaces database objects and data in the existing `blood_bank` database. Stop the API and UI during the restore to prevent writes:

```powershell
Set-Location C:\Shruti_SJSU\Sem1\OSproject\datanauts
& .\outputs\backup-recovery\restore.ps1 -BackupFile .\backups\blood_bank-20261206-020000.dump
```

The restore script:

1. Starts the database service if needed.
2. Stops API/UI services unless `-KeepServicesRunning` is supplied.
3. Uses `pg_restore --clean --if-exists --no-owner --exit-on-error`.
4. Starts API/UI again after a successful restore.

After recovery, verify:

```powershell
docker compose exec -T db psql -U postgres -d blood_bank -c "SELECT COUNT(*) AS hospitals FROM hospitals; SELECT COUNT(*) AS blood_units FROM blood_units; SELECT COUNT(*) AS requests FROM blood_requests;"
docker compose exec -T db psql -U postgres -d blood_bank -c "SELECT 1 AS database_reachable;"
Invoke-WebRequest http://localhost:4000/api/health
```

If the restore fails, inspect the first reported error, keep the services stopped, and restore the previous known-good backup. Do not run `docker compose down -v` as part of normal recovery because it deletes the PostgreSQL Docker volume.

## Recovery objectives

- Recovery Point Objective (RPO): 24 hours with nightly backups; reduce to 1 hour if the business requires lower data loss.
- Recovery Time Objective (RTO): approximately 15–30 minutes for a local Docker restore, excluding investigation and validation.

## MySQL note

If the application is later migrated to MySQL, the conceptual commands would be `mysqldump --single-transaction --routines --triggers ... > backup.sql` and `mysql ... < backup.sql`. Those commands must not be used against the current PostgreSQL database.
