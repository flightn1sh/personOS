"""Every input, including imported activity, uses the same single-owner timeline."""
from datetime import datetime, time, timedelta, timezone
from uuid import uuid4
from zoneinfo import ZoneInfo

import sqlalchemy as sa
from sqlalchemy.dialects import postgresql, sqlite
from sqlalchemy.pool import StaticPool

schema = sa.MetaData()
goals = sa.Table("goals", schema,
    sa.Column("id", sa.String(100), primary_key=True),
    sa.Column("title", sa.Text, nullable=False),
    sa.Column("unit", sa.Text, nullable=False),
    sa.Column("target", sa.Numeric(24, 6)),
    sa.Column("period", sa.Text, nullable=False))
events = sa.Table("events", schema,
    sa.Column("id", sa.Text, primary_key=True),
    sa.Column("goal_id", sa.ForeignKey("goals.id")),
    sa.Column("kind", sa.Text, nullable=False),
    sa.Column("title", sa.Text, nullable=False),
    sa.Column("source", sa.Text, nullable=False),
    sa.Column("external_id", sa.Text),
    sa.Column("value", sa.Numeric(24, 6)),
    sa.Column("occurred_at", sa.Text, nullable=False, index=True),
    sa.Column("metadata", sa.JSON, nullable=False),
    sa.UniqueConstraint("source", "external_id"))
plans = sa.Table("plans", schema,
    sa.Column("id", sa.Text, primary_key=True),
    sa.Column("date", sa.Text, nullable=False, index=True),
    sa.Column("title", sa.Text, nullable=False),
    sa.Column("goal_id", sa.ForeignKey("goals.id")),
    sa.Column("priority", sa.Integer, nullable=False),
    sa.Column("done", sa.Boolean, nullable=False),
    sa.Column("created_at", sa.Text, nullable=False))
context = sa.Table("context", schema,
    sa.Column("key", sa.Text, primary_key=True),
    sa.Column("value", sa.Text, nullable=False))


def stamp(dt):
    return dt.astimezone(timezone.utc).isoformat(timespec="microseconds")


def make_engine(url):
    if url.startswith("postgresql://"):
        url = url.replace("postgresql://", "postgresql+psycopg://", 1)
    options = {"pool_pre_ping": True, "hide_parameters": True}
    if url in ("sqlite://", "sqlite:///:memory:"):
        options.update(poolclass=StaticPool, connect_args={"check_same_thread": False})
    engine = sa.create_engine(url, **options)
    if engine.dialect.name == "sqlite":
        @sa.event.listens_for(engine, "connect")
        def enable_fk(conn, record):
            conn.execute("PRAGMA foreign_keys=ON")
    schema.create_all(engine)
    return engine


