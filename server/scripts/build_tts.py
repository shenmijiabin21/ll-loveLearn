"""预生成朗读缓存。

本机 CPU 合成一次 5 秒音频约需 5-20 秒（int8 单线程，含首帧优化），所以正式使用前先批量生成：
    python -m scripts.build_tts --library /tmp/library.json --sentences /tmp/sentences.json \
        --voice zf_001 --model model.onnx --force

用的是 fp32 权重（音质优先，实测峰值内存 ~900MB），只在离线批量时用；
线上接口仍用 int8（~500MB）。缓存键是 `音色|低通截止|文本` 的 sha1，
所以换模型不影响键——用 --force 覆盖已有条目即可。

可以随时中断再跑：不加 --force 时会跳过已生成的条目。
"""

from __future__ import annotations

import argparse
import json

from app.tts import DEFAULT_LOWPASS_HZ, DEFAULT_MODEL, KokoroTTS


def phrases(path: str) -> list[str]:
    """按 App 的出题顺序（三下 → 三上 → 二下 → 二上，各册从后往前）返回词语。

    这样后台生成时，孩子最先看到的词最先有真人音频。
    """
    data = json.load(open(path, encoding="utf-8"))
    order = {"3b": 0, "3a": 1, "2b": 2, "2a": 3}

    def rank(lesson: dict) -> tuple[int, int]:
        volume = lesson.get("volume") or ""
        number = lesson.get("number") or 0
        return (order.get(volume, 9), -int(number) if isinstance(number, int) else 0)

    out: list[str] = []
    for lesson in sorted(data.get("lessons", []), key=rank):
        for word in lesson.get("words", []):
            phrase = word.get("phrase")
            if isinstance(phrase, str) and phrase:
                out.append(phrase)
    return list(dict.fromkeys(out))


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--library", required=True)
    parser.add_argument("--sentences", required=True)
    parser.add_argument("--voice", default="")
    parser.add_argument("--model", default=DEFAULT_MODEL)
    parser.add_argument("--lowpass", type=int, default=DEFAULT_LOWPASS_HZ)
    parser.add_argument("--force", action="store_true", help="覆盖已有缓存（换模型/换滤波后重生成）")
    parser.add_argument("--limit", type=int, default=0)
    parser.add_argument("--sleep", type=float, default=0.0, help="每个词后停几秒，别把 CPU 打满")
    args = parser.parse_args()

    from app.config import settings

    sentences = json.load(open(args.sentences, encoding="utf-8"))["sentences"]
    engine = KokoroTTS(
        model_dir=settings.tts_dir,
        cache_dir=settings.tts_cache_dir,
        default_voice=args.voice or settings.tts_voice,
        threads=settings.tts_threads,
        model_name=args.model,
        lowpass_hz=args.lowpass,
        force=args.force,
    )
    todo = phrases(args.library)
    if args.limit:
        todo = todo[: args.limit]

    total = len(todo)
    done = 0
    skipped = 0
    import time

    started = time.time()
    for index, phrase in enumerate(todo, start=1):
        sentence = sentences.get(phrase)
        text = (
            f"{sentence}请写这句话里的词语：{phrase}。"
            if sentence
            else f"请默写词语：{phrase}。{phrase}。"
        )
        if not args.force and engine.cached(text, args.voice or None):
            skipped += 1
            continue
        try:
            engine.synthesize(text, args.voice or None)
        except Exception as error:  # 单个词失败不影响整批
            print(f"[{index}/{total}] {phrase} 失败：{error}", flush=True)
            continue
        done += 1
        elapsed = time.time() - started
        rate = elapsed / done
        print(
            f"[{index}/{total}] {phrase} ok，已生成 {done}，跳过 {skipped}，"
            f"平均 {rate:.1f}s/条，预计剩余 {(total - index) * rate / 60:.0f} 分钟",
            flush=True,
        )
        if args.sleep:
            time.sleep(args.sleep)

    print(
        f"完成：新生成 {done}，跳过 {skipped}，共 {total}（模型 {args.model}，低通 {args.lowpass}Hz）",
        flush=True,
    )


if __name__ == "__main__":
    main()
