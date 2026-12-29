import sqlite3
import unittest
import httpx
from cloud.backup import sync


class BackupTest(unittest.TestCase):
    def test_restore(self):
        rows=[dict(seq=n,tracker="filter",day=f"{1800+n}-01-01",initial_days=30) for n in range(1,204)]
        def page(req):
            cursor=int(req.url.params["after"])
            return httpx.Response(200,json=rows[cursor:cursor+200])
        with sqlite3.connect(":memory:") as db, httpx.Client(base_url="https://example.org",transport=httpx.MockTransport(page)) as c:
            self.assertEqual(sync(c,db),203)
            self.assertEqual(sync(c,db),203)
            with sqlite3.connect(":memory:") as restored:
                restored.executescript("\n".join(db.iterdump()))
                self.assertEqual(restored.execute("SELECT COUNT(*) FROM completions").fetchone()[0],203)
