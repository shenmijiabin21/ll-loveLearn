"""Kokoro-82M-v1.1-zh 中文语音合成（ONNX int8，纯 CPU）。

为什么不在请求里现场合成：
    本机 2 vCPU 实测 RTF ≈ 3.0——5 秒音频要 15 秒合成，孩子点一下等十几秒是不能接受的。
    所以线上策略是「离线预生成 + 运行时读缓存」：
      命中缓存 = 直接回 WAV（毫秒级）；
      未命中 = 现场合成（慢，但能出结果，也顺便把缓存补上）。

音素：必须用 misaki 的 zh G2P 且 version="1.1"（输出注音音素），
      默认版本的 IPA + 声调箭头不在本权重的词表里，会被整段丢掉（听起来没声调）。
"""

from __future__ import annotations

import hashlib
import json
import logging
import os
import threading
import wave
from io import BytesIO
from typing import Optional

log = logging.getLogger("uvicorn.error")

SAMPLE_RATE = 24000
DEFAULT_VOICE = "zf_001"
# 默认用 int8（内存约 500MB，fp32 实测要 900MB，这台 2G 机器扛不住）；
# 音质优先的场景（离线批量预生成）可以传 model_name="model.onnx"。
DEFAULT_MODEL = "model_int8.onnx"
# 零相位低通：削掉 int8 量化的高频嘶声，语音主体（<8kHz）不受影响
DEFAULT_LOWPASS_HZ = 11000


def lowpass(x, cutoff: float, rate: int = SAMPLE_RATE, taps: int = 101):
    """零相位 FIR 低通（前向+反向各卷一次，不加相位失真）。"""
    import numpy as np

    if cutoff <= 0 or cutoff >= rate / 2:
        return x
    n = np.arange(taps) - (taps - 1) / 2
    fc = cutoff / rate
    kernel = 2 * fc * np.sinc(2 * fc * n) * np.hamming(taps)
    kernel /= kernel.sum()
    return np.convolve(np.convolve(x, kernel, mode="same")[::-1], kernel, mode="same")[::-1]


