from flask import Blueprint, jsonify, request
from sqlalchemy.exc import IntegrityError

from app import db
from app.models import Niche, Plan, Tenant, User
from app.security import create_access_token, unique_tenant_slug

# O prefixo "/auth" é aplicado no register_blueprint (em app/__init__.py).
auth_bp = Blueprint("auth", __name__)


@auth_bp.post("/register")
def register():
    """Signup multi-tenant: cria a EMPRESA (tenant) + o usuário DONO (owner)."""
    data = request.get_json(silent=True) or {}
    company_name = (data.get("company_name") or "").strip()
    niche_slug = (data.get("niche_slug") or "").strip().lower()
    plan_code = (data.get("plan_code") or "basic").strip()
    owner = data.get("owner") or {}
    name = (owner.get("name") or "").strip()
    email = (owner.get("email") or "").strip().lower()
    password = owner.get("password") or ""

    if not company_name or not niche_slug or not name or not email or not password:
        return jsonify(
            error="company_name, niche_slug e owner{name,email,password} são obrigatórios"
        ), 400

    niche = Niche.query.filter_by(slug=niche_slug).first()
    if niche is None:
        return jsonify(error=f"nicho '{niche_slug}' não existe"), 400

    if db.session.get(Plan, plan_code) is None:
        return jsonify(error=f"plano '{plan_code}' não existe"), 400

    slug = unique_tenant_slug(
        company_name,
        exists=lambda s: Tenant.query.filter_by(slug=s).first() is not None,
    )

    tenant = Tenant(niche_id=niche.id, plan_code=plan_code, name=company_name, slug=slug)
    user = User(tenant=tenant, name=name, email=email, role="owner")
    user.set_password(password)

    try:
        db.session.add(tenant)
        db.session.add(user)
        db.session.commit()
    except IntegrityError:
        db.session.rollback()
        return jsonify(error="conflito ao cadastrar (e-mail ou identificador já em uso)"), 409

    token, ttl = create_access_token(user, tenant)
    return jsonify(
        tenant={"id": str(tenant.id), "slug": tenant.slug, "plan_code": tenant.plan_code},
        user=user.to_dict(),
        access_token=token,
        token_type="Bearer",
        expires_in=ttl,
    ), 201


@auth_bp.post("/login")
def login():
    """Login da equipe. Exige tenant_slug porque o e-mail é único POR tenant."""
    data = request.get_json(silent=True) or {}
    tenant_slug = (data.get("tenant_slug") or "").strip().lower()
    email = (data.get("email") or "").strip().lower()
    password = data.get("password") or ""

    if not tenant_slug or not email or not password:
        return jsonify(error="tenant_slug, email e password são obrigatórios"), 400

    tenant = Tenant.query.filter_by(slug=tenant_slug).first()
    user = (
        User.query.filter_by(tenant_id=tenant.id, email=email).first()
        if tenant is not None
        else None
    )

    # Mesma resposta para tenant/usuário inexistente OU senha errada (evita enumeração)
    if user is None or not user.check_password(password):
        return jsonify(error="credenciais inválidas"), 401

    token, ttl = create_access_token(user, tenant)
    return jsonify(
        access_token=token,
        token_type="Bearer",
        expires_in=ttl,
        user=user.to_dict(),
    ), 200
