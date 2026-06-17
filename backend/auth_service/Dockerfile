# ============================================================================
#  Auth Service (Python 3.12 / Flask) — IdP único da plataforma
# ============================================================================
FROM python:3.12-slim

ENV PYTHONUNBUFFERED=1 \
    PYTHONDONTWRITEBYTECODE=1

WORKDIR /app

# psycopg2-binary já traz wheels prontos — não precisa de gcc/libpq-dev.
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

COPY . .

EXPOSE 8000

# Produção: gunicorn. Para DEV com hot-reload, o compose sobrescreve o command:
#   command: ["flask", "--app", "wsgi", "run", "--host", "0.0.0.0", "--port", "8000", "--debug"]
CMD ["gunicorn", "--bind", "0.0.0.0:8000", "--workers", "2", "wsgi:app"]
