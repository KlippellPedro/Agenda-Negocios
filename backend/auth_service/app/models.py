import uuid

from sqlalchemy.dialects.postgresql import JSONB, UUID
from werkzeug.security import check_password_hash, generate_password_hash

from app import db

# Estes models MAPEIAM as tabelas já criadas pelo database/auth_service/schema.sql.
# O schema.sql é a fonte da verdade; aqui só damos uma "cara ORM" pra elas.
# Por isso o db.create_all() (no __init__) vira no-op: as tabelas já existem.


class Niche(db.Model):
    __tablename__ = "niches"

    id = db.Column(UUID(as_uuid=True), primary_key=True, default=uuid.uuid4)
    slug = db.Column(db.Text, unique=True, nullable=False)
    name = db.Column(db.Text, nullable=False)
    description = db.Column(db.Text)
    is_active = db.Column(db.Boolean, nullable=False, default=True)
    created_at = db.Column(db.DateTime(timezone=True), nullable=False, server_default=db.func.now())


class Plan(db.Model):
    __tablename__ = "plans"

    code = db.Column(db.Text, primary_key=True)            # 'basic' | 'pro' | 'premium'
    name = db.Column(db.Text, nullable=False)
    price_cents = db.Column(db.Integer, nullable=False, default=0)
    features = db.Column(JSONB, nullable=False, default=dict)  # {"whatsapp": true, ...}
    limits = db.Column(JSONB, nullable=False, default=dict)
    is_active = db.Column(db.Boolean, nullable=False, default=True)
    created_at = db.Column(db.DateTime(timezone=True), nullable=False, server_default=db.func.now())


class Tenant(db.Model):
    __tablename__ = "tenants"

    id = db.Column(UUID(as_uuid=True), primary_key=True, default=uuid.uuid4)
    niche_id = db.Column(UUID(as_uuid=True), db.ForeignKey("niches.id"), nullable=False)
    plan_code = db.Column(db.Text, db.ForeignKey("plans.code"), nullable=False, default="basic")
    name = db.Column(db.Text, nullable=False)
    slug = db.Column(db.Text, unique=True, nullable=False)
    document = db.Column(db.Text)
    status = db.Column(db.Text, nullable=False, default="trial")
    branding = db.Column(JSONB, nullable=False, default=dict)
    settings = db.Column(JSONB, nullable=False, default=dict)  # overrides de feature por tenant
    created_at = db.Column(db.DateTime(timezone=True), nullable=False, server_default=db.func.now())
    updated_at = db.Column(db.DateTime(timezone=True), nullable=False, server_default=db.func.now())
    deleted_at = db.Column(db.DateTime(timezone=True))

    niche = db.relationship("Niche", lazy="joined")
    plan = db.relationship("Plan", lazy="joined")

    def effective_features(self) -> dict:
        """Features efetivas = padrão do plano, sobrescrito pelo settings do tenant.
        Espelha a função SQL tenant_has_feature (override usa a chave '<feature>_enabled')."""
        base = dict(self.plan.features or {}) if self.plan else {}
        overrides = self.settings or {}
        names = set(base.keys())
        for key in overrides:
            if key.endswith("_enabled"):
                names.add(key[: -len("_enabled")])
        result = {}
        for feature in names:
            override = overrides.get(f"{feature}_enabled")
            result[feature] = bool(override) if override is not None else bool(base.get(feature, False))
        return result

    def enabled_features(self) -> list[str]:
        return sorted(f for f, on in self.effective_features().items() if on)


class User(db.Model):
    __tablename__ = "users"
    __table_args__ = (db.UniqueConstraint("tenant_id", "email", name="uq_users_tenant_email"),)

    id = db.Column(UUID(as_uuid=True), primary_key=True, default=uuid.uuid4)
    tenant_id = db.Column(
        UUID(as_uuid=True), db.ForeignKey("tenants.id", ondelete="CASCADE"), nullable=False
    )
    name = db.Column(db.Text, nullable=False)
    email = db.Column(db.Text, nullable=False)
    password_hash = db.Column(db.Text, nullable=False)
    role = db.Column(db.Text, nullable=False, default="professional")  # owner|admin|professional|staff
    phone = db.Column(db.Text)
    avatar_url = db.Column(db.Text)
    professional_data = db.Column(JSONB, nullable=False, default=dict)
    is_active = db.Column(db.Boolean, nullable=False, default=True)
    last_login_at = db.Column(db.DateTime(timezone=True))
    created_at = db.Column(db.DateTime(timezone=True), nullable=False, server_default=db.func.now())
    updated_at = db.Column(db.DateTime(timezone=True), nullable=False, server_default=db.func.now())
    deleted_at = db.Column(db.DateTime(timezone=True))

    tenant = db.relationship("Tenant", lazy="joined")

    # --- Senha: hash seguro via werkzeug (pbkdf2-sha256), nunca em texto puro ---
    def set_password(self, password: str) -> None:
        self.password_hash = generate_password_hash(password, method="pbkdf2:sha256")

    def check_password(self, password: str) -> bool:
        return check_password_hash(self.password_hash, password)

    def to_dict(self) -> dict:
        return {
            "id": str(self.id),
            "tenant_id": str(self.tenant_id),
            "name": self.name,
            "email": self.email,
            "role": self.role,
        }

    def __repr__(self) -> str:
        return f"<User {self.email} @ {self.tenant_id}>"
