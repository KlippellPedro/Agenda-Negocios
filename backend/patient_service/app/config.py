import os


class Config:
    """Configuração do Patient Service, lida de variáveis de ambiente."""

    DATABASE_URL = os.environ.get("DATABASE_URL", "")
    # Sem JWT_SECRET: identidade e features chegam nos headers X-* do Gateway.
