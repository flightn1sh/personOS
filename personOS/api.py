"""Authenticated single-owner HTTP boundary. Local clients share one database."""
import os
import secrets
import time
from datetime import date as Day, datetime, timezone
from pathlib import Path
from typing import Annotated, Literal
from uuid import uuid4
from zoneinfo import ZoneInfo

import uvicorn
from fastapi import Depends, FastAPI, HTTPException, Query
from fastapi.responses import FileResponse, JSONResponse
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from pydantic import AwareDatetime, BaseModel, ConfigDict, Field, JsonValue
from sqlalchemy.exc import IntegrityError

from .store import Store, context, goals, make_engine, plans, stamp

Text = Annotated[str, Field(min_length=1, max_length=4096)]
Key = Annotated[str, Field(min_length=1, max_length=100)]
Number = Annotated[float, Field(allow_inf_nan=False, gt=-1e17, lt=1e17)]


class Input(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)


class Goal(Input):
    id: Key
    title: Text
    unit: Key
    target: Number | None = None
    period: Literal["all", "day", "week", "month"] = "all"


class Event(Input):
    goal_id: Key | None = None
    kind: Key
    title: Text
    source: Key = "manual"
    external_id: Text | None = None
    metadata: dict[str, JsonValue] = Field(default_factory=dict)
    value: Number | None = None
    occurred_at: AwareDatetime | None = None


class Context(Input):
    key: Key
    value: Text


class Plan(Input):
    date: Day | None = None
    goal_id: Key | None = None
    title: Text
    priority: int = Field(default=2, ge=1, le=3)


class Review(Input):
    date: Day | None = None
    notes: Text


class VoiceState(Input):
    state: Literal["idle", "listening", "thinking", "speaking"]


class Voice(Input):
    transcript: Text
    context: dict[str, JsonValue] = Field(default_factory=dict)
    external_id: Text | None = None


def create_app(url=None, token=None, tz=None, clock=None):
    secret = token or os.getenv("PERSONOS_TOKEN")
    if not secret or len(secret) < 24 or not secret.isascii():
        raise RuntimeError("Set PERSONOS_TOKEN to a random ASCII value of at least 24 characters.")
    engine = make_engine(url or os.getenv("PERSONOS_DATABASE_URL", "sqlite:///personOS.db"))
    zone = ZoneInfo(tz or os.getenv("PERSONOS_TIMEZONE", "UTC"))
    app = FastAPI(docs_url=None, redoc_url=None, openapi_url=None)
    app.state.engine = engine

    @app.middleware("http")
    async def private(request, call_next):
        response = await call_next(request)
        response.headers["Cache-Control"] = "no-store"
        response.headers["X-Frame-Options"] = "DENY"
        return response

    @app.exception_handler(IntegrityError)
    async def conflict(request, exc):
        return JSONResponse({"detail": "Record conflict. Check the goal ID."}, status_code=409)

    def authenticate(auth: HTTPAuthorizationCredentials | None = Depends(HTTPBearer(auto_error=False))):
        if not auth or not secrets.compare_digest(auth.credentials.encode(), secret.encode()):
            raise HTTPException(401, "Bearer token required", headers={"WWW-Authenticate": "Bearer"})

    def connect(_=Depends(authenticate)):
        with engine.begin() as conn:
            yield Store(conn, zone, clock() if clock else datetime.now(timezone.utc))

    @app.get("/")
    def dashboard():
        return FileResponse(Path(__file__).parent / "dashboard" / "index.html")

    @app.get("/health")
    def health():
        return {"status": "ok"}

    @app.get("/today")
    def today(date: Day | None = None, db: Store = Depends(connect, scope="function")):
        return db.today(date)

    @app.get("/goals")
    def list_goals(db: Store = Depends(connect, scope="function")):
        return db.goal_list(db.day)

    @app.post("/goals")
    def set_goal(goal: Goal, db: Store = Depends(connect, scope="function")):
        return db.upsert(goals, ["id"], goal.model_dump())

    @app.get("/events")
    def list_events(kind: str | None = None, goal_id: str | None = None,
                    limit: int = Query(50, ge=1, le=1000), db: Store = Depends(connect, scope="function")):
        return db.event_list(goal_id, kind, limit)

    @app.post("/events")
    def record(event: Event, db: Store = Depends(connect, scope="function")):
        if event.source in ("plan", "review", "voice"):
            raise HTTPException(422, "Reserved event source")
        return db.event(**event.model_dump())

    @app.get("/context")
    def read_context(db: Store = Depends(connect, scope="function")):
        return db.context()

    @app.post("/context")
    def remember(item: Context, db: Store = Depends(connect, scope="function")):
        db.event(title=item.key, kind="context", source="memory", metadata={"value": item.value})
        return db.upsert(context, ["key"], item.model_dump())

    @app.post("/plan")
    def schedule(item: Plan, db: Store = Depends(connect, scope="function")):
        data = dict(item.model_dump(), date=(item.date or db.day).isoformat(),
                    id=uuid4().hex, done=False, created_at=stamp(db.now))
        db.conn.execute(plans.insert().values(**data))
        return data

    @app.post("/plan/{ident}/complete")
    def complete(ident: str, db: Store = Depends(connect, scope="function")):
        item = db.complete(ident)
        if not item:
            raise HTTPException(404, "Plan item not found")
        return item

    @app.post("/review")
    def review(item: Review, db: Store = Depends(connect, scope="function")):
        day = item.date or db.day
        return db.event(kind="review", source="review", external_id=day.isoformat(),
                        occurred_at=db.now if day == db.day else datetime.combine(
                            day, datetime.min.time(), tzinfo=zone), title=item.notes)

    # Transient signal for the local dashboard. It is never logged or persisted.
    app.state.voice = ("idle", 0)

    @app.get("/voice/state")
    def voice_state(_=Depends(authenticate)):
        state, expiry = app.state.voice
        return {"state": state if time.monotonic() < expiry else "idle"}

    @app.post("/voice/state")
    def set_state(item: VoiceState, _=Depends(authenticate)):
        app.state.voice = (item.state, time.monotonic() + 30)
        return item

    @app.post("/voice")
    def voice(item: Voice, db: Store = Depends(connect, scope="function")):
        query = item.transcript.lower().rstrip(".?!")
        if query in ("what's next", "what is next", "what should i do", "what should i do now",
                     "what should i do today", "what should i be doing right now", "today", "next"):
            next_item = db.today()["next"]
            reply = "Next up: " + next_item["title"] if next_item else "Your plan is clear for today."
        elif query in ("review", "how am i doing", "how am i doing today", "daily review"):
            items = db.plan(db.day)
            reply = f"You've completed {sum(i['done'] for i in items)} of {len(items)} items today."
        elif query.startswith("what do you remember about "):
            key = query.removeprefix("what do you remember about ").strip()
            reply = next((v for k, v in db.context().items() if k.casefold() == key),
                         "I don't have a saved entry for that yet.")
        else:
            db.event(kind="note", title=item.transcript, metadata=item.context,
                     source="voice", external_id=item.external_id)
            reply = "Saved that as a note."
        return {"reply": reply}

    return app


def main():
    uvicorn.run(create_app(), host=os.getenv("PERSONOS_HOST", "127.0.0.1"),
                port=int(os.getenv("PERSONOS_PORT", "8765")), access_log=False)


if __name__ == "__main__":
    main()
