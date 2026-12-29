"""Pull immutable interval records into a private SQLite file on Linux."""
import os
from pathlib import Path
import sqlite3
from urllib.parse import urlsplit

import httpx


def sync(client, db):
    db.executescript(Path(__file__).with_name("schema.sql").read_text())
    cursor = db.execute("SELECT COALESCE(MAX(seq),0) FROM completions").fetchone()[0]
    while True:
        rows = client.get("/export", params={"after":cursor}).raise_for_status().json()
        if not isinstance(rows,list) or len(rows)>200:
            raise ValueError("Unexpected export page")
        with db:
            for row in rows:
                if type(row["seq"]) is not int or row["seq"] <= cursor:
                    raise ValueError("Non-increasing sequence")
                db.execute("INSERT INTO completions(seq,tracker,day,initial_days) VALUES (:seq,:tracker,:day,:initial_days)",row)
                cursor=row["seq"]
        if len(rows)<200:
            return cursor


if __name__=="__main__":
    os.umask(0o077)
    url=urlsplit(os.environ["INTERVAL_ORIGIN"])
    if url.scheme!="https" or not url.hostname or url.username or url.password or url.path not in ("","/") or url.query or url.fragment:
        raise SystemExit("Set a trusted HTTPS origin")
    path=Path(os.environ["INTERVAL_BACKUP"])
    if path.is_symlink() or (path.exists() and path.stat().st_mode & 0o077):
        raise SystemExit("Choose a private backup file")
    with httpx.Client(base_url=url.geturl(),trust_env=False,follow_redirects=False,
                      headers={"Authorization":"Bearer "+os.environ["BACKUP_TOKEN"]}) as client:
        with sqlite3.connect(path) as db:
            print("Last saved sequence",sync(client,db))
