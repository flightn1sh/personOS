# Interval service pilot

This optional Worker handles only confirmed tracker dates. It does not replace the core, expose the private API or give an assistant automatic access. Keep the local service authoritative until a real client, backup and recovery test pass.

Use a dedicated D1 database. Apply schema.sql, set the database ID and local IANA time zone in a deployment copy of wrangler.jsonc, and provision independent high-entropy TRACKER_TOKEN and BACKUP_TOKEN secrets. Keep credentials out of prompts, URLs and source control. A trusted client can POST /interval with JSON containing tracker to read the forecast. Include day (YYYY-MM-DD) and initial_days to record a confirmed date. Replaying a date is safe.

On the backup host set INTERVAL_ORIGIN to the trusted Worker HTTPS origin, INTERVAL_BACKUP to an absolute path for a new private SQLite file, and BACKUP_TOKEN through a protected service environment. Run python cloud/backup.py periodically. It resumes from the last committed sequence. The copy is readable offline. Preserve independent historical snapshots before resetting a database or changing sources. This is an append-only copy with no automatic failover. Goals, notes, tasks and other datasets are outside this pilot.

Run node cloud/test.mjs with Node 24 for the local SQLite adapter and python -m unittest discover -s tests for the backup replay and restore checks.
