import uuid

from flask import g, jsonify, request
from sqlalchemy import text

from app import db


def require_tenant():
    """Hook before_request: captura o X-Tenant-ID injetado pelo Gateway, guarda
    em g.tenant_id e ATIVA o RLS do Postgres para esta requisição.

    Defesa em profundidade:
      1. g.tenant_id -> usado nos filtros explícitos das rotas (.filter_by).
      2. set_config('app.current_tenant', ..., true) -> SET LOCAL (escopo da
         transação, não vaza no pool); as políticas RLS comparam tenant_id com
         esse GUC. Mesmo um bug na query não vaza dados de outro tenant.

    Se o header não vier (alguém bateu direto no serviço, sem Gateway), barra."""
    raw = request.headers.get("X-Tenant-ID")
    if not raw:
        return jsonify(
            error="X-Tenant-ID ausente (a requisição precisa passar pelo Gateway)"
        ), 400
    try:
        tenant_id = uuid.UUID(raw)
    except ValueError:
        return jsonify(error="X-Tenant-ID inválido"), 400

    g.tenant_id = tenant_id
    db.session.execute(
        text("SELECT set_config('app.current_tenant', :tid, true)"),
        {"tid": str(tenant_id)},
    )
    # retorno None -> segue o fluxo normal da rota
