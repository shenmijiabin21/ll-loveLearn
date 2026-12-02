"""从练习记录（journal payload）里算统计，家长端和详情页共用。

记录结构由客户端决定，这里只读不猜：
    payload["history"] = [practice, ...]
    practice.answers[i] = {"question": {...}, "cells"/"ink": [...], "automatic", "override", ...}
判定与客户端 Answer.verdict 一致：override 优先于 automatic。
"""

from typing import Any, Optional

VERDICTS = ("correct", "wrong", "blank", "pending")
KIND_DAILY = "每日听写"
KIND_REVIEW = "重点复习"


def records(payload: Any) -> list[dict]:
    if not isinstance(payload, dict):
        return []
    history = payload.get("history")
    if not isinstance(history, list):
        return []
    return [item for item in history if isinstance(item, dict)]


def answers(record: dict) -> list[dict]:
    items = record.get("answers")
    if not isinstance(items, list):
        return []
    return [item for item in items if isinstance(item, dict)]


def prompt(answer: dict) -> dict:
    question = answer.get("question")
    if not isinstance(question, dict):
        return {}
    value = question.get("prompt")
    return value if isinstance(value, dict) else {}


def phrase(answer: dict) -> str:
    value = prompt(answer).get("phrase")
    return value if isinstance(value, str) else ""


def verdict(answer: dict) -> Optional[str]:
    # override 优先于 automatic，与客户端 Answer.verdict 一致
    value = answer.get("override")
    if not value:
        value = answer.get("automatic")
    return value if isinstance(value, str) else None


def tally(record: dict) -> dict:
    counts = {name: 0 for name in VERDICTS}
    items = answers(record)
    for answer in items:
        name = verdict(answer)
        if name in counts:
            counts[name] += 1
    counts["total"] = len(items)
    return counts


def kind(record: dict) -> str:
    return KIND_DAILY if record.get("daily") else KIND_REVIEW


def accuracy(correct: int, wrong: int) -> Optional[int]:
    """只按已确认的题算正确率：待确认还没人核对，不能算进分母。"""
    graded = correct + wrong
    if graded <= 0:
        return None
    return round(100 * correct / graded)


def cells_of(answer: dict) -> list[list[list[float]]]:
    """逐字笔迹。旧记录只有一条 ink，升级成单格，保证前端渲染一致。"""
    raw = answer.get("cells")
    if not isinstance(raw, list) or not raw:
        legacy = answer.get("ink")
        raw = [legacy] if isinstance(legacy, list) and legacy else []
    out: list[list[list[float]]] = []
    for cell in raw:
        strokes: list[list[float]] = []
        if isinstance(cell, list):
            for stroke in cell:
                if not isinstance(stroke, list):
                    continue
                points = [
                    [float(point[0]), float(point[1]), float(point[2])]
                    for point in stroke
                    if isinstance(point, list) and len(point) >= 3
                ]
                if points:
                    strokes.append(points)
        out.append(strokes)
    return out


def cell_verdicts(answer: dict) -> list[str]:
    raw = answer.get("cellVerdicts")
    if isinstance(raw, list):
        return [item for item in raw if isinstance(item, str)]
    return []