class Store:
    def __init__(self, conn, zone: ZoneInfo, now: datetime):
        self.conn = conn
        self.insert = postgresql.insert if conn.dialect.name == "postgresql" else sqlite.insert
        self.zone = zone
        self.now = now
        self.day = now.astimezone(zone).date()

    def upsert(self, table, keys, data):
        statement = self.insert(table).values(**data)
        changed = {k: v for k, v in data.items() if k not in keys and k != "id"}
        query = statement.on_conflict_do_update(index_elements=keys, set_=changed)
        return dict(self.conn.execute(query.returning(table)).mappings().one())

    def event(self, *, title, kind, source="manual", occurred_at=None, metadata=None,
              external_id=None, value=None, goal_id=None):
        return self.upsert(events, ["source", "external_id"], dict(
            id=uuid4().hex, title=title, kind=kind, source=source,
            occurred_at=stamp(occurred_at or self.now), metadata=metadata or {},
            goal_id=goal_id, value=value, external_id=external_id))

    def event_list(self, goal_id=None, kind=None, limit=50, start=None, end=None):
        query = sa.select(events)
        if goal_id:
            query = query.where(events.c.goal_id == goal_id)
        if kind:
            query = query.where(events.c.kind == kind)
        if start:
            query = query.where(events.c.occurred_at >= start)
        if end:
            query = query.where(events.c.occurred_at < end)
        query = query.order_by(events.c.occurred_at.desc(), events.c.id).limit(limit)
        return [dict(r) for r in self.conn.execute(query).mappings()]

    def midnight(self, day):
        return stamp(datetime.combine(day, time.min, tzinfo=self.zone))

    def goal_list(self, day):
        result = []
        starts = {"day": day, "week": day - timedelta(days=day.weekday()), "month": day.replace(day=1)}
        for row in self.conn.execute(sa.select(goals).order_by(goals.c.id)).mappings():
            filters = [events.c.goal_id == row["id"], events.c.value.is_not(None),
                       events.c.kind.in_(("progress", "measurement")),
                       events.c.occurred_at < self.midnight(day + timedelta(days=1)),
                       events.c.occurred_at <= stamp(self.now)]
            if row["period"] in starts:
                filters.append(events.c.occurred_at >= self.midnight(starts[row["period"]]))
            latest = self.conn.execute(sa.select(events).where(*filters)
                .order_by(events.c.occurred_at.desc(), events.c.id).limit(1)).mappings().first()
            progress = None
            if latest:
                progress = latest["value"]
                if latest["kind"] == "progress":
                    progress = self.conn.scalar(sa.select(sa.func.sum(events.c.value)).where(
                        *filters, events.c.kind == "progress"))
            result.append({**row, "progress": progress,
                           "as_of": latest["occurred_at"] if latest else None})
        return result

    def context(self):
        return dict(self.conn.execute(sa.select(context)).all())

    def plan(self, day):
        rows = self.conn.execute(sa.select(plans).where(plans.c.date == day.isoformat())
                                 .order_by(plans.c.created_at, plans.c.id)).mappings()
        items = [dict(r) for r in rows]
        # The source remains authoritative. Locally hiding a task never writes
        # to the source or implies completion on another day.
        if day == self.day:
            hidden = {e["external_id"] for e in self.event_list(kind="task_checked",
                      start=self.midnight(day), end=self.midnight(day + timedelta(days=1)), limit=None)}
            for e in self.event_list(kind="task", limit=None):
                meta = e["metadata"]
                if meta.get("status") in ("done", "completed", "cancelled", "archived"):
                    continue
                if meta.get("date") and str(meta["date"]) > day.isoformat():
                    continue
                ident = "task-" + e["id"]
                priority = meta.get("priority", 2)
                items.append(dict(id=ident, date=day.isoformat(), title=e["title"],
                    goal_id=e["goal_id"], priority=priority if priority in (1, 2, 3) else 2,
                    done=day.isoformat() + "/" + ident in hidden, source=e["source"]))
        return sorted(items, key=lambda i: (i["done"], i["priority"]))

    def complete(self, ident):
        if ident.startswith("task-"):
            item = next((i for i in self.plan(self.day) if i["id"] == ident), None)
            if item and not item["done"]:
                self.event(title=item["title"], goal_id=item["goal_id"], kind="task_checked",
                           source="plan", external_id=self.day.isoformat() + "/" + ident)
                item["done"] = True
            return item
        row = self.conn.execute(sa.update(plans).where(plans.c.id == ident, plans.c.done.is_(False))
                                .values(done=True).returning(plans)).mappings().first()
        if row:
            self.event(title=row["title"], goal_id=row["goal_id"], kind="completed",
                       source="plan", external_id=ident)
        else:
            row = self.conn.execute(sa.select(plans).where(plans.c.id == ident)).mappings().first()
        return dict(row) if row else None

    def today(self, day=None):
        day = day or self.day
        items = self.plan(day)
        notes = self.conn.scalar(sa.select(events.c.title).where(events.c.source == "review",
            events.c.external_id == day.isoformat(), events.c.kind == "review"))
        return dict(date=day.isoformat(), goals=self.goal_list(day), plan=items,
            next=next((i for i in items if not i["done"]), None), context=self.context(),
            review=notes, events=self.event_list(start=self.midnight(day),
            end=self.midnight(day + timedelta(days=1)), limit=100))
