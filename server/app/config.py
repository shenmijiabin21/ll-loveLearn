from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    model_config = SettingsConfigDict(
        env_file=".env", env_file_encoding="utf-8", extra="ignore"
    )

    database_url: str = (
        "postgresql+asyncpg://dictation:dictation@localhost:5432/dictation"
    )
    # 留空则首次启动生成随机密钥并写入 jwt_secret_file，避免使用公开的默认密钥
    jwt_secret: str = ""
    jwt_secret_file: str = ".jwt_secret"
    jwt_algorithm: str = "HS256"
    access_token_expire_minutes: int = 10080  # 7 天
    cors_origins: str = "*"
    # 手写识别阈值（置信度 0~1），需按真实学生笔迹样本校准
    min_conf: float = 0.5
    # 判定模式：conservative 只自动判"正确"（其余一律待确认，杜绝 OCR 过度自信误判错字）；
    # standard 在置信度达标时也自动判"错字"。
    verdict_mode: str = "conservative"
    # 内置管理员账号（首次启动自动创建）。密码留空则随机生成并打印到启动日志。
    admin_username: str = "admin"
    admin_password: str = ""
    # 朗读（Kokoro-82M-v1.1-zh，ONNX int8）
    # tts_dir 放模型/音色/词表；tts_cache_dir 放预生成的 WAV（键为 音色:文本 的 sha1）
    tts_dir: str = "tts-assets"
    tts_cache_dir: str = "tts-cache"
    tts_voice: str = "zf_001"
    # TTS 推理线程数：默认 1，避免和识别/接口抢 2 核机器的 CPU
    tts_threads: int = 1
    # 运行时模型：int8 约 500MB（默认）；model.onnx 是 fp32，实测 900MB，
    # 只建议离线批量生成时用（--model model.onnx）
    tts_model: str = "model_int8.onnx"
    # 零相位低通截止频率，削掉 int8 量化嘶声；0 表示不做
    tts_lowpass_hz: int = 11000
    # 未命中缓存时是否现场合成：默认关（返回 404，让客户端立刻退回浏览器语音）。
    # 批量脚本负责写缓存，接口只读，保证听到的都是 fp32 生成的版本。
    tts_on_demand: bool = False


settings = Settings()
