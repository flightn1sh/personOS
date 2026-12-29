# personOS

A single-user daily planner. The screen shows a voice animation and a bar for each goal. An authenticated HTTP service owns the plan, context and event history. MCP clients and the [Mac companion](clients/macos/README.md) share that service.

## Start locally

Use Python 3.11+ in a fresh checkout. Keep the generated .env private. Use your local IANA time zone for calendar boundaries.

```sh
python3 -m venv .venv
. .venv/bin/activate
pip install -e .
python setup_env.py UTC
set -a
. ./.env
set +a
personOS-api
```

SQLite stores development data in personOS.db. Open [the dashboard](http://127.0.0.1:8765/) and enter PERSONOS_TOKEN from .env once per tab. Add a goal from a shell with the same environment.

```sh
curl -fsS http://127.0.0.1:8765/goals -H "Authorization: Bearer $PERSONOS_TOKEN" \
  -H 'Content-Type: application/json' -d '{"id":"reading","title":"Reading","unit":"pages","period":"week","target":70}'
```

POST /goals replaces the definition for that ID. Unknown activity displays a dash. Goals without positive targets show counts with an empty bar. Periods are day, week (Monday), month and all. Use incremental progress or absolute measurement consistently within each goal. Checking off a task never changes a metric.

## Always-on host

Generate .env once as above, then run `docker compose up -d --build` instead of starting the SQLite service. Compose uses PostgreSQL 16 in a named volume and binds the API to loopback. Use an SSH tunnel or trusted private HTTPS proxy for other devices. Use one API process because ephemeral voice status lives in memory. Back up the database outside Git and test restores in a separate database.

```sh
umask 077
mkdir -p backups
docker compose exec -T db pg_dump -U personOS -Fc personOS > "backups/$(date +%Y%m%d-%H%M%S).dump"
```

## MCP and voice

Configure a stdio client with the absolute path to .venv/bin/personOS-mcp and supply PERSONOS_TOKEN and PERSONOS_API_URL through its environment. Use loopback or a trusted HTTPS endpoint. Any client given the token can read and write all records.

* get_today returns the next action, prioritized tasks, goals, recent activity, context and review. Imported open tasks join the plan each day. Priority 1 comes first.
* add_plan_item, complete_plan_item and save_review manage daily work. Imported checkoffs apply locally for today.
* record_activity and list_events keep notes and metrics. Reuse a stable external ID to correct a reading.
* remember and get_context maintain explicit preferences.

Voice clients POST /voice with a transcript, optional context object and unique external_id. Try “What’s next?” or “How am I doing today?” Unknown phrases become notes. No language model runs inside the API. The Mac handles Chrome launches locally. Authenticated voice state expires after 30 seconds.

Run `python -m unittest discover -s tests` for the API suite. Keep personal configuration, snapshots, and live database files outside this checkout.
