from flask import Flask, jsonify

from app.config import Config


def create_app(config_class: type[Config] = Config) -> Flask:
    app = Flask(__name__)
    app.config.from_object(config_class)

    @app.get("/health")
    def health():
        return jsonify(status="ok", service="patient-service")

    # TODO (próximos passos):
    #   - middleware que lê X-Tenant-Id e roda SET app.current_tenant (RLS)
    #   - blueprints: clients, templates, records
    #   - validação de `dados` contra o json_schema do template (jsonschema)

    return app