class KokoroTTS:
    def __init__(
        self,
        *,
        model_dir: str,
        cache_dir: Optional[str],
        default_voice: str = DEFAULT_VOICE,
        threads: int = 1,
        model_name: str = DEFAULT_MODEL,
        lowpass_hz: int = DEFAULT_LOWPASS_HZ,
        force: bool = False,
    ) -> None:
        self.model_dir = model_dir
        self.cache_dir = cache_dir
        self.default_voice = default_voice
        self.threads = threads
        self.model_name = model_name
        self.lowpass_hz = lowpass_hz
        # force=True 时忽略已有缓存，用于用更高精度的模型重生成一遍
        self.force = force
        self._lock = threading.Lock()
        self._session = None
        self._g2p = None
        self._vocab: dict[str, int] = {}
        self._voices: dict[str, "object"] = {}

    # —— 懒加载：服务启动不背模型，第一次真的需要朗读时才占内存 ——
    def _ensure_loaded(self) -> None:
        if self._session is not None:
            return
        with self._lock:
            if self._session is not None:
                return
            import numpy as np
            import onnxruntime as ort
            from misaki import zh

            model_path = os.path.join(self.model_dir, "models", self.model_name)
            tokenizer_path = os.path.join(self.model_dir, "tokenizer.json")
            if not os.path.exists(model_path):
                raise FileNotFoundError(f"TTS 模型不存在：{model_path}")

            with open(tokenizer_path, encoding="utf-8") as handle:
                self._vocab = json.load(handle)["model"]["vocab"]
            self._g2p = zh.ZHG2P(version="1.1")
            # 单线程推理：这台机器是 2 核，还要同时跑识别/接口/共存的其它服务。
            # 朗读本来就是「预生成 + 命中缓存」，慢一点没关系，别把 CPU 抢光。
            options = ort.SessionOptions()
            options.intra_op_num_threads = max(1, int(self.threads))
            options.inter_op_num_threads = 1
            self._session = ort.InferenceSession(
                model_path,
                sess_options=options,
                providers=["CPUExecutionProvider"],
            )
            self._np = np
            log.info("Kokoro TTS 已加载：%s（词表 %d）", model_path, len(self._vocab))

    def _voice(self, voice: str):
        key = voice or self.default_voice
        cached = self._voices.get(key)
        if cached is not None:
            return cached
        path = os.path.join(self.model_dir, "voices", f"{key}.bin")
        if not os.path.exists(path):
            raise FileNotFoundError(f"音色不存在：{path}")
        data = self._np.fromfile(path, dtype=self._np.float32).reshape(-1, 1, 256)
        self._voices[key] = data
        return data

    def _cache_path(self, text: str, voice: str) -> Optional[str]:
        if not self.cache_dir:
            return None
        digest = hashlib.sha1(
            f"{voice}|lp{self.lowpass_hz}|{text}".encode("utf-8")
        ).hexdigest()
        return os.path.join(self.cache_dir, f"{digest}.wav")

    def synthesize(
        self, text: str, voice: Optional[str] = None, persist: bool = True
    ) -> bytes:
        """返回 WAV 字节；命中缓存时不做任何计算。

        persist=False 用于接口的「未命中临时合成」：算完即返回，不写缓存，
        避免低精度模型（int8）临时合成的结果把批量生成的高精度文件占住。
        """
        text = (text or "").strip()
        if not text:
            raise ValueError("text 为空")
        key = voice or self.default_voice
        cached = self._cache_path(text, key)
        if cached and os.path.exists(cached) and not self.force:
            with open(cached, "rb") as handle:
                return handle.read()

        self._ensure_loaded()
        phonemes, _ = self._g2p(text)
        ids = [self._vocab[ch] for ch in phonemes if ch in self._vocab]
        if not ids:
            raise ValueError("文本无法转成音素")
        voices = self._voice(key)
        # 词表里的 style 向量按音素个数取；超出范围时取最后一档
        index = min(len(ids), voices.shape[0] - 1)
        audio = self._session.run(
            None,
            {
                "input_ids": self._np.array([[0, *ids, 0]], dtype=self._np.int64),
                "style": voices[index].astype(self._np.float32),
                "speed": self._np.array([1.0], dtype=self._np.float32),
            },
        )[0]

        pcm = self._np.clip(audio.squeeze(), -1.0, 1.0)
        if self.lowpass_hz:
            pcm = self._np.clip(lowpass(pcm, self.lowpass_hz), -1.0, 1.0)
        buffer = BytesIO()
        with wave.open(buffer, "wb") as handle:
            handle.setnchannels(1)
            handle.setsampwidth(2)
            handle.setframerate(SAMPLE_RATE)
            handle.writeframes((pcm * 32767).astype(self._np.int16).tobytes())
        data = buffer.getvalue()

        if cached and persist:
            try:
                os.makedirs(self.cache_dir, exist_ok=True)
                with open(cached, "wb") as handle:
                    handle.write(data)
            except OSError:
                log.warning("TTS 缓存写入失败：%s", cached)
        return data

    def cached(self, text: str, voice: Optional[str] = None) -> bool:
        path = self._cache_path(text, voice or self.default_voice)
        return bool(path and os.path.exists(path))


_tts: Optional[KokoroTTS] = None


def get_tts() -> KokoroTTS:
    global _tts
    if _tts is None:
        from ..config import settings

        _tts = KokoroTTS(
            model_dir=settings.tts_dir,
            cache_dir=settings.tts_cache_dir,
            default_voice=settings.tts_voice,
            threads=settings.tts_threads,
            model_name=settings.tts_model,
            lowpass_hz=settings.tts_lowpass_hz,
        )
    return _tts
