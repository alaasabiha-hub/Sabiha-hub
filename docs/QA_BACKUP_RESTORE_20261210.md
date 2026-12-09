# QA Backup and Restore Evidence — 10 Dec 2026

This backup covers the isolated hosted QA project `aspijgoujajgyfgvdcav` only. Production, `main`, ETA, and live payment providers were not changed or used.

## Backup artifact

- Encrypted archive: `Sabiha_Hub_Final_Delivery/Backups/QA/20261210_001505/qa_backup.tar.enc`
- SHA-256: `789a467296c04e93352576a3632e36133ec0bac71e02edff1cd67ed478d48305`
- Encryption: AES-256-CBC with PBKDF2-HMAC-SHA256 (310,000 iterations) and a random salt.
- The passphrase is stored separately outside the delivery folder at `~/.config/sabiha-hub/qa-restore-20261210.passphrase` (owner-only file permissions on a FileVault-protected Mac). It is not committed or included in the ZIP.
- Temporary plaintext staging is outside the delivery folder at `~/.config/sabiha-hub/qa-backup-staging-20261210`, restricted to the owner and protected by FileVault. Keep it private; the distributable artifact is the encrypted archive.

## Captured data

- Database: a custom-format logical `pg_dump` from the hosted QA database. The dump was created during the prior Terminal run on 9 Dec, around 23:19 Dubai time; the database password was typed into the hidden prompt and was not saved by the script. The database archive is 6,989,663 bytes, SHA-256 `03bb0a7a124253485bf6a9e3885e9274eb0fae0edfb128c4efd4a03c39bae8e0`.
- Current database comparison: the live QA database still reports 11 invoices, with one `SH-INV-000011`; its latest invoice issue time is 9 Dec 2026 10:10:44 UTC. The restored dump contains the same invoice count and invoice. This comparison checks invoice state, not every row in the database.
- Storage metadata: 11 buckets and one object at capture time `2026-12-09T20:17:13.791220Z`; the other ten buckets were empty. Bucket privacy, size limits, and MIME allow-lists are recorded in the encrypted manifest.
- The sole object is in a public QA bucket and was fetched from its public object endpoint. Its SHA-256 in the archive manifest is `23e2b13abd90bb71559be55de17deb9375fe7dc78fb3b3260092838241a109e4`. No service-role key was used or saved.

## Verification

1. Docker 29.10.1 was healthy; the QA database accepted the existing connection and `pg_dump` completed.
2. The encrypted archive decrypted and listed successfully. The database custom-format catalog was readable by `pg_restore`; the database SHA-256 and the Storage object SHA-256 matched after decrypting the archive.
3. The database dump was restored with `pg_restore` into a fresh, disposable Supabase PostgreSQL 17 container. The restored database contained 11 schemas, 454 tables, and 6 extensions. It contained one `SH-INV-000011` invoice, one posting, and one payment part; it also contained 11 Storage bucket records and one Storage object record. The disposable container was removed after the checks.
4. The restore drill covered the database snapshot. Storage bytes were extracted from the encrypted archive and checksum-verified locally; no separate upload into a new Storage service was performed in this run.

## Scope limits

This is a logical database dump plus current Storage bucket settings and current object bytes. It is not a Supabase provider-managed snapshot. It does not include provider dashboard settings, SMTP/redirect configuration, Edge Function secrets, billing configuration, or production data. Take a separate pre-release backup if QA changes before handoff. The database dump and Storage inventory were captured about 58 minutes apart, so this is not a cross-service point-in-time snapshot.
