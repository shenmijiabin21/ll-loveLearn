"""家长端学习统计：按练习、按词语、按单字三层汇总，并可下钻到每次笔迹。

只读 journal payload，不改任何数据；判定规则与客户端一致（见 app/stats.py）。
"""

import uuid
from datetime import date
from typing import Optional

from fastapi import APIRouter, Depends, HTTPException, Query
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from ..database import get_db
from ..deps import ensure_child_access, get_current_user, load_child
from ..models import Journal, User
from ..schemas import (
    AttemptOut,
    AttemptsOut,
    CharStatOut,
    ChildAnalyticsOut,
    PracticeStatOut,
    VerdictTallyOut,
    WordStatOut,
)
from ..stats import (
    VERDICTS,
    accuracy,
    answers,
    cell_verdicts,
    cells_of,
    kind,
    phrase as phrase_of,
    records,
    tally,
    verdict,
)

router = APIRouter(prefix="/children", tags=["analytics"])

# 单次最多回多少条笔迹：一条笔迹几十 KB 的话，200 条已经是几 MB 量级
ATTEMPT_LIMIT = 200


def _date(record: dict) -> str:
    value = record.get("date")
    return value if isinstance(value, str) else ""


def _practice_id(record: dict) -> str:
    value = record.get("id")
    return value if isinstance(value, str) else ""


def _stat(record: dict) -> PracticeStatOut:
    counts = tally(record)
    return PracticeStatOut(
        id=_practice_id(record),
        date=_date(record),
        kind=kind(record),
        total=counts["total"],
        correct=counts["correct"],
        wrong=counts["wrong"],
        blank=counts["blank"],
        pending=counts["pending"],
        accuracy=accuracy(counts["correct"], counts["wrong"]),
    )


