from flask import Flask, jsonify

from .api import bp
from .config import Config
from .esp32_bridge import Esp32Bridge
from .rate_limit import RateLimiter
from .store import Store


def create_app(
    db_path: str | None = None,
    *,
    esp32_url: str | None = None,
    start_bridge: bool = False,
):
    app = Flask(__name__)
    app.config['JSON_SORT_KEYS'] = False
    store = Store(db_path=db_path)
    app.extensions['smartflux_store'] = store
    app.extensions['smartflux_limiter'] = RateLimiter(
        Config.RATE_LIMIT,
        Config.RATE_WINDOW_SECONDS,
    )
    if esp32_url:
        bridge = Esp32Bridge(
            base_url=esp32_url,
            store=store,
            poll_seconds=Config.ESP32_POLL_SECONDS,
        )
        app.extensions['smartflux_esp32'] = bridge
        if start_bridge:
            bridge.start()
    app.register_blueprint(bp)

    @app.after_request
    def add_cors_headers(response):
        response.headers['Access-Control-Allow-Origin'] = Config.CORS_ORIGINS
        response.headers['Access-Control-Allow-Headers'] = 'Content-Type, Accept, X-Device-Id'
        response.headers['Access-Control-Allow-Methods'] = 'GET, POST, PUT, PATCH, DELETE, OPTIONS'
        return response

    @app.errorhandler(404)
    def not_found(_):
        return jsonify({'error': 'Resource not found.'}), 404

    @app.errorhandler(405)
    def method_not_allowed(_):
        return jsonify({'error': 'Method not allowed.'}), 405

    @app.errorhandler(500)
    def internal(_):
        return jsonify({'error': 'Something went wrong. Please try again.'}), 500

    return app


app = create_app(
    esp32_url=Config.ESP32_URL or None,
    start_bridge=bool(Config.ESP32_URL),
)

if __name__ == '__main__':
    app.run(host='0.0.0.0', port=5000, debug=False)
