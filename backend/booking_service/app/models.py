import uuid
from datetime import datetime, timezone

from sqlalchemy.dialects.postgresql import UUID

from app import db

# Espelho EXATO do database/booking_service/schema.sql (o schema.sql manda).
# tenant_id / professional_id / client_id são REFERÊNCIAS LÓGICAS para outros
# serviços (auth_db.tenants, auth_db.users, patient_db.clients) — sem FK cross-DB.
#
# created_at tem default no lado do Python (além do DEFAULT now() no banco) para
# que o objeto já tenha o valor sem precisar de refresh pós-commit — importante
# porque, sob RLS, um SELECT fora da transação que setou o tenant não enxergaria
# a linha. Por isso também usamos expire_on_commit=False (ver app/__init__.py).


class Slot(db.Model):
    """Janela de horário que um profissional disponibiliza para agendamento."""

    __tablename__ = "slots"

    id = db.Column(UUID(as_uuid=True), primary_key=True, default=uuid.uuid4)
    tenant_id = db.Column(UUID(as_uuid=True), nullable=False, index=True)       # -> auth_db.tenants.id
    professional_id = db.Column(UUID(as_uuid=True), nullable=False)             # -> auth_db.users.id
    start_time = db.Column(db.DateTime(timezone=True), nullable=False)
    end_time = db.Column(db.DateTime(timezone=True), nullable=False)
    status = db.Column(db.Text, nullable=False, default="available")            # available|booked|blocked
    created_at = db.Column(
        db.DateTime(timezone=True),
        nullable=False,
        default=lambda: datetime.now(timezone.utc),
        server_default=db.func.now(),
    )

    def to_dict(self) -> dict:
        return {
            "id": str(self.id),
            "tenant_id": str(self.tenant_id),
            "professional_id": str(self.professional_id),
            "start_time": self.start_time.isoformat() if self.start_time else None,
            "end_time": self.end_time.isoformat() if self.end_time else None,
            "status": self.status,
            "created_at": self.created_at.isoformat() if self.created_at else None,
        }


class Booking(db.Model):
    """Reserva de um Slot por um cliente."""

    __tablename__ = "bookings"

    id = db.Column(UUID(as_uuid=True), primary_key=True, default=uuid.uuid4)
    tenant_id = db.Column(UUID(as_uuid=True), nullable=False, index=True)       # -> auth_db.tenants.id
    slot_id = db.Column(UUID(as_uuid=True), db.ForeignKey("slots.id"), nullable=False)  # FK interna
    client_id = db.Column(UUID(as_uuid=True), nullable=False)                   # -> patient_db.clients.id
    status = db.Column(db.Text, nullable=False, default="confirmed")            # confirmed|cancelled|completed|no_show
    created_at = db.Column(
        db.DateTime(timezone=True),
        nullable=False,
        default=lambda: datetime.now(timezone.utc),
        server_default=db.func.now(),
    )

    def to_dict(self) -> dict:
        return {
            "id": str(self.id),
            "tenant_id": str(self.tenant_id),
            "slot_id": str(self.slot_id),
            "client_id": str(self.client_id),
            "status": self.status,
            "created_at": self.created_at.isoformat() if self.created_at else None,
        }
