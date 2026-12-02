# =============================================================================
# product_service - Dockerfile multi-stage
#   Etapa 1 (builder): instala dependencias en un virtualenv aislado.
#   Etapa 2 (runtime): copia SOLO el virtualenv y el código; corre sin root.
# Resultado: la imagen final no lleva pip cache, archivos de build ni root.
# =============================================================================

# ---------- Etapa 1: builder --------------------------------------------------
FROM python:3.11-slim AS builder

# No generar .pyc y no bufferizar stdout durante la instalación.
ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1

# Virtualenv en una ruta fija: en la etapa runtime basta con copiar esta carpeta.
RUN python -m venv /opt/venv
ENV PATH="/opt/venv/bin:$PATH"

WORKDIR /build

# Copiar SOLO requirements.txt primero: mientras no cambie, Docker reutiliza la
# capa de "pip install" aunque el código fuente cambie (cache de capas).
COPY requirements.txt .
# --no-cache-dir: pip no guarda wheels descargados dentro de la imagen.
RUN pip install --no-cache-dir -r requirements.txt


# ---------- Etapa 2: runtime --------------------------------------------------
FROM python:3.11-slim AS runtime

LABEL org.opencontainers.image.title="product_service" \
      org.opencontainers.image.description="API REST de productos (Django + DRF) servida con Gunicorn"

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PATH="/opt/venv/bin:$PATH" \
    DJANGO_SETTINGS_MODULE=product_service.settings \
    WEB_CONCURRENCY=2

# Usuario y grupo de sistema sin shell de login ni home con privilegios.
# UID/GID fijos (10001) para que los permisos sean predecibles.
RUN groupadd --system --gid 10001 app \
 && useradd --system --uid 10001 --gid app --no-create-home --shell /usr/sbin/nologin app

# Solo el virtualenv ya construido (sin pip cache ni archivos de la etapa builder).
COPY --from=builder /opt/venv /opt/venv

WORKDIR /app
# Código de la aplicación. El dueño es root y "app" solo puede leerlo:
# si el proceso fuera comprometido no podría modificar el código.
COPY . .

# A partir de aquí todo (incluido CMD y HEALTHCHECK) corre como usuario no-root.
USER app

EXPOSE 8000

# Docker consulta /health/ desde dentro del contenedor. El endpoint devuelve 200
# solo si PostgreSQL responde; con 503 urlopen lanza excepción -> exit 1 -> unhealthy.
# python:3.11-slim no trae curl, por eso se usa urllib de la librería estándar.
HEALTHCHECK --interval=15s --timeout=5s --start-period=20s --retries=3 \
    CMD ["python", "-c", "import urllib.request,sys; sys.exit(0 if urllib.request.urlopen('http://localhost:8000/health/', timeout=4).status == 200 else 1)"]

# Gunicorn (servidor WSGI de producción), nunca runserver.
# - Forma exec (JSON): gunicorn es PID 1 y recibe SIGTERM de `docker stop`,
#   termina las peticiones en curso (graceful shutdown) y luego sale.
# - Número de workers: variable WEB_CONCURRENCY (gunicorn la lee automáticamente).
# - --worker-tmp-dir /dev/shm: heartbeat de workers en memoria (el FS es read-only).
# - Logs de acceso y error a stdout/stderr para `docker compose logs web`.
CMD ["gunicorn", "product_service.wsgi:application", \
     "--bind", "0.0.0.0:8000", \
     "--worker-tmp-dir", "/dev/shm", \
     "--timeout", "30", \
     "--graceful-timeout", "30", \
     "--access-logfile", "-", \
     "--error-logfile", "-", \
     "--access-logformat", "level=INFO logger=gunicorn.access remote=%(h)s method=%(m)s path=%(U)s query=%(q)s status=%(s)s bytes=%(B)s duration_ms=%(M)s"]
