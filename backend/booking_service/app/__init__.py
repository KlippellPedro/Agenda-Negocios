from flask import Flask
from flask_sqlalchemy import SQLAlchemy

from app.config import Config

# O schema.sql é a FONTE DA VERDADE (sem db.create_all / ORM-first).
# expire_on_commit=False: mantém os objetos utilizáveis após o commit sem um novo
# SELECT — importante sob RLS, pois uma query fora da transação que setou o tenant
# não enxergaria a linha (ver app/tenant.py).
db = SQLAlchemy(session_options={"expire_on_commit": False})


def create_app():
    app = Flask(__name__)
    app.config.from_object(Config)

    db.init_app(app)

    # Registra as rotas (prefixos /bookings e /slots)
    from app.routes import bookings_bp, slots_bp
    app.register_blueprint(bookings_bp, url_prefix="/bookings")
    app.register_blueprint(slots_bp, url_prefix="/slots")

    @app.get("/health")
    def health():
        return {"status": "ok", "service": "booking-service"}, 200

    return app