@router.get("/{child_id}/analytics", response_model=ChildAnalyticsOut)
async def child_analytics(
    child_id: str,
    user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    child = await load_child(child_id, db)
    ensure_child_access(child, user)

    journal = await db.scalar(select(Journal).where(Journal.child_id == child.id))
    items = records(journal.payload if journal is not None else None)

    practices: list[PracticeStatOut] = []
    words: dict[str, dict] = {}
    chars: dict[str, dict] = {}
    days: set[str] = set()
    totals = {name: 0 for name in VERDICTS}
    total_questions = 0

    for record in items:
        stat = _stat(record)
        practices.append(stat)
        total_questions += stat.total
        for name in VERDICTS:
            totals[name] += getattr(stat, name)
        if stat.date:
            days.add(stat.date)

        record_answers = answers(record)
        for index, answer in enumerate(record_answers):
            word = phrase_of(answer)
            name = verdict(answer)
            if not word or name not in VERDICTS:
                continue
            entry = words.setdefault(
                word, {"counts": {n: 0 for n in VERDICTS}, "attempts": 0, "last": ""}
            )
            entry["counts"][name] += 1
            entry["attempts"] += 1
            entry["last"] = max(entry["last"], stat.date)

            # 单字维度：用逐格判定；旧记录没有逐格结果就退回整词判定
            letters = list(word)
            cell_marks = cell_verdicts(answer)
            for letter_index, letter in enumerate(letters):
                cell_name = (
                    cell_marks[letter_index]
                    if letter_index < len(cell_marks)
                    and cell_marks[letter_index] in VERDICTS
                    else name
                )
                char_entry = chars.setdefault(
                    letter,
                    {
                        "counts": {n: 0 for n in VERDICTS},
                        "attempts": 0,
                        "last": "",
                        "phrases": set(),
                    },
                )
                char_entry["counts"][cell_name] += 1
                char_entry["attempts"] += 1
                char_entry["last"] = max(char_entry["last"], stat.date)
                if len(char_entry["phrases"]) < 12:
                    char_entry["phrases"].add(word)

    ordered = sorted(
        practices, key=lambda item: (item.date, item.id), reverse=True
    )
    last = ordered[0] if ordered else None

    word_rows = [
        WordStatOut(
            phrase=word,
            attempts=data["attempts"],
            last_date=data["last"],
            total=data["attempts"],
            correct=data["counts"]["correct"],
            wrong=data["counts"]["wrong"],
            blank=data["counts"]["blank"],
            pending=data["counts"]["pending"],
            accuracy=accuracy(data["counts"]["correct"], data["counts"]["wrong"]),
        )
        for word, data in words.items()
    ]
    # 家长最想先看到「老写错的词」：错误多的在前，其次错的次数占比高、再按出现次数
    word_rows.sort(
        key=lambda row: (row.wrong, row.pending, row.attempts, row.phrase),
        reverse=True,
    )

    char_rows = [
        CharStatOut(
            char=letter,
            attempts=data["attempts"],
            last_date=data["last"],
            total=data["attempts"],
            correct=data["counts"]["correct"],
            wrong=data["counts"]["wrong"],
            blank=data["counts"]["blank"],
            pending=data["counts"]["pending"],
            accuracy=accuracy(data["counts"]["correct"], data["counts"]["wrong"]),
            phrases=sorted(data["phrases"]),
        )
        for letter, data in chars.items()
    ]
    char_rows.sort(
        key=lambda row: (row.wrong, row.pending, row.attempts, row.char),
        reverse=True,
    )

    return ChildAnalyticsOut(
        child_id=child.id,
        child_name=child.name,
        today=date.today().isoformat(),
        practice_days=len(days),
        totals=VerdictTallyOut(
            total=total_questions,
            correct=totals["correct"],
            wrong=totals["wrong"],
            blank=totals["blank"],
            pending=totals["pending"],
            accuracy=accuracy(totals["correct"], totals["wrong"]),
        ),
        last=last,
        practices=ordered,
        words=word_rows,
        chars=char_rows,
    )


@router.get("/{child_id}/attempts", response_model=AttemptsOut)
async def child_attempts(
    child_id: str,
    phrase: Optional[str] = Query(default=None, max_length=16),
    char: Optional[str] = Query(default=None, max_length=2),
    limit: int = Query(default=ATTEMPT_LIMIT, ge=1, le=ATTEMPT_LIMIT),
    user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    """某个词语 / 某个字的练习记录，按时间倒序，带原笔迹。"""
    if not phrase and not char:
        raise HTTPException(400, "需要 phrase 或 char 参数")

    child = await load_child(child_id, db)
    ensure_child_access(child, user)

    journal = await db.scalar(select(Journal).where(Journal.child_id == child.id))
    items = records(journal.payload if journal is not None else None)

    found: list[AttemptOut] = []
    for record in sorted(items, key=lambda item: _date(item), reverse=True):
        record_answers = answers(record)
        total = len(record_answers)
        for index, answer in enumerate(record_answers):
            word = phrase_of(answer)
            if not word:
                continue
            if phrase:
                if word != phrase:
                    continue
                char_index = None
            else:
                if char not in word:
                    continue
                char_index = word.index(char)
            name = verdict(answer)
            if name not in VERDICTS:
                continue
            found.append(
                AttemptOut(
                    date=_date(record),
                    practice_id=_practice_id(record),
                    kind=kind(record),
                    phrase=word,
                    char_index=char_index,
                    verdict=name,
                    automatic=answer.get("automatic")
                    if isinstance(answer.get("automatic"), str)
                    else None,
                    override=answer.get("override")
                    if isinstance(answer.get("override"), str)
                    else None,
                    cell_verdicts=cell_verdicts(answer),
                    cells=cells_of(answer),
                    practice_index=index + 1,
                    practice_total=total,
                )
            )
            if len(found) >= limit:
                return AttemptsOut(phrase=phrase, char=char, attempts=found)

    return AttemptsOut(phrase=phrase, char=char, attempts=found)
