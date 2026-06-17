import uuid
from datetime import datetime

from flask import Blueprint, g, jsonify, request

from app import db
from app.models import Booking, Slot
from app.tenant import require_tenant

bookings_bp = Blueprint("bookings", __name__)
slots_bp = Blueprint("slots", __name__)

# Isolamento multi-tenant: antes de QUALQUER rota destes blueprints, exige o
# X-Tenant-ID. O /health (registrado no app, fora dos blueprints) fica de fora.
bookings_bp.before_request(require_tenant)
slots_bp.before_request(require_tenant)


def _parse_uuid(value):
    try:
        return uuid.UUID(value)
    except (ValueError, TypeError):
        return None


# ========================== SLOTS ==========================
@slots_bp.get("")
def list_slots():
    slots = (
        Slot.query.filter_by(tenant_id=g.tenant_id)
        .order_by(Slot.start_time)
        .all()
    )
    return jsonify(data=[s.to_dict() for s in slots])


@slots_bp.post("")
def create_slot():
    data = request.get_json(silent=True) or {}
    professional_id = _parse_uuid(data.get("professional_id"))
    start_raw = data.get("start_time")
    end_raw = data.get("end_time")

    if professional_id is None or not start_raw or not end_raw:
        return jsonify(error="professional_id (UUID), start_time e end_time são obrigatórios"), 400

    try:
        start_time = datetime.fromisoformat(start_raw)
        end_time = datetime.fromisoformat(end_raw)
    except (ValueError, TypeError):
        return jsonify(error="start_time/end_time devem estar em ISO 8601"), 400

    if end_time <= start_time:
        return jsonify(error="end_time deve ser maior que start_time"), 400

    slot = Slot(
        tenant_id=g.tenant_id,                 # <-- vinculado ao tenant do header
        professional_id=professional_id,
        start_time=start_time,
        end_time=end_time,
        status="available",
    )
    db.session.add(slot)
    db.session.commit()
    return jsonify(slot.to_dict()), 201


# ========================== BOOKINGS ==========================
@bookings_bp.get("")
def list_bookings():
    bookings = (
        Booking.query.filter_by(tenant_id=g.tenant_id)
        .order_by(Booking.created_at.desc())
        .all()
    )
    return jsonify(data=[b.to_dict() for b in bookings])


@bookings_bp.post("")
def create_booking():
    data = request.get_json(silent=True) or {}
    slot_id = _parse_uuid(data.get("slot_id"))
    client_id = _parse_uuid(data.get("client_id"))

    if slot_id is None or client_id is None:
        return jsonify(error="slot_id e client_id (UUID) são obrigatórios"), 400

    # Garante que o slot é DESTE tenant (isolamento na leitura também)
    slot = Slot.query.filter_by(id=slot_id, tenant_id=g.tenant_id).first()
    if slot is None:
        return jsonify(error="slot não encontrado para este tenant"), 404
    if slot.status == "booked":
        return jsonify(error="slot já reservado"), 409

    booking = Booking(
        tenant_id=g.tenant_id,                 # <-- vinculado ao tenant do header
        slot_id=slot.id,
        client_id=client_id,
        status="confirmed",
    )
    slot.status = "booked"
    db.session.add(booking)
    db.session.commit()
    return jsonify(booking.to_dict()), 201
