"""Application configuration."""

from functools import lru_cache
from pathlib import Path
import stat
from typing import Dict, List, Optional
from urllib.parse import urlparse

from pydantic import AliasChoices, Field, field_validator, model_validator
from pydantic_settings import BaseSettings, SettingsConfigDict
from sqlalchemy.engine import URL


def _read_private_runtime_secret(path: str, *, label: str) -> str:
    normalized = path.strip()
    if not normalized:
        raise ValueError(f"{label} secret file path is empty")
    candidate = Path(normalized)
    if not candidate.is_absolute():
        raise ValueError(f"{label} secret file path must be absolute")
    try:
        metadata = candidate.lstat()
    except OSError as exc:
        raise ValueError(f"{label} secret file is unavailable") from exc
    if stat.S_ISLNK(metadata.st_mode) or not stat.S_ISREG(metadata.st_mode):
        raise ValueError(f"{label} secret file must be a regular non-symlink file")
    if stat.S_IMODE(metadata.st_mode) & 0o077:
        raise ValueError(f"{label} secret file must not grant group/other permissions")
    try:
        value = candidate.read_text(encoding="utf-8").strip()
    except OSError as exc:
        raise ValueError(f"{label} secret file is unreadable") from exc
    if not value or "\n" in value or "\r" in value:
        raise ValueError(f"{label} secret file must contain one non-empty line")
    return value


