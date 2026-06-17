import re
import unicodedata
import uuid
from datetime import datetime, timedelta, timezone
from typing import Callable

import jwt
from flask import current_app


def slugify(value: str) -> str:
    value = (value or "").strip().lower()
    # remove acentos: "Clínica" -> "clinica"
    value = unicodedata.normalize("NFKD", value).encode("ascii", "ignore").decode("ascii")
    value = re.sub(r"[^a-z0-9]+", "-", value)
    return value.strip("-") or "tenant"


def unique_tenant_slug(base: str, exists: Callable[[str], bool]) -> str:
    """Gera um slug único. `exists(slug)` deve retornar True se já houver colisão."""
    slug = slugify(base)
    if not exists(slug):
        return slug
    return f"{slug}-{uuid.uuid4().hex[:6]}"


def create_access_token(user, tenant) -> tuple[str, int]:
    """Monta o JWT carimbado com tenant, role e features (pronto para o Gateway)."""
    now = datetime.now(timezone.utc)
    ttl = current_app.config["JWT_ACCESS_TTL"]
    payload = {
        "sub": str(user.id),
        "actor": "staff",
        "tenant_id": str(tenant.id),
        "role": user.role,
        "niche": tenant.niche.slug if tenant.niche else None,
        "plan": tenant.plan_code,
        "features": tenant.enabled_features(),
        "type": "access",
        "iat": now,
        "exp": now + timedelta(seconds=ttl),
    }
    token = jwt.encode(
        payload,
        current_app.config["JWT_SECRET"],
        algorithm=current_app.config["JWT_ALGORITHM"],
    )
    return token, ttl
