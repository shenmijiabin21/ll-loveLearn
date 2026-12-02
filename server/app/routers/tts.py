"""朗读：Kokoro 中文语音（以离线预生成为主）。

策略：只有批量脚本 `scripts/build_tts.py` 会写缓存（用 fp32 权重，音质最好）；
接口只读缓存，命中就毫秒返回，未命中就 404 —— 客户端据此立刻退回浏览器语音，
既不让孩子干等，也不会让低精度的临时合成把高精度缓存占住。

需要临时开「未命中就现场合成」时，把 TTS_ON_DEMAND 设为 1（结果不写缓存）。
"""

from fastapi import APIRouter, Depends, Query, Response
from fastapi.concurrency import run_in_threadpool

from ..config import settings
from ..deps import get_current_user
from ..models import User
from ..tts import get_tts

router = APIRouter(tags=["tts"])


@router.get("/tts")
async def synthesize(
    text: str = Query(min_length=1, max_length=200),
    voice: str = Query(default="", max_length=16),
    user: User = Depends(get_current_user),
):
    engine = get_tts()
    key = voice or None
    if engine.cached(text, key):
        audio = await run_in_threadpool(engine.synthesize, text, key)
        return Response(
            content=audio,
            media_type="audio/wav",
            headers={
                "Cache-Control": "public, max-age=604800",
                "X-TTS-Cache": "hit",
            },
        )

    if not settings.tts_on_demand:
        # 还没生成：直接告诉客户端「没有」，让它退回浏览器语音（避免等十几秒）
        return Response(
            status_code=404,
            content="尚未预生成，请先跑 build_tts",
            media_type="text/plain; charset=utf-8",
            headers={"X-TTS-Cache": "miss"},
        )

    try:
        audio = await run_in_threadpool(engine.synthesize, text, key, False)
    except FileNotFoundError as error:
        return Response(status_code=503, content=str(error))
    except ValueError as error:
        return Response(status_code=400, content=str(error))
    return Response(
        content=audio,
        media_type="audio/wav",
        headers={"Cache-Control": "no-store", "X-TTS-Cache": "miss"},
    )
