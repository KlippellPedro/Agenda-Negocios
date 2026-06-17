import os


class Config:
    """Configuração do Booking Service, lida de variáveis de ambiente."""

    # No Docker, o host é o nome do serviço do banco: "booking-db" na porta interna 5432.
    # O docker-compose já injeta DATABASE_URL; o default abaixo é só um fallback local.
    SQLALCHEMY_DATABASE_URI = os.environ.get(
        "DATABASE_URL",
        "postgresql://postgres:postgres@booking-db:5432/booking_db",
    )
    SQLALCHEMY_TRACK_MODIFICATIONS = False
    # Sem JWT_SECRET: identidade e features chegam nos headers X-* do Gateway.