class Settings(BaseSettings):
    """Application settings."""

    model_config = SettingsConfigDict(
        env_file=".env",
        env_file_encoding="utf-8",
        case_sensitive=True,
        extra="ignore",
    )

    APP_NAME: str = "AIONEX AIOS"
    APP_VERSION: str = "1.0.0"
    DEBUG: bool = Field(default=False, validation_alias="DEBUG")
    ENVIRONMENT: str = Field(default="production", validation_alias="ENVIRONMENT")
    HOST: str = Field(default="0.0.0.0", validation_alias="HOST")
    PORT: int = Field(default=8000, validation_alias="PORT")
    WORKERS: int = Field(default=4, validation_alias="WORKERS")
    SECRET_KEY: str = Field(default="", validation_alias="SECRET_KEY")
    SECRET_KEY_FILE: str = Field(default="", validation_alias="SECRET_KEY_FILE")
    SECRET_KEY_PREVIOUS: str = Field(default="", validation_alias="SECRET_KEY_PREVIOUS")
    SECRET_KEY_PREVIOUS_FILE: str = Field(
        default="", validation_alias="SECRET_KEY_PREVIOUS_FILE"
    )

    DATABASE_URL: str = Field(default="", validation_alias="DATABASE_URL")
    POSTGRES_PASSWORD_FILE: str = Field(
        default="", validation_alias="POSTGRES_PASSWORD_FILE"
    )
    POSTGRES_HOST: str = Field(default="localhost", validation_alias="POSTGRES_HOST")
    POSTGRES_PORT: int = Field(default=5432, validation_alias="POSTGRES_PORT")
    POSTGRES_USER: str = Field(default="postgres", validation_alias="POSTGRES_USER")
    POSTGRES_PASSWORD: str = Field(
        default="postgres", validation_alias="POSTGRES_PASSWORD"
    )
    POSTGRES_DB: str = Field(default="aionex", validation_alias="POSTGRES_DB")
    DATABASE_POOL_SIZE: int = Field(
        default=20, ge=1, le=100, validation_alias="DATABASE_POOL_SIZE"
    )
    DATABASE_MAX_OVERFLOW: int = Field(
        default=10, ge=0, le=100, validation_alias="DATABASE_MAX_OVERFLOW"
    )
    DATABASE_POOLING_ENABLED: bool = Field(
        default=False, validation_alias="DATABASE_POOLING_ENABLED"
    )
    DATABASE_POOL_TIMEOUT_SECONDS: int = Field(
        default=5, ge=1, le=60, validation_alias="DATABASE_POOL_TIMEOUT_SECONDS"
    )
    DATABASE_POOL_CONNECTION_BUDGET: int = Field(
        default=60, ge=10, le=1000, validation_alias="DATABASE_POOL_CONNECTION_BUDGET"
    )
    DATABASE_ECHO: bool = Field(default=False, validation_alias="DATABASE_ECHO")
    BACKUP_DIR: str = Field(
        default="/var/lib/aionex/backups",
        validation_alias="BACKUP_DIR",
    )
    BACKUP_THREE_D_ASSETS_ENABLED: bool = Field(
        default=False, validation_alias="BACKUP_THREE_D_ASSETS_ENABLED"
    )
    BACKUP_PROJECT_EXECUTION_ASSETS_ENABLED: bool = Field(
        default=False, validation_alias="BACKUP_PROJECT_EXECUTION_ASSETS_ENABLED"
    )
    BACKUP_COURSE_PACKAGES_ENABLED: bool = Field(
        default=False, validation_alias="BACKUP_COURSE_PACKAGES_ENABLED"
    )
    BACKUP_MEDIA_ASSETS_ENABLED: bool = Field(
        default=False, validation_alias="BACKUP_MEDIA_ASSETS_ENABLED"
    )
    BACKUP_STUDIO_ASSETS_ENABLED: bool = Field(
        default=False, validation_alias="BACKUP_STUDIO_ASSETS_ENABLED"
    )
    BACKUP_PORTAL_ASSETS_ENABLED: bool = Field(
        default=False, validation_alias="BACKUP_PORTAL_ASSETS_ENABLED"
    )
    BACKUP_MOBILE_RELEASES_ENABLED: bool = Field(
        default=False, validation_alias="BACKUP_MOBILE_RELEASES_ENABLED"
    )
    BACKUP_REALTIME_RECORDINGS_ENABLED: bool = Field(
        default=False, validation_alias="BACKUP_REALTIME_RECORDINGS_ENABLED"
    )
    BACKUP_REALTIME_RECORDING_OWNER_UID: int = Field(
        default=1001, ge=0, validation_alias="BACKUP_REALTIME_RECORDING_OWNER_UID"
    )
    BACKUP_REALTIME_RECORDING_GROUP_GID: int = Field(
        default=1000, ge=0, validation_alias="BACKUP_REALTIME_RECORDING_GROUP_GID"
    )
    BACKUP_AUDIO_SONG_INGRESS_ENABLED: bool = Field(
        default=False, validation_alias="BACKUP_AUDIO_SONG_INGRESS_ENABLED"
    )
    BACKUP_SECURITY_SOURCES_ENABLED: bool = Field(
        default=False, validation_alias="BACKUP_SECURITY_SOURCES_ENABLED"
    )
    SECURITY_SOURCE_ROOT: str = Field(
        default="/var/lib/aionex/security-sources",
        validation_alias="SECURITY_SOURCE_ROOT",
    )
    BACKUP_SECURITY_REMEDIATIONS_ENABLED: bool = Field(
        default=False, validation_alias="BACKUP_SECURITY_REMEDIATIONS_ENABLED"
    )
    SECURITY_REMEDIATION_ROOT: str = Field(
        default="/var/lib/aionex/security-remediations",
        validation_alias="SECURITY_REMEDIATION_ROOT",
    )
    ACADEMY_COURSE_PACKAGE_ROOT: str = Field(
        default="/var/lib/aionex/course-packages",
        validation_alias="ACADEMY_COURSE_PACKAGE_ROOT",
    )
    BACKUP_TIMEOUT_SECONDS: int = Field(
        default=900,
        ge=30,
        le=86400,
        validation_alias="BACKUP_TIMEOUT_SECONDS",
    )
    BACKUP_VALIDATION_TIMEOUT_SECONDS: int = Field(
        default=900,
        ge=30,
        le=86400,
        validation_alias="BACKUP_VALIDATION_TIMEOUT_SECONDS",
    )
    BACKUP_CLEANUP_TIMEOUT_SECONDS: int = Field(
        default=120,
        ge=10,
        le=3600,
        validation_alias="BACKUP_CLEANUP_TIMEOUT_SECONDS",
    )
    BACKUP_JOB_LEASE_SECONDS: int = Field(
        default=3600,
        ge=120,
        le=604800,
        validation_alias="BACKUP_JOB_LEASE_SECONDS",
    )
    BACKUP_WORKER_POLL_SECONDS: int = Field(
        default=5,
        ge=1,
        le=60,
        validation_alias="BACKUP_WORKER_POLL_SECONDS",
    )
    BACKUP_SCHEDULE_ENABLED: bool = Field(
        default=False,
        validation_alias="BACKUP_SCHEDULE_ENABLED",
    )
    BACKUP_SCHEDULE_INTERVAL_HOURS: int = Field(
        default=24,
        ge=1,
        le=720,
        validation_alias="BACKUP_SCHEDULE_INTERVAL_HOURS",
    )
    BACKUP_AUTO_RESTORE_VALIDATION_ENABLED: bool = Field(
        default=True,
        validation_alias="BACKUP_AUTO_RESTORE_VALIDATION_ENABLED",
    )
    BACKUP_WORKER_HEARTBEAT_SECONDS: int = Field(
        default=10,
        ge=2,
        le=60,
        validation_alias="BACKUP_WORKER_HEARTBEAT_SECONDS",
    )
    BACKUP_RETENTION_COUNT: int = Field(
        default=7,
        ge=1,
        le=1000,
        validation_alias="BACKUP_RETENTION_COUNT",
    )
    BACKUP_RETENTION_DAYS: int = Field(
        default=30,
        ge=1,
        le=3650,
        validation_alias="BACKUP_RETENTION_DAYS",
    )
    BACKUP_MIN_FREE_BYTES: int = Field(
        default=1_073_741_824,
        ge=0,
        validation_alias="BACKUP_MIN_FREE_BYTES",
    )

    BACKUP_OFFSITE_ENABLED: bool = Field(default=False, validation_alias="BACKUP_OFFSITE_ENABLED")
    BACKUP_OFFSITE_SECRET_FILE: str = Field(default="/workspace/.runtime-secrets/r2-backup.env", validation_alias="BACKUP_OFFSITE_SECRET_FILE")
    BACKUP_OFFSITE_PREFIX: str = Field(default="aionex-production", min_length=1, max_length=160, pattern=r"^[A-Za-z0-9][A-Za-z0-9._/-]*$", validation_alias="BACKUP_OFFSITE_PREFIX")
    BACKUP_OFFSITE_RETENTION_COUNT: int = Field(default=30, ge=2, le=365, validation_alias="BACKUP_OFFSITE_RETENTION_COUNT")
    BACKUP_OFFSITE_ENCRYPTION_REQUIRED: bool = Field(default=True, validation_alias="BACKUP_OFFSITE_ENCRYPTION_REQUIRED")
    BACKUP_OFFSITE_ENCRYPTION_KEYRING_FILE: str = Field(default="/run/aionex/backup-encryption-keyring.json", validation_alias="BACKUP_OFFSITE_ENCRYPTION_KEYRING_FILE")

    OPERATIONS_OBSERVER_INTERVAL_SECONDS: int = Field(
        default=30,
        ge=10,
        le=3600,
        validation_alias="OPERATIONS_OBSERVER_INTERVAL_SECONDS",
    )
    ACCOUNT_LIFECYCLE_ALERT_INTERVAL_SECONDS: int = Field(
        default=900,
        ge=60,
        le=86_400,
        validation_alias="ACCOUNT_LIFECYCLE_ALERT_INTERVAL_SECONDS",
    )
    PROVIDER_CREDIT_ALERT_INTERVAL_SECONDS: int = Field(
        default=300,
        ge=60,
        le=3600,
        validation_alias="PROVIDER_CREDIT_ALERT_INTERVAL_SECONDS",
    )
    OPERATIONS_OBSERVER_HEALTH_FILE: str = Field(
        default="/tmp/aionex-operations-observer-health.json",
        validation_alias="OPERATIONS_OBSERVER_HEALTH_FILE",
    )

    PORTAL_ASSET_ROOT: str = Field(
        default="/var/lib/aionex/portal-assets",
        validation_alias="PORTAL_ASSET_ROOT",
    )
    PORTAL_PUBLIC_API_ORIGIN: str = Field(
        default="https://api.vip-e.net",
        validation_alias="PORTAL_PUBLIC_API_ORIGIN",
    )
    PORTAL_ASSET_MAX_BYTES: int = Field(
        default=10 * 1024 * 1024,
        ge=1024,
        le=50 * 1024 * 1024,
        validation_alias="PORTAL_ASSET_MAX_BYTES",
    )
    PORTAL_PUBLIC_CACHE_SECONDS: int = Field(
        default=60,
        ge=0,
        le=3600,
        validation_alias="PORTAL_PUBLIC_CACHE_SECONDS",
    )

    PROJECT_EXECUTION_ENABLED: bool = Field(
        default=True,
        validation_alias="PROJECT_EXECUTION_ENABLED",
    )
    PROJECT_EXECUTION_RUNNER_MODE: str = Field(
        default="legacy",
        pattern=r"^(legacy|phase36c)$",
        validation_alias="PROJECT_EXECUTION_RUNNER_MODE",
    )
    PROJECT_AI_LIVE_RUNTIME_ENABLED: bool = Field(
        default=False,
        validation_alias="PROJECT_AI_LIVE_RUNTIME_ENABLED",
    )
    PROJECT_AI_MODEL_REFRESH_ENABLED: bool = Field(
        default=False,
        validation_alias="PROJECT_AI_MODEL_REFRESH_ENABLED",
    )
    PROJECT_AI_MODEL_REFRESH_INTERVAL_SECONDS: int = Field(
        default=14_400,
        ge=900,
        le=86_400,
        validation_alias="PROJECT_AI_MODEL_REFRESH_INTERVAL_SECONDS",
    )
    PROJECT_AI_PLATFORM_PROVIDER_ORGANIZATION_ID: str = Field(
        default="aionex-org",
        min_length=1,
        max_length=160,
        validation_alias="PROJECT_AI_PLATFORM_PROVIDER_ORGANIZATION_ID",
    )

    AIOS_TELEGRAM_BOT_TOKEN_FILE: str = Field(
        default="/run/secrets/aionex/telegram-bot-token",
        validation_alias="AIOS_TELEGRAM_BOT_TOKEN_FILE",
    )
    AIOS_TELEGRAM_ALLOWED_USERS: List[int] = Field(
        default_factory=list,
        validation_alias="AIOS_TELEGRAM_ALLOWED_USERS",
    )
    AIOS_TELEGRAM_LONG_POLL_SECONDS: int = Field(
        default=25,
        ge=5,
        le=50,
        validation_alias="AIOS_TELEGRAM_LONG_POLL_SECONDS",
    )
    AIOS_TELEGRAM_HEALTH_FILE: str = Field(
        default="/tmp/aionex-telegram-worker-health.json",
        validation_alias="AIOS_TELEGRAM_HEALTH_FILE",
    )
    AIOS_USER_TELEGRAM_BOT_TOKEN_FILE: str = Field(
        default="/run/secrets/aionex/user-telegram-bot-token",
        validation_alias="AIOS_USER_TELEGRAM_BOT_TOKEN_FILE",
    )
    AIOS_USER_TELEGRAM_LONG_POLL_SECONDS: int = Field(
        default=25,
        ge=5,
        le=50,
        validation_alias="AIOS_USER_TELEGRAM_LONG_POLL_SECONDS",
    )
    AIOS_USER_TELEGRAM_HEALTH_FILE: str = Field(
        default="/tmp/aionex-user-telegram-worker-health.json",
        validation_alias="AIOS_USER_TELEGRAM_HEALTH_FILE",
    )
    COMMUNICATION_WORKER_POLL_SECONDS: int = Field(
        default=2,
        ge=1,
        le=60,
        validation_alias="COMMUNICATION_WORKER_POLL_SECONDS",
    )
    COMMUNICATION_DELIVERY_LEASE_SECONDS: int = Field(
        default=120,
        ge=30,
        le=900,
        validation_alias="COMMUNICATION_DELIVERY_LEASE_SECONDS",
    )
    COMMUNICATION_MAX_ATTEMPTS: int = Field(
        default=5,
        ge=1,
        le=20,
        validation_alias="COMMUNICATION_MAX_ATTEMPTS",
    )
    COMMUNICATION_RETRY_BASE_SECONDS: int = Field(
        default=30,
        ge=1,
        le=3600,
        validation_alias="COMMUNICATION_RETRY_BASE_SECONDS",
    )
    COMMUNICATION_WORKER_HEALTH_FILE: str = Field(
        default="/tmp/aionex-communication-worker-health.json",
        validation_alias="COMMUNICATION_WORKER_HEALTH_FILE",
    )
    PROJECT_EXECUTION_SECRET_FILE: str = Field(
        default="/run/secrets/aionex/project-openai.env",
        validation_alias="PROJECT_EXECUTION_SECRET_FILE",
    )
    PROJECT_EXECUTION_OUTPUT_ROOT: str = Field(
        default="/var/lib/aionex/project-executions",
        validation_alias="PROJECT_EXECUTION_OUTPUT_ROOT",
    )
    PROJECT_EXECUTION_LOCAL_REFERENCE: str = Field(
        default="/run/references/phase22b/local-qwen3-8b",
        validation_alias="PROJECT_EXECUTION_LOCAL_REFERENCE",
    )
    PROJECT_EXECUTION_BUDGET_CAP_USD: float = Field(
        default=0.05,
        ge=0.001,
        le=0.05,
        validation_alias="PROJECT_EXECUTION_BUDGET_CAP_USD",
    )
    PROJECT_EXECUTION_LEGACY_MODEL: str = Field(
        default="gpt-5.6-luna",
        min_length=1,
        max_length=160,
        validation_alias="PROJECT_EXECUTION_LEGACY_MODEL",
    )
    PROJECT_EXECUTION_WEB_SEARCH_COST_USD: float = Field(
        default=0.01,
        ge=0.001,
        le=0.05,
        validation_alias="PROJECT_EXECUTION_WEB_SEARCH_COST_USD",
    )
    PROJECT_EXECUTION_RESEARCH_MODEL: str = Field(
        default="gpt-5.6-luna",
        min_length=1,
        max_length=160,
        validation_alias="PROJECT_EXECUTION_RESEARCH_MODEL",
    )
    PROJECT_EXECUTION_WORKER_POLL_SECONDS: int = Field(
        default=2,
        ge=1,
        le=60,
        validation_alias="PROJECT_EXECUTION_WORKER_POLL_SECONDS",
    )
    PROJECT_EXECUTION_JOB_LEASE_SECONDS: int = Field(
        default=900,
        ge=120,
        le=3600,
        validation_alias="PROJECT_EXECUTION_JOB_LEASE_SECONDS",
    )
    PROJECT_EXECUTION_HEARTBEAT_SECONDS: int = Field(
        default=10,
        ge=2,
        le=60,
        validation_alias="PROJECT_EXECUTION_HEARTBEAT_SECONDS",
    )
    PROJECT_EXECUTION_ADMISSION_CONCURRENCY: int = Field(
        default=8,
        ge=1,
        le=32,
        validation_alias="PROJECT_EXECUTION_ADMISSION_CONCURRENCY",
    )
    PROJECT_EXECUTION_ADMISSION_GLOBAL_LIMIT: int = Field(
        default=24,
        ge=1,
        le=64,
        validation_alias="PROJECT_EXECUTION_ADMISSION_GLOBAL_LIMIT",
    )
    PROJECT_EXECUTION_ADMISSION_WAIT_SECONDS: int = Field(
        default=30,
        ge=1,
        le=120,
        validation_alias="PROJECT_EXECUTION_ADMISSION_WAIT_SECONDS",
    )
    PROJECT_EXECUTION_ADMISSION_LEASE_SECONDS: int = Field(
        default=120,
        ge=30,
        le=600,
        validation_alias="PROJECT_EXECUTION_ADMISSION_LEASE_SECONDS",
    )
    PROJECT_EXECUTION_ADMISSION_RETRY_MILLISECONDS: int = Field(
        default=25,
        ge=5,
        le=1000,
        validation_alias="PROJECT_EXECUTION_ADMISSION_RETRY_MILLISECONDS",
    )
    PROJECT_EXECUTION_ADMISSION_REDIS_KEY: str = Field(
        default="aionex:project-execution:admission:v1",
        min_length=8,
        max_length=160,
        validation_alias="PROJECT_EXECUTION_ADMISSION_REDIS_KEY",
    )
    PROJECT_EXECUTION_WORKER_CAPACITY: int = Field(
        default=1,
        ge=1,
        le=16,
        validation_alias="PROJECT_EXECUTION_WORKER_CAPACITY",
    )
    PROJECT_EXECUTION_MAX_ATTEMPTS: int = Field(
        default=3,
        ge=1,
        le=10,
        validation_alias="PROJECT_EXECUTION_MAX_ATTEMPTS",
    )
    PROJECT_EXECUTION_RETRY_BASE_SECONDS: int = Field(
        default=5,
        ge=1,
        le=300,
        validation_alias="PROJECT_EXECUTION_RETRY_BASE_SECONDS",
    )
    PROJECT_EXECUTION_TENANT_ACTIVE_LIMIT: int = Field(
        default=2,
        ge=1,
        le=32,
        validation_alias="PROJECT_EXECUTION_TENANT_ACTIVE_LIMIT",
    )
    PROJECT_EXECUTION_RESOURCE_CLASSES: str = Field(
        default="project-build-cpu",
        min_length=1,
        max_length=512,
        validation_alias="PROJECT_EXECUTION_RESOURCE_CLASSES",
    )
    PROJECT_EXECUTION_WORKER_ID: str = Field(
        default="",
        max_length=160,
        validation_alias="PROJECT_EXECUTION_WORKER_ID",
    )
    PROJECT_EXECUTION_WORKER_STALE_SECONDS: int = Field(
        default=90,
        ge=30,
        le=900,
        validation_alias="PROJECT_EXECUTION_WORKER_STALE_SECONDS",
    )

    # Shared HMAC secret for the signed X-AIONEX-Plan priority headers sent to
    # the AIONEX AI gateway. Unset or unreadable: no headers (behaviour as before).
    AIONEX_AI_PLAN_SECRET_FILE: str = Field(
        default="",
        max_length=1024,
        validation_alias="AIONEX_AI_PLAN_SECRET_FILE",
    )
    THREE_D_RUNPOD_SECRET_FILE: str = Field(
        default="/run/secrets/aionex/runpod-gpu.env",
        validation_alias="THREE_D_RUNPOD_SECRET_FILE",
    )
    THREE_D_STORAGE_TYPE: str = Field(
        default="inherit",
        pattern=r"^(inherit|local|s3)$",
        validation_alias="THREE_D_STORAGE_TYPE",
    )
    THREE_D_STORAGE_ROOT: str = Field(
        default="/var/lib/aionex/three-d-assets",
        validation_alias="THREE_D_STORAGE_ROOT",
    )
    THREE_D_WORKER_POLL_SECONDS: int = Field(
        default=2, ge=1, le=60, validation_alias="THREE_D_WORKER_POLL_SECONDS"
    )
    THREE_D_JOB_LEASE_SECONDS: int = Field(
        default=180, ge=60, le=1800, validation_alias="THREE_D_JOB_LEASE_SECONDS"
    )
    THREE_D_WORKER_HEALTH_FILE: str = Field(
        default="/tmp/aionex-three-d-worker-health.json",
        validation_alias="THREE_D_WORKER_HEALTH_FILE",
    )
    THREE_D_GPU_COST_PER_SECOND_USD: float = Field(
        default=0.0002,
        ge=0.0,
        le=0.01,
        validation_alias="THREE_D_GPU_COST_PER_SECOND_USD",
    )
    THREE_D_MAX_OUTPUT_BYTES: int = Field(
        default=100 * 1024 * 1024,
        ge=1024 * 1024,
        le=500 * 1024 * 1024,
        validation_alias="THREE_D_MAX_OUTPUT_BYTES",
    )

    # Headless Blender conversions/previews (FR-16 / roadmap 2.4). Blender runs
    # only in the network-less three-d-converter sidecar; the worker reaches it
    # through this spool. Without a fresh, pinned sidecar heartbeat no extra
    # export format is produced or offered.
    THREE_D_BLENDER_ENABLED: bool = Field(
        default=True, validation_alias="THREE_D_BLENDER_ENABLED"
    )
    THREE_D_CONVERSION_SPOOL: str = Field(
        default="/var/lib/aionex/three-d-conversion",
        max_length=1024,
        validation_alias="THREE_D_CONVERSION_SPOOL",
    )
    THREE_D_CONVERTER_STATUS_MAX_AGE_SECONDS: int = Field(
        default=60, ge=15, le=600, validation_alias="THREE_D_CONVERTER_STATUS_MAX_AGE_SECONDS"
    )
    THREE_D_BLENDER_REQUIRED_SERIES: str = Field(
        default="5.2",
        pattern=r"^\d+\.\d+$",
        validation_alias="THREE_D_BLENDER_REQUIRED_SERIES",
    )
    THREE_D_CONVERSION_TIMEOUT_SECONDS: int = Field(
        default=120, ge=10, le=900, validation_alias="THREE_D_CONVERSION_TIMEOUT_SECONDS"
    )
    THREE_D_CONVERSION_MAX_INPUT_BYTES: int = Field(
        default=100 * 1024 * 1024,
        ge=1024 * 1024,
        le=500 * 1024 * 1024,
        validation_alias="THREE_D_CONVERSION_MAX_INPUT_BYTES",
    )
    THREE_D_CONVERSION_MAX_OUTPUT_BYTES: int = Field(
        default=200 * 1024 * 1024,
        ge=1024 * 1024,
        le=1024 * 1024 * 1024,
        validation_alias="THREE_D_CONVERSION_MAX_OUTPUT_BYTES",
    )
    THREE_D_CONVERSION_MAX_MESHES: int = Field(
        default=1024, ge=1, le=100_000, validation_alias="THREE_D_CONVERSION_MAX_MESHES"
    )
    THREE_D_CONVERSION_MAX_ACCESSOR_ELEMENTS: int = Field(
        default=50_000_000,
        ge=1000,
        le=500_000_000,
        validation_alias="THREE_D_CONVERSION_MAX_ACCESSOR_ELEMENTS",
    )
    THREE_D_CONVERSION_MAX_TEXTURE_EDGE: int = Field(
        default=8192, ge=256, le=16384, validation_alias="THREE_D_CONVERSION_MAX_TEXTURE_EDGE"
    )
    THREE_D_CONVERSION_MAX_TEXTURE_PIXELS: int = Field(
        default=128 * 1024 * 1024,
        ge=1024 * 1024,
        le=1024 * 1024 * 1024,
        validation_alias="THREE_D_CONVERSION_MAX_TEXTURE_PIXELS",
    )
    THREE_D_THUMBNAIL_SIZE: int = Field(
        default=512, ge=64, le=2048, validation_alias="THREE_D_THUMBNAIL_SIZE"
    )

    STUDIO_ASSET_ROOT: str = Field(
        default="/var/lib/aionex/studio-assets",
        validation_alias="STUDIO_ASSET_ROOT",
    )

    # Phase 36H realtime media runtime. Provider mutations stay fail-closed until
    # the dedicated production activation stack and secret files are present.
    REALTIME_MEDIA_LIVE_ENABLED: bool = Field(
        default=False, validation_alias="REALTIME_MEDIA_LIVE_ENABLED"
    )
    REALTIME_SIGNALING_URL: str = Field(
        default="wss://api.vip-e.net", validation_alias="REALTIME_SIGNALING_URL"
    )
    REALTIME_LIVEKIT_INTERNAL_URL: str = Field(
        default="http://realtime-livekit:7880",
        validation_alias="REALTIME_LIVEKIT_INTERNAL_URL",
    )
    REALTIME_LIVEKIT_API_KEY_FILE: str = Field(
        default="/run/realtime-secrets/livekit-api-key",
        validation_alias="REALTIME_LIVEKIT_API_KEY_FILE",
    )
    REALTIME_LIVEKIT_API_SECRET_FILE: str = Field(
        default="/run/realtime-secrets/livekit-api-secret",
        validation_alias="REALTIME_LIVEKIT_API_SECRET_FILE",
    )
    REALTIME_TURN_SHARED_SECRET_FILE: str = Field(
        default="/run/realtime-secrets/coturn-shared-secret",
        validation_alias="REALTIME_TURN_SHARED_SECRET_FILE",
    )
    REALTIME_TURN_PUBLIC_HOST: str = Field(
        default="127.0.0.1", validation_alias="REALTIME_TURN_PUBLIC_HOST"
    )
    REALTIME_TURN_PORT: int = Field(
        default=3478, ge=1, le=65535, validation_alias="REALTIME_TURN_PORT"
    )
    REALTIME_PROVIDER_TOKEN_TTL_SECONDS: int = Field(
        default=300, ge=30, le=900, validation_alias="REALTIME_PROVIDER_TOKEN_TTL_SECONDS"
    )
    REALTIME_TURN_CREDENTIAL_TTL_SECONDS: int = Field(
        default=600, ge=60, le=3600, validation_alias="REALTIME_TURN_CREDENTIAL_TTL_SECONDS"
    )
    REALTIME_RECORDING_ROOT: str = Field(
        default="/var/lib/aionex/realtime-recordings",
        validation_alias="REALTIME_RECORDING_ROOT",
    )
    REALTIME_RECORDING_MAX_BYTES: int = Field(
        default=2 * 1024 * 1024 * 1024,
        ge=1024 * 1024,
        le=20 * 1024 * 1024 * 1024,
        validation_alias="REALTIME_RECORDING_MAX_BYTES",
    )
    STUDIO_WORKER_POLL_SECONDS: int = Field(
        default=2, ge=1, le=60, validation_alias="STUDIO_WORKER_POLL_SECONDS"
    )
    STUDIO_JOB_LEASE_SECONDS: int = Field(
        default=300, ge=60, le=3600, validation_alias="STUDIO_JOB_LEASE_SECONDS"
    )
    STUDIO_WORKER_HEARTBEAT_SECONDS: int = Field(
        default=10, ge=2, le=60, validation_alias="STUDIO_WORKER_HEARTBEAT_SECONDS"
    )
    STUDIO_MAX_ARTIFACT_BYTES: int = Field(
        default=50 * 1024 * 1024,
        ge=1024 * 1024,
        le=500 * 1024 * 1024,
        validation_alias="STUDIO_MAX_ARTIFACT_BYTES",
    )
    STUDIO_WORKER_HEALTH_FILE: str = Field(
        default="/tmp/aionex-studio-worker-health.json",
        validation_alias="STUDIO_WORKER_HEALTH_FILE",
    )
    MEDIA_STORAGE_TYPE: str = Field(
        default="inherit", validation_alias="MEDIA_STORAGE_TYPE"
    )
    MEDIA_STORAGE_ROOT: str = Field(
        default="/var/lib/aionex/media-assets",
        validation_alias="MEDIA_STORAGE_ROOT",
    )
    MEDIA_MAX_OBJECT_BYTES: int = Field(
        default=2 * 1024 * 1024 * 1024,
        ge=1024 * 1024,
        le=50 * 1024 * 1024 * 1024,
        validation_alias="MEDIA_MAX_OBJECT_BYTES",
    )
    MEDIA_S3_BUCKET: Optional[str] = Field(
        default=None, validation_alias="MEDIA_S3_BUCKET"
    )
    MEDIA_S3_REGION: Optional[str] = Field(
        default=None, validation_alias="MEDIA_S3_REGION"
    )
    MEDIA_S3_ENDPOINT_URL: Optional[str] = Field(
        default=None, validation_alias="MEDIA_S3_ENDPOINT_URL"
    )
    MEDIA_S3_ACCESS_KEY_ID: Optional[str] = Field(
        default=None, validation_alias="MEDIA_S3_ACCESS_KEY_ID"
    )
    MEDIA_S3_SECRET_ACCESS_KEY: Optional[str] = Field(
        default=None, validation_alias="MEDIA_S3_SECRET_ACCESS_KEY"
    )
    MEDIA_FFMPEG_TARGET_VERSION: str = Field(
        default="9.0", validation_alias="MEDIA_FFMPEG_TARGET_VERSION"
    )
    MEDIA_FFMPEG_BINARY: str = Field(
        default="/opt/ffmpeg/bin/ffmpeg", validation_alias="MEDIA_FFMPEG_BINARY"
    )
    MEDIA_FFPROBE_BINARY: str = Field(
        default="/opt/ffmpeg/bin/ffprobe", validation_alias="MEDIA_FFPROBE_BINARY"
    )
    MEDIA_RENDER_WORKER_ID: str = Field(
        default="", validation_alias="MEDIA_RENDER_WORKER_ID"
    )
    MEDIA_RENDER_POLL_SECONDS: int = Field(
        default=2, ge=1, le=60, validation_alias="MEDIA_RENDER_POLL_SECONDS"
    )
    MEDIA_RENDER_LEASE_SECONDS: int = Field(
        default=300, ge=30, le=3600, validation_alias="MEDIA_RENDER_LEASE_SECONDS"
    )
    MEDIA_RENDER_TIMEOUT_SECONDS: int = Field(
        default=900, ge=10, le=7200, validation_alias="MEDIA_RENDER_TIMEOUT_SECONDS"
    )
    MEDIA_RENDER_TEMP_ROOT: str = Field(
        default="/tmp/aionex-media-render", validation_alias="MEDIA_RENDER_TEMP_ROOT"
    )
    MEDIA_RENDER_WORKER_HEALTH_FILE: str = Field(
        default="/tmp/aionex-media-render-worker-health.json",
        validation_alias="MEDIA_RENDER_WORKER_HEALTH_FILE",
    )
    MEDIA_HARDWARE_ADAPTER_ALLOWLIST: str = Field(
        default="software", validation_alias="MEDIA_HARDWARE_ADAPTER_ALLOWLIST"
    )
    MEDIA_RENDER_DRM_DEVICE: str = Field(
        default="/dev/dri/renderD128", validation_alias="MEDIA_RENDER_DRM_DEVICE"
    )
    DESIGN_IMAGE_LIVE_ENABLED: bool = Field(
        default=False, validation_alias="DESIGN_IMAGE_LIVE_ENABLED"
    )
    DESIGN_IMAGE_WORKER_ID: str = Field(
        default="", validation_alias="DESIGN_IMAGE_WORKER_ID"
    )
    DESIGN_IMAGE_POLL_SECONDS: int = Field(
        default=2, ge=1, le=60, validation_alias="DESIGN_IMAGE_POLL_SECONDS"
    )
    DESIGN_IMAGE_LEASE_SECONDS: int = Field(
        default=300, ge=30, le=3600, validation_alias="DESIGN_IMAGE_LEASE_SECONDS"
    )
    DESIGN_IMAGE_PROVIDER_TIMEOUT_SECONDS: int = Field(
        default=180, ge=10, le=900, validation_alias="DESIGN_IMAGE_PROVIDER_TIMEOUT_SECONDS"
    )
    DESIGN_IMAGE_WORKER_HEALTH_FILE: str = Field(
        default="/tmp/aionex-design-image-worker-health.json",
        validation_alias="DESIGN_IMAGE_WORKER_HEALTH_FILE",
    )
    DESIGN_IMAGE_SHARP_NODE_BINARY: str = Field(
        default="/usr/bin/node", validation_alias="DESIGN_IMAGE_SHARP_NODE_BINARY"
    )
    DESIGN_IMAGE_SHARP_SCRIPT: str = Field(
        default="/opt/aionex-image-tools/derivative.mjs",
        validation_alias="DESIGN_IMAGE_SHARP_SCRIPT",
    )
    DESIGN_IMAGE_SHARP_TIMEOUT_SECONDS: int = Field(
        default=120, ge=5, le=600, validation_alias="DESIGN_IMAGE_SHARP_TIMEOUT_SECONDS"
    )
    DESIGN_IMAGE_SHARP_TEMP_ROOT: str = Field(
        default="/tmp/aionex-image-derivatives",
        validation_alias="DESIGN_IMAGE_SHARP_TEMP_ROOT",
    )
    DESIGN_IMAGE_DERIVATIVE_ENABLED: bool = Field(
        default=False, validation_alias="DESIGN_IMAGE_DERIVATIVE_ENABLED"
    )
    DESIGN_IMAGE_DERIVATIVE_WORKER_ID: str = Field(
        default="", validation_alias="DESIGN_IMAGE_DERIVATIVE_WORKER_ID"
    )
    DESIGN_IMAGE_DERIVATIVE_POLL_SECONDS: int = Field(
        default=2, ge=1, le=60, validation_alias="DESIGN_IMAGE_DERIVATIVE_POLL_SECONDS"
    )
    DESIGN_IMAGE_DERIVATIVE_LEASE_SECONDS: int = Field(
        default=180, ge=30, le=3600, validation_alias="DESIGN_IMAGE_DERIVATIVE_LEASE_SECONDS"
    )
    DESIGN_IMAGE_DERIVATIVE_WORKER_HEALTH_FILE: str = Field(
        default="/tmp/aionex-design-image-derivative-worker-health.json",
        validation_alias="DESIGN_IMAGE_DERIVATIVE_WORKER_HEALTH_FILE",
    )
    AUDIO_SPEECH_LIVE_ENABLED: bool = Field(
        default=False, validation_alias="AUDIO_SPEECH_LIVE_ENABLED"
    )
    AUDIO_SPEECH_WORKER_ID: str = Field(
        default="", validation_alias="AUDIO_SPEECH_WORKER_ID"
    )
    AUDIO_SPEECH_POLL_SECONDS: int = Field(
        default=3, ge=1, le=60, validation_alias="AUDIO_SPEECH_POLL_SECONDS"
    )
    AUDIO_SPEECH_LEASE_SECONDS: int = Field(
        default=300, ge=30, le=3600, validation_alias="AUDIO_SPEECH_LEASE_SECONDS"
    )
    AUDIO_SPEECH_PROVIDER_TIMEOUT_SECONDS: int = Field(
        default=90,
        ge=10,
        le=300,
        validation_alias="AUDIO_SPEECH_PROVIDER_TIMEOUT_SECONDS",
    )
    AUDIO_SPEECH_MAX_PROVIDER_BYTES: int = Field(
        default=33_554_432,
        ge=1_048_576,
        le=134_217_728,
        validation_alias="AUDIO_SPEECH_MAX_PROVIDER_BYTES",
    )
    AUDIO_SPEECH_WORKER_HEALTH_FILE: str = Field(
        default="/tmp/aionex-audio-speech-worker-health.json",
        validation_alias="AUDIO_SPEECH_WORKER_HEALTH_FILE",
    )
    AUDIO_TRANSCRIPT_LIVE_ENABLED: bool = Field(
        default=False, validation_alias="AUDIO_TRANSCRIPT_LIVE_ENABLED"
    )
    AUDIO_TRANSCRIPT_WORKER_ID: str = Field(
        default="", validation_alias="AUDIO_TRANSCRIPT_WORKER_ID"
    )
    AUDIO_TRANSCRIPT_POLL_SECONDS: int = Field(
        default=3, ge=1, le=60, validation_alias="AUDIO_TRANSCRIPT_POLL_SECONDS"
    )
    AUDIO_TRANSCRIPT_LEASE_SECONDS: int = Field(
        default=300, ge=30, le=3600, validation_alias="AUDIO_TRANSCRIPT_LEASE_SECONDS"
    )
    AUDIO_TRANSCRIPT_PROVIDER_TIMEOUT_SECONDS: int = Field(
        default=120,
        ge=10,
        le=600,
        validation_alias="AUDIO_TRANSCRIPT_PROVIDER_TIMEOUT_SECONDS",
    )
    AUDIO_TRANSCRIPT_MAX_SOURCE_BYTES: int = Field(
        default=20_971_520,
        ge=1_048_576,
        le=26_214_400,
        validation_alias="AUDIO_TRANSCRIPT_MAX_SOURCE_BYTES",
    )
    AUDIO_TRANSCRIPT_MAX_DURATION_SECONDS: int = Field(
        default=600,
        ge=1,
        le=3600,
        validation_alias="AUDIO_TRANSCRIPT_MAX_DURATION_SECONDS",
    )
    AUDIO_TRANSCRIPT_WORKER_HEALTH_FILE: str = Field(
        default="/tmp/aionex-audio-transcript-worker-health.json",
        validation_alias="AUDIO_TRANSCRIPT_WORKER_HEALTH_FILE",
    )
    AUDIO_DUBBING_LIVE_ENABLED: bool = Field(
        default=False, validation_alias="AUDIO_DUBBING_LIVE_ENABLED"
    )
    AUDIO_DUBBING_WORKER_ID: str = Field(
        default="", validation_alias="AUDIO_DUBBING_WORKER_ID"
    )
    AUDIO_DUBBING_POLL_SECONDS: int = Field(
        default=3, ge=1, le=60, validation_alias="AUDIO_DUBBING_POLL_SECONDS"
    )
    AUDIO_DUBBING_LEASE_SECONDS: int = Field(
        default=300, ge=30, le=3600, validation_alias="AUDIO_DUBBING_LEASE_SECONDS"
    )
    AUDIO_DUBBING_PROVIDER_TIMEOUT_SECONDS: int = Field(
        default=120,
        ge=10,
        le=300,
        validation_alias="AUDIO_DUBBING_PROVIDER_TIMEOUT_SECONDS",
    )
    AUDIO_DUBBING_MAX_TRANSCRIPT_BYTES: int = Field(
        default=33_554_432,
        ge=1_048_576,
        le=134_217_728,
        validation_alias="AUDIO_DUBBING_MAX_TRANSCRIPT_BYTES",
    )
    AUDIO_DUBBING_WORKER_HEALTH_FILE: str = Field(
        default="/tmp/aionex-audio-dubbing-worker-health.json",
        validation_alias="AUDIO_DUBBING_WORKER_HEALTH_FILE",
    )
    AUDIO_MUSIC_LIVE_ENABLED: bool = Field(
        default=False, validation_alias="AUDIO_MUSIC_LIVE_ENABLED"
    )
    AUDIO_MUSIC_WORKER_ID: str = Field(
        default="", validation_alias="AUDIO_MUSIC_WORKER_ID"
    )
    AUDIO_MUSIC_POLL_SECONDS: int = Field(
        default=3, ge=1, le=60, validation_alias="AUDIO_MUSIC_POLL_SECONDS"
    )
    AUDIO_MUSIC_LEASE_SECONDS: int = Field(
        default=300, ge=30, le=3600, validation_alias="AUDIO_MUSIC_LEASE_SECONDS"
    )
    AUDIO_MUSIC_PROVIDER_TIMEOUT_SECONDS: int = Field(
        default=240,
        ge=30,
        le=900,
        validation_alias="AUDIO_MUSIC_PROVIDER_TIMEOUT_SECONDS",
    )
    AUDIO_MUSIC_MAX_PROVIDER_BYTES: int = Field(
        default=67_108_864,
        ge=1_048_576,
        le=268_435_456,
        validation_alias="AUDIO_MUSIC_MAX_PROVIDER_BYTES",
    )
    AUDIO_MUSIC_WORKER_HEALTH_FILE: str = Field(
        default="/tmp/aionex-audio-music-worker-health.json",
        validation_alias="AUDIO_MUSIC_WORKER_HEALTH_FILE",
    )
    REPLICATE_API_TOKEN: Optional[str] = Field(
        default=None, validation_alias="REPLICATE_API_TOKEN"
    )
    AUDIO_MUSIC_REPLICATE_BASE_URL: str = Field(
        default="https://api.replicate.com",
        validation_alias="AUDIO_MUSIC_REPLICATE_BASE_URL",
    )
    STABILITY_API_KEY: str | None = Field(
        default=None, validation_alias="STABILITY_API_KEY"
    )
    AUDIO_MUSIC_STABILITY_BASE_URL: str = Field(
        default="https://api.stability.ai",
        validation_alias="AUDIO_MUSIC_STABILITY_BASE_URL",
    )
    AUDIO_MUSIC_MAX_POLLS: int = Field(
        default=200, ge=10, le=2_000, validation_alias="AUDIO_MUSIC_MAX_POLLS"
    )
    AUDIO_SONG_LIVE_ENABLED: bool = Field(
        default=False, validation_alias="AUDIO_SONG_LIVE_ENABLED"
    )
    AUDIO_SONG_WORKER_ID: str = Field(
        default="", max_length=160, validation_alias="AUDIO_SONG_WORKER_ID"
    )
    AUDIO_SONG_POLL_SECONDS: int = Field(
        default=5, ge=1, le=60, validation_alias="AUDIO_SONG_POLL_SECONDS"
    )
    AUDIO_SONG_LEASE_SECONDS: int = Field(
        default=300, ge=30, le=3_600, validation_alias="AUDIO_SONG_LEASE_SECONDS"
    )
    AUDIO_SONG_PROVIDER_TIMEOUT_SECONDS: int = Field(
        default=90, ge=10, le=300, validation_alias="AUDIO_SONG_PROVIDER_TIMEOUT_SECONDS"
    )
    AUDIO_SONG_PROVIDER_POLL_TIMEOUT_SECONDS: int = Field(
        default=30, ge=5, le=120,
        validation_alias="AUDIO_SONG_PROVIDER_POLL_TIMEOUT_SECONDS",
    )
    AUDIO_SONG_DOWNLOAD_TIMEOUT_SECONDS: int = Field(
        default=180, ge=10, le=600,
        validation_alias="AUDIO_SONG_DOWNLOAD_TIMEOUT_SECONDS",
    )
    AUDIO_SONG_MAX_PROVIDER_BYTES: int = Field(
        default=268_435_456,
        ge=1_048_576,
        le=536_870_912,
        validation_alias="AUDIO_SONG_MAX_PROVIDER_BYTES",
    )
    AUDIO_SONG_MAX_POLLS: int = Field(
        default=240, ge=10, le=2_000, validation_alias="AUDIO_SONG_MAX_POLLS"
    )
    AUDIO_SONG_WORKER_HEALTH_FILE: str = Field(
        default="/tmp/aionex-audio-song-worker-health.json",
        validation_alias="AUDIO_SONG_WORKER_HEALTH_FILE",
    )
    AUDIO_SONG_RUNPOD_SECRET_FILE: str = Field(
        default="/run/secrets/aionex/runpod-gpu.env",
        validation_alias="AUDIO_SONG_RUNPOD_SECRET_FILE",
    )
    AUDIO_SONG_ARTIFACT_BRIDGE_ROOT: str = Field(
        default="/var/lib/aionex/audio-song-provider-ingress",
        validation_alias="AUDIO_SONG_ARTIFACT_BRIDGE_ROOT",
    )
    AUDIO_SONG_ARTIFACT_BRIDGE_MAX_BYTES: int = Field(
        default=50_331_648,
        ge=1_048_576,
        le=67_108_864,
        validation_alias="AUDIO_SONG_ARTIFACT_BRIDGE_MAX_BYTES",
    )
    AUDIO_SONG_ARTIFACT_TOKEN_TTL_SECONDS: int = Field(
        default=1_800,
        ge=300,
        le=3_600,
        validation_alias="AUDIO_SONG_ARTIFACT_TOKEN_TTL_SECONDS",
    )
    AUDIO_SONG_ARTIFACT_RETENTION_SECONDS: int = Field(
        default=3_600,
        ge=300,
        le=86_400,
        validation_alias="AUDIO_SONG_ARTIFACT_RETENTION_SECONDS",
    )
    IDENTITY_MEDIA_LIVE_ENABLED: bool = Field(
        default=False, validation_alias="IDENTITY_MEDIA_LIVE_ENABLED"
    )
    # Owner flag: let normal users submit operations whose runtime exists but
    # whose Phase 36 acceptance is still pending (voice_transform, face_swap).
    # Off by default; the Super Owner can always run acceptance executions.
    # Owner decision 2026-11-27: at most this many identity-media executions per organization
    # in any rolling 24 hours (each one is already capped at 25 USD).
    IDENTITY_MEDIA_DAILY_EXECUTIONS_PER_ORG: int = Field(
        default=5, ge=0, le=500, validation_alias="IDENTITY_MEDIA_DAILY_EXECUTIONS_PER_ORG"
    )
    IDENTITY_MEDIA_UNACCEPTED_OPERATIONS_PUBLIC: bool = Field(
        default=False, validation_alias="IDENTITY_MEDIA_UNACCEPTED_OPERATIONS_PUBLIC"
    )
    IDENTITY_MEDIA_WORKER_ID: str = Field(
        default="", validation_alias="IDENTITY_MEDIA_WORKER_ID"
    )
    IDENTITY_MEDIA_POLL_SECONDS: int = Field(
        default=3, ge=1, le=60, validation_alias="IDENTITY_MEDIA_POLL_SECONDS"
    )
    IDENTITY_MEDIA_LEASE_SECONDS: int = Field(
        default=300, ge=30, le=3600, validation_alias="IDENTITY_MEDIA_LEASE_SECONDS"
    )
    IDENTITY_MEDIA_PROVIDER_TIMEOUT_SECONDS: int = Field(
        default=90, ge=10, le=300, validation_alias="IDENTITY_MEDIA_PROVIDER_TIMEOUT_SECONDS"
    )
    IDENTITY_MEDIA_MAX_PROVIDER_BYTES: int = Field(
        default=268_435_456, ge=1_048_576, le=536_870_912,
        validation_alias="IDENTITY_MEDIA_MAX_PROVIDER_BYTES",
    )
    IDENTITY_MEDIA_MAX_POLLS: int = Field(
        default=240, ge=10, le=2000, validation_alias="IDENTITY_MEDIA_MAX_POLLS"
    )
    IDENTITY_MEDIA_WORKER_HEALTH_FILE: str = Field(
        default="/tmp/aionex-identity-media-worker-health.json",
        validation_alias="IDENTITY_MEDIA_WORKER_HEALTH_FILE",
    )
    VIDEO_EXECUTION_LIVE_ENABLED: bool = Field(
        default=False, validation_alias="VIDEO_EXECUTION_LIVE_ENABLED"
    )
    VIDEO_EXECUTION_WORKER_ID: str = Field(
        default="", validation_alias="VIDEO_EXECUTION_WORKER_ID"
    )
    VIDEO_EXECUTION_POLL_SECONDS: int = Field(
        default=5, ge=1, le=60, validation_alias="VIDEO_EXECUTION_POLL_SECONDS"
    )
    VIDEO_EXECUTION_LEASE_SECONDS: int = Field(
        default=300, ge=30, le=3600, validation_alias="VIDEO_EXECUTION_LEASE_SECONDS"
    )
    VIDEO_EXECUTION_PROVIDER_TIMEOUT_SECONDS: int = Field(
        default=60, ge=10, le=300, validation_alias="VIDEO_EXECUTION_PROVIDER_TIMEOUT_SECONDS"
    )
    VIDEO_EXECUTION_DOWNLOAD_TIMEOUT_SECONDS: int = Field(
        default=180, ge=30, le=900, validation_alias="VIDEO_EXECUTION_DOWNLOAD_TIMEOUT_SECONDS"
    )
    VIDEO_EXECUTION_MAX_PROVIDER_BYTES: int = Field(
        default=268_435_456, ge=1_048_576, le=1_073_741_824, validation_alias="VIDEO_EXECUTION_MAX_PROVIDER_BYTES"
    )
    VIDEO_EXECUTION_RECONCILE_WINDOW_SECONDS: int = Field(
        default=180, ge=30, le=1800, validation_alias="VIDEO_EXECUTION_RECONCILE_WINDOW_SECONDS"
    )
    VIDEO_EXECUTION_WORKER_HEALTH_FILE: str = Field(
        default="/tmp/aionex-video-execution-worker-health.json",
        validation_alias="VIDEO_EXECUTION_WORKER_HEALTH_FILE",
    )
    VIDEO_EXECUTION_TEMP_ROOT: str = Field(
        default="/tmp/aionex-video-provider", validation_alias="VIDEO_EXECUTION_TEMP_ROOT"
    )
    VIDEO_EXECUTION_FFPROBE_TIMEOUT_SECONDS: int = Field(
        default=30, ge=5, le=120, validation_alias="VIDEO_EXECUTION_FFPROBE_TIMEOUT_SECONDS"
    )
    MOBILE_RELEASE_ROOT: str = Field(
        default="/var/lib/aionex/mobile-releases",
        validation_alias="MOBILE_RELEASE_ROOT",
    )

    REDIS_URL: str = Field(
        default="redis://localhost:6379/0", validation_alias="REDIS_URL"
    )
    REDIS_POOL_SIZE: int = Field(
        default=10, ge=3, le=1000, validation_alias="REDIS_POOL_SIZE"
    )
    REDIS_POOL_WAIT_SECONDS: float = Field(
        default=5.0, ge=0.1, le=30.0, validation_alias="REDIS_POOL_WAIT_SECONDS"
    )

    ACCESS_TOKEN_EXPIRE_MINUTES: int = Field(
        default=30, validation_alias="ACCESS_TOKEN_EXPIRE_MINUTES"
    )
    REFRESH_TOKEN_EXPIRE_DAYS: int = Field(
        default=7, validation_alias="REFRESH_TOKEN_EXPIRE_DAYS"
    )
    ALGORITHM: str = Field(default="HS256", validation_alias="ALGORITHM")
    MFA_ENABLED: bool = Field(default=True, validation_alias="MFA_ENABLED")
    PASSWORD_MIN_LENGTH: int = Field(default=12, validation_alias="PASSWORD_MIN_LENGTH")
    # Argon2id (64 MiB, t=3) is CPU and memory heavy. Hashes run on a small
    # dedicated thread pool per API process so a login burst never blocks the
    # asyncio event loop (gate 6.1 capacity finding). The bound also caps the
    # transient Argon2 memory at threads x 64 MiB per process.
    PASSWORD_HASH_THREADS: int = Field(
        default=2, ge=1, le=16, validation_alias="PASSWORD_HASH_THREADS"
    )
    PASSWORD_RESET_EXPIRE_MINUTES: int = Field(
        default=30, ge=5, le=1440, validation_alias="PASSWORD_RESET_EXPIRE_MINUTES"
    )
    PASSWORD_RESET_URL_BASE: str = Field(
        default="https://ai.vip-e.net/en/reset-password",
        validation_alias="PASSWORD_RESET_URL_BASE",
    )

    CORS_ORIGINS: List[str] = Field(
        default=["http://localhost:3000", "https://aionex.io"],
        validation_alias="CORS_ORIGINS",
    )

    OPENAI_API_KEY: Optional[str] = Field(
        default=None, validation_alias="OPENAI_API_KEY"
    )
    ANTHROPIC_API_KEY: Optional[str] = Field(
        default=None, validation_alias="ANTHROPIC_API_KEY"
    )
    GOOGLE_API_KEY: Optional[str] = Field(
        default=None, validation_alias="GOOGLE_API_KEY"
    )
    OPENROUTER_API_KEY: Optional[str] = Field(
        default=None, validation_alias="OPENROUTER_API_KEY"
    )
    MISTRAL_API_KEY: Optional[str] = Field(default=None, validation_alias="MISTRAL_API_KEY")
    COHERE_API_KEY: Optional[str] = Field(default=None, validation_alias="COHERE_API_KEY")
    XAI_API_KEY: Optional[str] = Field(default=None, validation_alias="XAI_API_KEY")
    DEEPSEEK_API_KEY: Optional[str] = Field(default=None, validation_alias="DEEPSEEK_API_KEY")
    GROQ_API_KEY: Optional[str] = Field(default=None, validation_alias="GROQ_API_KEY")
    TOGETHER_API_KEY: Optional[str] = Field(default=None, validation_alias="TOGETHER_API_KEY")
    FIREWORKS_API_KEY: Optional[str] = Field(default=None, validation_alias="FIREWORKS_API_KEY")
    HUGGINGFACE_API_KEY: Optional[str] = Field(default=None, validation_alias=AliasChoices("HUGGINGFACE_API_KEY", "HF_TOKEN"))
    AZURE_OPENAI_API_KEY: Optional[str] = Field(default=None, validation_alias="AZURE_OPENAI_API_KEY")
    AZURE_OPENAI_ENDPOINT: Optional[str] = Field(default=None, validation_alias="AZURE_OPENAI_ENDPOINT")
    AWS_BEDROCK_REGION: Optional[str] = Field(default=None, validation_alias="AWS_BEDROCK_REGION")
    AWS_SESSION_TOKEN: Optional[str] = Field(default=None, validation_alias="AWS_SESSION_TOKEN")

    SENTRY_DSN: Optional[str] = Field(default=None, validation_alias="SENTRY_DSN")
    PROMETHEUS_ENABLED: bool = Field(
        default=True, validation_alias="PROMETHEUS_ENABLED"
    )
    LOG_LEVEL: str = Field(default="INFO", validation_alias="LOG_LEVEL")

    SMTP_HOST: Optional[str] = Field(default=None, validation_alias="SMTP_HOST")
    SMTP_PORT: int = Field(default=587, validation_alias="SMTP_PORT")
    SMTP_USER: Optional[str] = Field(default=None, validation_alias="SMTP_USER")
    SMTP_FROM_EMAIL: Optional[str] = Field(
        default=None, validation_alias="SMTP_FROM_EMAIL"
    )
    SMTP_PASSWORD: Optional[str] = Field(default=None, validation_alias="SMTP_PASSWORD")
    SMTP_TLS: bool = Field(default=True, validation_alias="SMTP_TLS")
    SMTP_SSL: bool = Field(default=False, validation_alias="SMTP_SSL")
    WHATSAPP_ACCESS_TOKEN: Optional[str] = Field(
        default=None, validation_alias="WHATSAPP_ACCESS_TOKEN"
    )
    WHATSAPP_PHONE_NUMBER_ID: Optional[str] = Field(
        default=None, validation_alias="WHATSAPP_PHONE_NUMBER_ID"
    )
    WHATSAPP_API_BASE: Optional[str] = Field(
        default=None, validation_alias="WHATSAPP_API_BASE"
    )

    STORAGE_TYPE: str = Field(default="local", validation_alias="STORAGE_TYPE")
    AWS_ACCESS_KEY_ID: Optional[str] = Field(
        default=None, validation_alias="AWS_ACCESS_KEY_ID"
    )
    AWS_SECRET_ACCESS_KEY: Optional[str] = Field(
        default=None, validation_alias="AWS_SECRET_ACCESS_KEY"
    )
    AWS_S3_BUCKET: Optional[str] = Field(default=None, validation_alias="AWS_S3_BUCKET")
    AWS_S3_REGION: Optional[str] = Field(default=None, validation_alias="AWS_S3_REGION")

    APP_STORE_BUNDLE_ID: Optional[str] = Field(default=None, validation_alias="APP_STORE_BUNDLE_ID")
    APP_STORE_ISSUER_ID: Optional[str] = Field(default=None, validation_alias="APP_STORE_ISSUER_ID")
    APP_STORE_KEY_ID: Optional[str] = Field(default=None, validation_alias="APP_STORE_KEY_ID")
    APP_STORE_PRIVATE_KEY: Optional[str] = Field(default=None, validation_alias="APP_STORE_PRIVATE_KEY")
    APP_STORE_APPLE_ID: Optional[int] = Field(default=None, validation_alias="APP_STORE_APPLE_ID")
    APP_STORE_ENVIRONMENT: str = Field(default="sandbox", validation_alias="APP_STORE_ENVIRONMENT")
    APP_STORE_ROOT_CERTIFICATES_DIR: Optional[str] = Field(default=None, validation_alias="APP_STORE_ROOT_CERTIFICATES_DIR")
    GOOGLE_PLAY_PACKAGE_NAME: Optional[str] = Field(default=None, validation_alias="GOOGLE_PLAY_PACKAGE_NAME")
    GOOGLE_PLAY_SERVICE_ACCOUNT_JSON: Optional[str] = Field(default=None, validation_alias="GOOGLE_PLAY_SERVICE_ACCOUNT_JSON")
    GOOGLE_PLAY_PUBSUB_AUDIENCE: Optional[str] = Field(default=None, validation_alias="GOOGLE_PLAY_PUBSUB_AUDIENCE")
    GOOGLE_PLAY_PUBSUB_SERVICE_ACCOUNT_EMAIL: Optional[str] = Field(default=None, validation_alias="GOOGLE_PLAY_PUBSUB_SERVICE_ACCOUNT_EMAIL")

    STRIPE_SECRET_KEY: Optional[str] = Field(
        default=None, validation_alias="STRIPE_SECRET_KEY"
    )
    STRIPE_WEBHOOK_SECRET: Optional[str] = Field(
        default=None, validation_alias="STRIPE_WEBHOOK_SECRET"
    )
    PAYMENTS_ENVIRONMENT: str = Field(
        default="sandbox", validation_alias=AliasChoices("PAYMENTS_ENVIRONMENT", "PAYMENTS_ENV")
    )
    PAYMENTS_DEFAULT_CURRENCY: str = Field(
        default="USD", validation_alias="PAYMENTS_DEFAULT_CURRENCY"
    )
    PAYMENTS_SUCCESS_URL: str = Field(
        default="https://ai.vip-e.net/en/billing?checkout=success",
        validation_alias="PAYMENTS_SUCCESS_URL",
    )
    PAYMENTS_CANCEL_URL: str = Field(
        default="https://ai.vip-e.net/en/billing?checkout=cancelled",
        validation_alias="PAYMENTS_CANCEL_URL",
    )
    PAYMENTS_WEBHOOK_TOLERANCE_SECONDS: int = Field(
        default=300,
        ge=30,
        le=3600,
        validation_alias="PAYMENTS_WEBHOOK_TOLERANCE_SECONDS",
    )
    STRIPE_API_BASE: str = Field(
        default="https://api.stripe.com", validation_alias="STRIPE_API_BASE"
    )
    # P5.3: portal return URLs are built per locale as
    # ``<base>/<locale>/billing?checkout=...`` for Stripe Checkout and the
    # Stripe customer portal.
    PAYMENTS_PORTAL_BASE_URL: str = Field(
        default="https://ai.vip-e.net", validation_alias="PAYMENTS_PORTAL_BASE_URL"
    )
    # Stripe Tax (automatic_tax). When off, a local exclusive tax rate must be
    # mapped to a Stripe tax rate in STRIPE_TAX_RATES ("LOCALCODE=txr_...,...").
    STRIPE_AUTOMATIC_TAX: bool = Field(
        default=False, validation_alias="STRIPE_AUTOMATIC_TAX"
    )
    STRIPE_TAX_RATES: str = Field(default="", validation_alias="STRIPE_TAX_RATES")
    STRIPE_PORTAL_CONFIGURATION_ID: Optional[str] = Field(
        default=None, validation_alias="STRIPE_PORTAL_CONFIGURATION_ID"
    )
    PAYPAL_CLIENT_ID: Optional[str] = Field(
        default=None, validation_alias="PAYPAL_CLIENT_ID"
    )
    PAYPAL_CLIENT_SECRET: Optional[str] = Field(
        default=None, validation_alias="PAYPAL_CLIENT_SECRET"
    )
    PAYPAL_WEBHOOK_ID: Optional[str] = Field(
        default=None, validation_alias="PAYPAL_WEBHOOK_ID"
    )
    PAYPAL_API_BASE: str = Field(
        default="https://api-m.sandbox.paypal.com", validation_alias=AliasChoices("PAYPAL_API_BASE", "PAYPAL_BASE_URL")
    )
    PADDLE_API_KEY: Optional[str] = Field(
        default=None, validation_alias="PADDLE_API_KEY"
    )
    PADDLE_WEBHOOK_SECRET: Optional[str] = Field(
        default=None, validation_alias="PADDLE_WEBHOOK_SECRET"
    )
    PADDLE_API_BASE: str = Field(
        default="https://sandbox-api.paddle.com", validation_alias="PADDLE_API_BASE"
    )
    PAYMOB_API_KEY: Optional[str] = Field(
        default=None, validation_alias="PAYMOB_API_KEY"
    )
    PAYMOB_WEBHOOK_SECRET: Optional[str] = Field(
        default=None, validation_alias="PAYMOB_WEBHOOK_SECRET"
    )
    FAWRY_API_KEY: Optional[str] = Field(default=None, validation_alias="FAWRY_API_KEY")
    FAWRY_WEBHOOK_SECRET: Optional[str] = Field(
        default=None, validation_alias="FAWRY_WEBHOOK_SECRET"
    )
    STC_PAY_API_KEY: Optional[str] = Field(
        default=None, validation_alias="STC_PAY_API_KEY"
    )
    STC_PAY_WEBHOOK_SECRET: Optional[str] = Field(
        default=None, validation_alias="STC_PAY_WEBHOOK_SECRET"
    )
    BANK_TRANSFER_BANK_NAME: Optional[str] = Field(
        default=None, validation_alias="BANK_TRANSFER_BANK_NAME"
    )
    BANK_TRANSFER_ACCOUNT_NAME: Optional[str] = Field(
        default=None, validation_alias="BANK_TRANSFER_ACCOUNT_NAME"
    )
    BANK_TRANSFER_IBAN: Optional[str] = Field(
        default=None, validation_alias="BANK_TRANSFER_IBAN"
    )
    BANK_TRANSFER_SWIFT: Optional[str] = Field(
        default=None, validation_alias="BANK_TRANSFER_SWIFT"
    )

    FIREBASE_PROJECT_ID: Optional[str] = Field(
        default=None, validation_alias="FIREBASE_PROJECT_ID"
    )
    FIREBASE_WEB_API_KEY: Optional[str] = Field(
        default=None, validation_alias="FIREBASE_WEB_API_KEY"
    )
    FIREBASE_AUTH_DOMAIN: Optional[str] = Field(
        default=None, validation_alias="FIREBASE_AUTH_DOMAIN"
    )
    FIREBASE_STORAGE_BUCKET: Optional[str] = Field(
        default=None, validation_alias="FIREBASE_STORAGE_BUCKET"
    )
    FIREBASE_MESSAGING_SENDER_ID: Optional[str] = Field(
        default=None, validation_alias="FIREBASE_MESSAGING_SENDER_ID"
    )
    FIREBASE_APP_ID: Optional[str] = Field(
        default=None, validation_alias="FIREBASE_APP_ID"
    )
    FIREBASE_MEASUREMENT_ID: Optional[str] = Field(
        default=None, validation_alias="FIREBASE_MEASUREMENT_ID"
    )
    FIREBASE_ADMIN_CREDENTIALS_JSON: Optional[str] = Field(
        default=None, validation_alias="FIREBASE_ADMIN_CREDENTIALS_JSON"
    )
    FIREBASE_PHONE_TOKEN_MAX_AGE_SECONDS: int = Field(
        default=900,
        ge=60,
        le=3600,
        validation_alias="FIREBASE_PHONE_TOKEN_MAX_AGE_SECONDS",
    )
    FIREBASE_SOCIAL_PROVIDERS: List[str] = Field(
        default=["google", "apple", "facebook", "x", "instagram"],
        validation_alias="FIREBASE_SOCIAL_PROVIDERS",
    )
    FIREBASE_SOCIAL_PROVIDER_IDS: Dict[str, str] = Field(
        default={
            "google": "google.com",
            "apple": "apple.com",
            "facebook": "facebook.com",
            "x": "twitter.com",
            "instagram": "oidc.instagram",
        },
        validation_alias="FIREBASE_SOCIAL_PROVIDER_IDS",
    )
    FIREBASE_SOCIAL_TOKEN_MAX_AGE_SECONDS: int = Field(
        default=300,
        ge=60,
        le=1800,
        validation_alias="FIREBASE_SOCIAL_TOKEN_MAX_AGE_SECONDS",
    )
    FIREBASE_SOCIAL_REGISTRATION_TTL_SECONDS: int = Field(
        default=900,
        ge=120,
        le=3600,
        validation_alias="FIREBASE_SOCIAL_REGISTRATION_TTL_SECONDS",
    )

    PASSKEY_ENABLED: bool = Field(default=True, validation_alias="PASSKEY_ENABLED")
    PASSKEY_RP_ID: str = Field(default="vip-e.net", validation_alias="PASSKEY_RP_ID")
    PASSKEY_RP_NAME: str = Field(
        default="AIONEX AIOS", validation_alias="PASSKEY_RP_NAME"
    )
    PASSKEY_ALLOWED_ORIGINS: List[str] = Field(
        default=["https://vip-e.net", "https://www.vip-e.net"],
        validation_alias="PASSKEY_ALLOWED_ORIGINS",
    )
    # The native Android app signs WebAuthn with an ``android:apk-key-hash:`` origin
    # built from its signing certificate (the same key as assetlinks.json).
    PASSKEY_ANDROID_CERT_SHA256: List[str] = Field(
        default=[
            "E5:F9:0E:46:83:83:11:25:AC:D2:75:9B:14:77:84:0E:47:82:2D:0B:3C:99:8A:23:57:32:B4:69:43:5E:DA:74"
        ],
        validation_alias="PASSKEY_ANDROID_CERT_SHA256",
    )
    PASSKEY_CHALLENGE_TTL_SECONDS: int = Field(
        default=300,
        ge=60,
        le=600,
        validation_alias="PASSKEY_CHALLENGE_TTL_SECONDS",
    )

    # P3 social connectors. The Meta app id and secret come from the
    # environment or from private one-line secret files (the *_FILE path wins).
    # They are read lazily by the Meta connector, so a missing or unreadable
    # value makes the provider report ``not_configured`` instead of failing
    # application startup.
    META_APP_ID: str = Field(default="", validation_alias="META_APP_ID")
    META_APP_ID_FILE: str = Field(default="", validation_alias="META_APP_ID_FILE")
    META_APP_SECRET: str = Field(default="", validation_alias="META_APP_SECRET")
    META_APP_SECRET_FILE: str = Field(
        default="", validation_alias="META_APP_SECRET_FILE"
    )
    META_GRAPH_API_VERSION: str = Field(
        default="v26.0", validation_alias="META_GRAPH_API_VERSION"
    )
    META_OAUTH_REDIRECT_URI: str = Field(
        default="https://api.vip-e.net/api/v1/social/oauth/meta/callback",
        validation_alias="META_OAUTH_REDIRECT_URI",
    )
    META_OAUTH_SCOPES: str = Field(
        default=(
            "pages_show_list,pages_read_engagement,pages_manage_posts,"
            "pages_messaging,pages_read_user_content,pages_manage_engagement,"
            "pages_manage_metadata,instagram_basic,instagram_content_publish,"
            "instagram_manage_messages,instagram_manage_comments,business_management"
        ),
        validation_alias="META_OAUTH_SCOPES",
    )
    META_OAUTH_USE_PKCE: bool = Field(default=True, validation_alias="META_OAUTH_USE_PKCE")
    SOCIAL_PORTAL_URL: str = Field(
        default="https://ai.vip-e.net", validation_alias="SOCIAL_PORTAL_URL"
    )
    SOCIAL_OAUTH_STATE_TTL_SECONDS: int = Field(
        default=600,
        ge=120,
        le=1800,
        validation_alias="SOCIAL_OAUTH_STATE_TTL_SECONDS",
    )
    # P3 publishing (roadmap 3.3-3.5). Instagram fetches media from a public
    # URL: local media is exposed through a short-lived HMAC bridge under this
    # public API origin; S3-compatible media uses presigned URLs instead.
    SOCIAL_MEDIA_PUBLIC_BASE_URL: str = Field(
        default="https://api.vip-e.net", validation_alias="SOCIAL_MEDIA_PUBLIC_BASE_URL"
    )
    SOCIAL_MEDIA_URL_TTL_SECONDS: int = Field(
        default=3600, ge=300, le=21600, validation_alias="SOCIAL_MEDIA_URL_TTL_SECONDS"
    )
    SOCIAL_PUBLISH_WORKER_POLL_SECONDS: int = Field(
        default=10, ge=1, le=300, validation_alias="SOCIAL_PUBLISH_WORKER_POLL_SECONDS"
    )
    SOCIAL_PUBLISH_LEASE_SECONDS: int = Field(
        default=900, ge=120, le=3600, validation_alias="SOCIAL_PUBLISH_LEASE_SECONDS"
    )
    SOCIAL_PUBLISH_WORKER_HEALTH_FILE: str = Field(
        default="/tmp/aionex-social-publish-worker.json",
        validation_alias="SOCIAL_PUBLISH_WORKER_HEALTH_FILE",
    )
    SOCIAL_IG_CONTAINER_POLL_SECONDS: int = Field(
        default=5, ge=1, le=60, validation_alias="SOCIAL_IG_CONTAINER_POLL_SECONDS"
    )
    SOCIAL_IG_CONTAINER_MAX_WAIT_SECONDS: int = Field(
        default=600, ge=30, le=1800, validation_alias="SOCIAL_IG_CONTAINER_MAX_WAIT_SECONDS"
    )
    # P4 Meta Ads for users (roadmap 4.1-4.5). The ads scopes are requested as
    # an incremental permission on the Meta connector, on top of the social
    # scopes; the set is configurable.
    META_ADS_OAUTH_SCOPES: str = Field(
        default="ads_read,ads_management,business_management",
        validation_alias="META_ADS_OAUTH_SCOPES",
    )
    ADS_INSIGHTS_WORKER_ENABLED: bool = Field(
        default=True, validation_alias="ADS_INSIGHTS_WORKER_ENABLED"
    )
    ADS_INSIGHTS_TICK_SECONDS: int = Field(
        default=60, ge=10, le=3600, validation_alias="ADS_INSIGHTS_TICK_SECONDS"
    )
    ADS_INSIGHTS_SYNC_INTERVAL_SECONDS: int = Field(
        default=3600, ge=300, le=86400, validation_alias="ADS_INSIGHTS_SYNC_INTERVAL_SECONDS"
    )
    ADS_INSIGHTS_ACTIVE_SYNC_INTERVAL_SECONDS: int = Field(
        default=900, ge=300, le=86400, validation_alias="ADS_INSIGHTS_ACTIVE_SYNC_INTERVAL_SECONDS"
    )
    ADS_INSIGHTS_INITIAL_BACKFILL_DAYS: int = Field(
        default=30, ge=1, le=365, validation_alias="ADS_INSIGHTS_INITIAL_BACKFILL_DAYS"
    )
    ADS_INSIGHTS_LOOKBACK_DAYS: int = Field(
        default=3, ge=0, le=28, validation_alias="ADS_INSIGHTS_LOOKBACK_DAYS"
    )
    ADS_INSIGHTS_ASYNC_MIN_DAYS: int = Field(
        default=14, ge=1, le=365, validation_alias="ADS_INSIGHTS_ASYNC_MIN_DAYS"
    )
    ADS_INSIGHTS_BREAKDOWNS: str = Field(
        default="age,gender,platform_position,country",
        validation_alias="ADS_INSIGHTS_BREAKDOWNS",
    )
    ADS_INSIGHTS_THROTTLE_PCT: int = Field(
        default=75, ge=10, le=100, validation_alias="ADS_INSIGHTS_THROTTLE_PCT"
    )
    ADS_INSIGHTS_LEASE_SECONDS: int = Field(
        default=900, ge=120, le=3600, validation_alias="ADS_INSIGHTS_LEASE_SECONDS"
    )
    # P3 unified inbox (roadmap 3.6). Meta webhook subscriptions are verified
    # with this token (the *_FILE path wins, like META_APP_SECRET_FILE); a
    # missing token makes the verify challenge fail closed. Event payloads are
    # authenticated with X-Hub-Signature-256 over the raw body and the app
    # secret. The publish worker also runs a periodic poll fallback.
    META_WEBHOOK_VERIFY_TOKEN: str = Field(
        default="", validation_alias="META_WEBHOOK_VERIFY_TOKEN"
    )
    META_WEBHOOK_VERIFY_TOKEN_FILE: str = Field(
        default="", validation_alias="META_WEBHOOK_VERIFY_TOKEN_FILE"
    )
    SOCIAL_INBOX_POLL_ENABLED: bool = Field(
        default=True, validation_alias="SOCIAL_INBOX_POLL_ENABLED"
    )
    SOCIAL_INBOX_POLL_SECONDS: int = Field(
        default=900, ge=60, le=86400, validation_alias="SOCIAL_INBOX_POLL_SECONDS"
    )

    @model_validator(mode="after")
    def resolve_database_url(self) -> "Settings":
        """Resolve file-backed secrets, build the DB URL, and enforce capacity."""
        if self.SECRET_KEY_FILE.strip():
            self.SECRET_KEY = _read_private_runtime_secret(
                self.SECRET_KEY_FILE, label="SECRET_KEY"
            )
        if self.SECRET_KEY_PREVIOUS_FILE.strip():
            self.SECRET_KEY_PREVIOUS = _read_private_runtime_secret(
                self.SECRET_KEY_PREVIOUS_FILE, label="SECRET_KEY_PREVIOUS"
            )
        if len(self.SECRET_KEY) < 32:
            raise ValueError("SECRET_KEY must contain at least 32 characters")
        if self.SECRET_KEY_PREVIOUS and len(self.SECRET_KEY_PREVIOUS) < 32:
            raise ValueError("SECRET_KEY_PREVIOUS must contain at least 32 characters")
        if self.SECRET_KEY_PREVIOUS and self.SECRET_KEY_PREVIOUS == self.SECRET_KEY:
            raise ValueError("SECRET_KEY_PREVIOUS must differ from SECRET_KEY")
        if self.ENVIRONMENT.strip().lower() == "production":
            if self.SECRET_KEY == "change-this-to-a-secure-random-string":
                raise ValueError("Production SECRET_KEY cannot use the bootstrap default")
            if self.SECRET_KEY_PREVIOUS and not self.SECRET_KEY_PREVIOUS_FILE.strip():
                raise ValueError(
                    "Production SECRET_KEY_PREVIOUS is only accepted from a private file"
                )
        if self.POSTGRES_PASSWORD_FILE.strip():
            self.POSTGRES_PASSWORD = _read_private_runtime_secret(
                self.POSTGRES_PASSWORD_FILE, label="POSTGRES_PASSWORD"
            )
        if not self.POSTGRES_PASSWORD:
            raise ValueError("POSTGRES_PASSWORD cannot be empty")

        redis_admission_ceiling = max(1, self.REDIS_POOL_SIZE - 2)
        if self.PROJECT_EXECUTION_ADMISSION_CONCURRENCY > redis_admission_ceiling:
            raise ValueError(
                "PROJECT_EXECUTION_ADMISSION_CONCURRENCY must leave at least two "
                "Redis connections available for authentication and runtime services"
            )
        minimum_lease = (
            max(
                self.BACKUP_TIMEOUT_SECONDS,
                3 * self.BACKUP_VALIDATION_TIMEOUT_SECONDS,
            )
            + (2 * self.BACKUP_CLEANUP_TIMEOUT_SECONDS)
            + 60
        )
        if self.BACKUP_JOB_LEASE_SECONDS < minimum_lease:
            raise ValueError(
                "BACKUP_JOB_LEASE_SECONDS must exceed the longest backup "
                "operation and cleanup timeout"
            )
        if self.DATABASE_POOLING_ENABLED:
            api_pool_ceiling = self.WORKERS * (
                self.DATABASE_POOL_SIZE + self.DATABASE_MAX_OVERFLOW
            )
            if api_pool_ceiling > self.DATABASE_POOL_CONNECTION_BUDGET:
                raise ValueError(
                    "API database pool ceiling exceeds "
                    "DATABASE_POOL_CONNECTION_BUDGET"
                )
        if self.DATABASE_URL.strip() and not self.POSTGRES_PASSWORD_FILE.strip():
            self.DATABASE_URL = self.DATABASE_URL.strip()
            return self

        self.DATABASE_URL = URL.create(
            drivername="postgresql+asyncpg",
            username=self.POSTGRES_USER,
            password=self.POSTGRES_PASSWORD,
            host=self.POSTGRES_HOST,
            port=self.POSTGRES_PORT,
            database=self.POSTGRES_DB,
        ).render_as_string(hide_password=False)
        return self

    @model_validator(mode="after")
    def validate_identity_configuration(self) -> "Settings":
        known_providers = {"google", "apple", "facebook", "x", "instagram"}
        normalized_providers = []
        for provider in self.FIREBASE_SOCIAL_PROVIDERS:
            normalized = str(provider).strip().lower()
            if normalized and normalized not in normalized_providers:
                normalized_providers.append(normalized)
        unknown = sorted(set(normalized_providers) - known_providers)
        if unknown:
            raise ValueError(
                "FIREBASE_SOCIAL_PROVIDERS contains unsupported providers: "
                + ", ".join(unknown)
            )
        provider_ids = {
            str(key).strip().lower(): str(value).strip()
            for key, value in self.FIREBASE_SOCIAL_PROVIDER_IDS.items()
            if str(key).strip() and str(value).strip()
        }
        missing = sorted(set(normalized_providers) - set(provider_ids))
        if missing:
            raise ValueError(
                "FIREBASE_SOCIAL_PROVIDER_IDS is missing: " + ", ".join(missing)
            )
        self.FIREBASE_SOCIAL_PROVIDERS = normalized_providers
        self.FIREBASE_SOCIAL_PROVIDER_IDS = provider_ids

        rp_id = self.PASSKEY_RP_ID.strip().lower().rstrip(".")
        if not rp_id or "://" in rp_id or "/" in rp_id or ":" in rp_id or " " in rp_id:
            raise ValueError(
                "PASSKEY_RP_ID must be a hostname without a scheme or port"
            )
        self.PASSKEY_RP_ID = rp_id

        normalized_origins: list[str] = []
        for raw_origin in self.PASSKEY_ALLOWED_ORIGINS:
            origin = str(raw_origin).strip().rstrip("/")
            parsed = urlparse(origin)
            host = (parsed.hostname or "").lower().rstrip(".")
            local_development = host in {"localhost", "127.0.0.1", "::1"}
            if (
                parsed.scheme
                not in ({"http", "https"} if local_development else {"https"})
                or not host
                or parsed.username is not None
                or parsed.password is not None
                or parsed.path not in {"", "/"}
                or parsed.params
                or parsed.query
                or parsed.fragment
            ):
                raise ValueError(
                    "PASSKEY_ALLOWED_ORIGINS must contain secure web origins"
                )
            if (
                rp_id != "localhost"
                and host != rp_id
                and not host.endswith(f".{rp_id}")
            ):
                raise ValueError(
                    "Every passkey origin must be the RP ID or one of its subdomains"
                )
            if origin not in normalized_origins:
                normalized_origins.append(origin)
        if not normalized_origins:
            raise ValueError("PASSKEY_ALLOWED_ORIGINS cannot be empty")
        self.PASSKEY_ALLOWED_ORIGINS = normalized_origins
        android_hashes: list[str] = []
        for raw_hash in self.PASSKEY_ANDROID_CERT_SHA256:
            hex_digest = str(raw_hash).replace(":", "").strip().upper()
            if len(hex_digest) != 64 or any(ch not in "0123456789ABCDEF" for ch in hex_digest):
                raise ValueError(
                    "PASSKEY_ANDROID_CERT_SHA256 must contain SHA-256 certificate fingerprints"
                )
            if hex_digest not in android_hashes:
                android_hashes.append(hex_digest)
        self.PASSKEY_ANDROID_CERT_SHA256 = android_hashes
        return self

    @field_validator("PORTAL_PUBLIC_API_ORIGIN")
    @classmethod
    def validate_portal_public_api_origin(cls, value: str) -> str:
        normalized = value.strip().rstrip("/")
        parsed = urlparse(normalized)
        if (
            parsed.scheme != "https"
            or not parsed.hostname
            or parsed.username is not None
            or parsed.password is not None
            or parsed.path not in {"", "/"}
            or parsed.params
            or parsed.query
            or parsed.fragment
        ):
            raise ValueError("PORTAL_PUBLIC_API_ORIGIN must be a secure web origin")
        return normalized

    @field_validator("SECRET_KEY")
    @classmethod
    def validate_secret_key(cls, value: str) -> str:
        if value and len(value) < 32:
            raise ValueError("SECRET_KEY must contain at least 32 characters")
        return value


@lru_cache()
def get_settings() -> Settings:
    return Settings()


settings = get_settings()
