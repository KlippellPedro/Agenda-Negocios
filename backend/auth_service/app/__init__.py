from flask import Flask
from flask_sqlalchemy import SQLAlchemy
from app.config import Config

db = SQLAlchemy()

def create_app():
    app = Flask(__name__)
    app.config.from_object(Config)

    db.init_app(app)

    # Importa e registra as rotas de autenticação
    from app.routes import auth_bp
    app.register_blueprint(auth_bp, url_prefix='/auth')

    @app.route("/health", methods=["GET"])
    def health():
        return {"status": "ok", "service": "auth-service"}, 200

    # Cria as tabelas no banco de dados se elas não existirem
    with app.app_context():
        db.create_all()
    
    return app