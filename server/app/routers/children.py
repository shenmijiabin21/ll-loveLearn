import uuid
from datetime import date
from typing import Any, Optional

from fastapi import APIRouter, Depends
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from ..database import get_db
from ..deps import (
    ensure_child_access,
    get_current_user,
    is_admin,
    load_child,
)
from ..models import ROLE_STUDENT, Child, Journal, User
from ..schemas import (
    ChildOut,
    ChildSummaryOut,
    ResetIn,
    ResetOut,
    SummaryRecentOut,
)
from ..stats import VERDICTS, answers, kind, records, tally, verdict

router = APIRouter(prefix="/children", tags=["children"])

RECENT_LIMIT = 20


@router.get("", response_model=list[ChildOut])
async def list_children(
    user: User = Depends(get_current_user), db: AsyncSession = Depends(get_db)
):
    stmt = select(Child)
    if not is_admin(user):
        if user.role_or_default == ROLE_STUDENT:
            stmt = stmt.where(Child.student_user_id == user.id)
        else:
            stmt = stmt.where(Child.user_id == user.id)
    children = list(await db.scalars(stmt.order_by(Child.created_at)))
    # 一次性取学生账号名，供家长端显示「学生账号 xxx」
    student_ids = {c.student_user_id for c in children if c.student_user_id}
    usernames: dict[uuid.UUID, str] = {}
    if student_ids:
        rows = await db.execute(
            select(User.id, User.username).where(User.id.in_(student_ids))
        )
        usernames = {row[0]: row[1] for row in rows}
    return [
        ChildOut(
            id=c.id,
            name=c.name,
            student_user_id=c.student_user_id,
            student_username=usernames.get(c.student_user_id)
            if c.student_user_id
            else None,
        )
        for c in children
    ]


def _today() -> str:
    # 服务器本地日期，与客户端 date 字段同为 YYYY-MM-DD
    return date.today().isoformat()


@router.get("/{child_id}/summary", response_model=ChildSummaryOut)
async def child_summary(
    child_id: str,
    user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    child = await load_child(child_id, db)
    ensure_child_access(child, user)

    journal = await db.scalar(select(Journal).where(Journal.child_id == child.id))
    items = records(journal.payload if journal is not None else None)

    totals = {name: 0 for name in VERDICTS}
    total_questions = 0
    days: set[str] = set()
    for record in items:
        counts = tally(record)
        total_questions += counts["total"]
        for name in VERDICTS:
            totals[name] += counts[name]
        day = record.get("date")
        if isinstance(day, str) and day:
            days.add(day)

    ordered = sorted(
        items, key=lambda item: str(item.get("date") or ""), reverse=True
    )
    recent = []
    for record in ordered[:RECENT_LIMIT]:
        counts = tally(record)
        recent.append(
            SummaryRecentOut(
                date=str(record.get("date") or ""),
                kind=kind(record),
                total=counts["total"],
                correct=counts["correct"],
                pending=counts["pending"],
            )
        )

    student_username = None
    if child.student_user_id is not None:
        student_username = await db.scalar(
            select(User.username).where(User.id == child.student_user_id)
        )

    return ChildSummaryOut(
        child_id=child.id,
        child_name=child.name,
        student_username=student_username,
        practice_days=len(days),
        total_questions=total_questions,
        correct=totals["correct"],
        wrong=totals["wrong"],
        blank=totals["blank"],
        pending=totals["pending"],
        recent=recent,
    )


@router.post("/{child_id}/reset", response_model=ResetOut)
async def reset_child(
    child_id: str,
    body: ResetIn,
    user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    child = await load_child(child_id, db)
    ensure_child_access(child, user)

    journal = await db.scalar(
        select(Journal).where(Journal.child_id == child.id).with_for_update()
    )
    if journal is None:
        return ResetOut(ok=True, scope=body.scope)

    if body.scope == "all":
        await db.delete(journal)
        await db.commit()
        return ResetOut(ok=True, scope=body.scope)

    payload = dict(journal.payload) if isinstance(journal.payload, dict) else {}
    history = payload.get("history")
    # 优先用客户端本地日期：服务器时区与用户所在时区不一致时，
    # 按服务端日期会清错一天（例如北京时间 08:00 前服务器仍是前一天）。
    today = body.date or _today()
    if isinstance(history, list):
        payload["history"] = [
            item
            for item in history
            if not (isinstance(item, dict) and item.get("date") == today)
        ]
    else:
        payload["history"] = []
    payload["draft"] = None
    journal.payload = payload
    journal.revision = (journal.revision or 0) + 1
    await db.commit()
    return ResetOut(ok=True, scope=body.scope)
