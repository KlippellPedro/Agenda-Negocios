import os


class Config:
    """Configuração do Auth Service, lida de variáveis de ambiente."""

    # --- Flask ---
    SECRET_KEY = os.environ.get("SECRET_KEY", "dev-flask-secret-change-me")

    # --- SQLAlchemy / Postgres ---
    # No Docker, o host é o nome do serviço do banco: "auth-db" na porta interna 5432.
    # O docker-compose já injeta DATABASE_URL; o default abaixo é só um fallback local.
    SQLALCHEMY_DATABASE_URI = os.environ.get(
        "DATABASE_URL",
        "postgresql://postgres:postgres@auth-db:5432/auth_db",
    )
    SQLALCHEMY_TRACK_MODIFICATIONS = False

    # --- JWT ---
    JWT_SECRET = os.environ.get("JWT_SECRET", "dev-secret-change-me")
    JWT_ALGORITHM = "HS256"
    # Validade do token de login: 2 horas (em segundos).
    JWT_ACCESS_TTL = int(os.environ.get("JWT_ACCESS_TTL", "7200"))
