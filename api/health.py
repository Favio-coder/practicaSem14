"""Endpoint /health/ (liveness + readiness).

Devuelve HTTP 200 SOLO si PostgreSQL responde a una consulta real (SELECT 1).
Si la base no responde devuelve HTTP 503, para que el HEALTHCHECK del
Dockerfile marque el contenedor como "unhealthy" y un balanceador lo saque de
rotación. Nunca expone credenciales ni el mensaje de error completo.
"""

import logging
import socket
import time

from django.db import connection
from django.http import JsonResponse
from django.views.decorators.cache import never_cache
from django.views.decorators.http import require_GET

logger = logging.getLogger(__name__)


@never_cache
@require_GET
def health_check(request):
    started = time.perf_counter()
    payload = {
        "service": "product_service",
        # Hostname = ID corto del contenedor: permite ver qué réplica respondió.
        "instance": socket.gethostname(),
        "database": {"vendor": connection.vendor},
    }
    try:
        with connection.cursor() as cursor:
            cursor.execute("SELECT 1")
            cursor.fetchone()
    except Exception as exc:  # cualquier fallo de conexión/consulta = no saludable
        logger.error("health_check db_error=%s", type(exc).__name__)
        payload.update(status="error")
        payload["database"].update(status="unreachable", error=type(exc).__name__)
        return JsonResponse(payload, status=503)

    payload.update(status="ok")
    payload["database"].update(
        status="ok",
        server_version=_server_version(),
        latency_ms=round((time.perf_counter() - started) * 1000, 2),
    )
    return JsonResponse(payload, status=200)


def _server_version() -> str | None:
    """Versión del servidor PostgreSQL (p. ej. '17.2'); None en otros motores."""
    if connection.vendor != "postgresql":
        return None
    version = connection.pg_version  # entero, p. ej. 170002
    return f"{version // 10000}.{version % 100}"
