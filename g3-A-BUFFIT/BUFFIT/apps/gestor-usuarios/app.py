import os

from app import create_app
from app.config import Config

app = create_app()

if __name__ == "__main__":
    # En Kubernetes (Lab 6) se usa FLASK_DEBUG=0: el recargador del modo debug revisa todos los
    # archivos cada segundo y, con el límite de CPU del Pod, deja el servicio lento.
    debug = os.getenv("FLASK_DEBUG", "1") == "1"
    app.run(host="0.0.0.0", port=Config.PORT, debug=debug, threaded=True)
