# product_service — API Django contenerizada con Docker y Docker Compose

Práctica de la **Semana 14** de *Desarrollo de Aplicaciones Web (IS093A)*: una API REST de productos
(Django + Django REST Framework) empaquetada en una imagen **multi-stage** que corre como **usuario no-root**,
servida con **Gunicorn**, conectada a **PostgreSQL** en un contenedor separado y con un endpoint
**`/health/`** que verifica la base de datos.

| Componente | Versión |
|---|---|
| Python (imagen) | 3.11 (`python:3.11-slim`) |
| Django | 5.2.20 (LTS) |
| Django REST Framework | 3.16.1 |
| Gunicorn | 23.0.0 |
| PostgreSQL | **17.11** (imagen local `postgres:17`) — la guía pide 15, ver [Diferencias](#diferencias-respecto-a-la-guía) |
| Docker Compose | v2 (probado con v5.8.1) |

---

## Arquitectura

```mermaid
flowchart LR
    host["Host (navegador / Postman / curl)"]
    subgraph product_service["Proyecto Compose: product_service"]
        subgraph frontend["red frontend (bridge)"]
            web
        end
        subgraph backend["red backend (internal: sin internet, sin acceso desde el host)"]
            web["web<br/>Gunicorn + Django/DRF<br/>usuario app (UID 10001)<br/>:8000"]
            migrate["migrate<br/>(tarea única)<br/>migrate + seed_products"]
            db[("db<br/>postgres:17<br/>:5432 solo interno")]
        end
        vol[["volumen pgdata"]]
    end
    host -- "127.0.0.1:8000" --> web
    web -- "POSTGRES_HOST=db:5432" --> db
    migrate -- "db:5432" --> db
    db --- vol
```

```
Host ──127.0.0.1:8000──► web (Gunicorn, no-root) ──red backend (internal)──► db (postgres:17) ── volumen pgdata
                          ▲                                                   ▲
                          └─ HEALTHCHECK GET /health/ (SELECT 1)               └─ healthcheck pg_isready
          migrate (one-shot: migrate + seed) ─────────────────────────────────┘
```

- **web** está en dos redes: `frontend` (para publicar el puerto en el host) y `backend` (para hablar con la base).
- **db** solo está en `backend`, que es `internal: true`: no se publica ningún puerto al host y no tiene salida a internet.
- Django encuentra la base por el **nombre del servicio** (`POSTGRES_HOST=db`), que el DNS interno de Docker resuelve a la IP del contenedor.
- Orden de arranque: `db` *healthy* → `migrate` termina con código 0 → `web` arranca → su HEALTHCHECK lo marca *healthy*.

---

## Estructura del proyecto

```
.
├── .env                  # variables reales (NO se versiona, permisos 600)
├── .env.example          # plantilla de variables
├── .dockerignore         # excluye .git, .venv, __pycache__, .env, db.sqlite3, evidencias…
├── .gitignore
├── docker-compose.yml    # servicios db + migrate + web, redes y volumen
├── Dockerfile            # multi-stage (builder + runtime), usuario no-root, HEALTHCHECK, Gunicorn
├── requirements.txt      # dependencias fijadas
├── manage.py
├── product_service/
│   ├── settings.py       # todo por variables de entorno; PostgreSQL si POSTGRES_HOST
│   ├── urls.py           # /health/, /api/, /admin/
│   └── wsgi.py
├── api/
│   ├── models.py         # Product (nombre, precio, stock, categoria)
│   ├── serializers.py    # ProductSerializer
│   ├── views.py          # ProductViewSet (+ filtro ?categoria=)
│   ├── urls.py           # DefaultRouter -> /api/products/
│   ├── health.py         # endpoint /health/
│   ├── fixtures/products.json
│   └── management/commands/seed_products.py
├── postman/product_service.postman_collection.json
└── evidencias/           # capturas de la práctica
```

---

## Instalación y despliegue

Requisitos: Docker Engine/Desktop con Compose v2. No hace falta Python en el host para el despliegue.

```bash
# 1. Variables de entorno (una sola vez)
cp .env.example .env
python3 -c "import secrets; print(secrets.token_urlsafe(50))"   # pega el resultado en DJANGO_SECRET_KEY
python3 -c "import secrets; print(secrets.token_urlsafe(24))"   # pega el resultado en POSTGRES_PASSWORD
chmod 600 .env

# 2. Construir y levantar (db -> migrate -> web)
docker compose up --build -d

# 3. Verificar
docker compose ps                        # db y web deben figurar como (healthy); migrate Exited (0)
curl http://127.0.0.1:8000/health/
curl http://127.0.0.1:8000/api/products/
```

Si falta una variable obligatoria en `.env`, Compose se detiene con un mensaje como
`Define POSTGRES_PASSWORD en .env` (sintaxis `${VAR:?mensaje}`).

### Comandos de operación

| Acción | Comando |
|---|---|
| Ver estado | `docker compose ps` |
| Logs de la API | `docker compose logs web` (`-f` para seguir) |
| Logs de migraciones | `docker compose logs migrate` |
| Uso de recursos | `docker stats --no-stream product_service-db-1 product_service-web-1` |
| Escalar a 2 réplicas | `WEB_PORTS=8000-8001 docker compose up -d --scale web=2` |
| Volver a 1 réplica | `docker compose up -d --scale web=1` |
| Shell de Django | `docker compose exec web python manage.py shell` |
| Crear superusuario | `docker compose exec web python manage.py createsuperuser` |
| Detener (conserva datos) | `docker compose down` |
| ⚠️ Borrar también los datos | `docker compose down -v` (elimina el volumen `product_service_pgdata`) |

### Desarrollo local (sin Docker)

Solo para el paso 1 de la guía. Con `DJANGO_DEBUG=True` y sin `POSTGRES_HOST`, Django usa `db.sqlite3`
como respaldo de desarrollo; con `DJANGO_DEBUG=False` **exige** PostgreSQL y SQLite nunca se usa.

```bash
python3 -m venv .venv && .venv/bin/pip install -r requirements.txt
export DJANGO_DEBUG=True POSTGRES_HOST=          # POSTGRES_HOST vacío -> SQLite de desarrollo
.venv/bin/python manage.py migrate
.venv/bin/python manage.py seed_products
.venv/bin/python manage.py runserver 127.0.0.1:8001
```

> `settings.py` también lee el `.env` del proyecto (sin sobrescribir variables ya exportadas). Como el `.env`
> define `DJANGO_DEBUG=False`, hay que exportar `DJANGO_DEBUG=True` para el modo local.

---

## Endpoints

Base: `http://127.0.0.1:8000`

| Método | Ruta | Descripción | Respuestas |
|---|---|---|---|
| GET | `/health/` | Estado del servicio y de PostgreSQL (`SELECT 1`) | 200 ok · 503 si la base no responde |
| GET | `/api/products/` | Lista paginada (20 por página) | 200 |
| GET | `/api/products/?categoria=Laptops` | Filtra por categoría (sin distinguir mayúsculas) | 200 |
| POST | `/api/products/` | Crea un producto | 201 · 400 si la validación falla |
| GET | `/api/products/{id}/` | Detalle | 200 · 404 |
| PUT / PATCH | `/api/products/{id}/` | Actualiza total o parcialmente | 200 · 400 · 404 |
| DELETE | `/api/products/{id}/` | Elimina | 204 · 404 |
| — | `/admin/` | Admin de Django (sin estilos con `DEBUG=False`, ver limitaciones) | — |

Ejemplo de `POST`:

```json
{ "nombre": "Webcam Logitech C920", "precio": "249.00", "stock": 10, "categoria": "Periféricos" }
```

Respuesta de `/health/` (base disponible, HTTP 200):

```json
{"service": "product_service", "instance": "aee3b679c09d",
 "database": {"vendor": "postgresql", "status": "ok", "server_version": "17.11", "latency_ms": 0.73},
 "status": "ok"}
```

Respuesta con la base caída (HTTP 503; no expone credenciales ni el mensaje completo del error):

```json
{"service": "product_service", "instance": "1611bd67ccc1",
 "database": {"vendor": "postgresql", "status": "unreachable", "error": "OperationalError"},
 "status": "error"}
```

`instance` es el hostname del contenedor (su ID corto): sirve para ver qué réplica respondió al escalar.

**Postman**: importar `postman/product_service.postman_collection.json` (variable `baseUrl`
= `http://127.0.0.1:8000`). Cada petición incluye tests del código HTTP esperado.

---

## Variables de entorno

| Variable | Usada por | Descripción |
|---|---|---|
| `DJANGO_SECRET_KEY` | web, migrate | Obligatoria si `DJANGO_DEBUG=False` |
| `DJANGO_DEBUG` | web, migrate | `False` en contenedores |
| `DJANGO_ALLOWED_HOSTS` | web, migrate | Lista separada por comas (`localhost` y `127.0.0.1` siempre se añaden para el HEALTHCHECK) |
| `POSTGRES_DB`, `POSTGRES_USER`, `POSTGRES_PASSWORD` | db, web, migrate | Credenciales de la base (la imagen de Postgres las usa para inicializarla) |
| `POSTGRES_HOST`, `POSTGRES_PORT` | web, migrate | Fijadas en `docker-compose.yml` (`db`, `5432`), no son secretas |
| `WEB_CONCURRENCY` | web | Workers de Gunicorn por contenedor (2) |
| `WEB_PORTS` | Compose | Puerto(s) del host para `web`: `8000` o un rango `8000-8001` para escalar |

El contenedor `db` recibe **solo** las variables `POSTGRES_*` (segregación): no conoce `DJANGO_SECRET_KEY`.

---

## Decisiones técnicas

**Dockerfile**
- **Multi-stage**: la etapa `builder` crea un virtualenv en `/opt/venv` e instala las dependencias; la etapa `runtime`
  copia solo ese virtualenv y el código. La imagen final ocupa **66.8 MB comprimida** (307 MB en disco).
- **Cache de capas**: se copia primero `requirements.txt` y se ejecuta `pip install`; un cambio en el código no
  invalida la capa de dependencias. En la evidencia 04 se ven todas las capas `CACHED` en una reconstrucción.
- `pip install --no-cache-dir` y `PYTHONDONTWRITEBYTECODE=1`: sin wheels ni `.pyc` dentro de la imagen.
- **Usuario no-root** `app` (UID/GID 10001, shell `nologin`). El código es propiedad de root y `app` solo puede
  leerlo: si el proceso se ve comprometido no puede modificar la aplicación.
- `psycopg2-binary` trae libpq incluida, así que no hace falta instalar `gcc`/`libpq-dev` en la imagen.
- **HEALTHCHECK** con `urllib` de la librería estándar (la imagen slim no trae `curl`).
- **Gunicorn en forma exec**: Gunicorn es PID 1 y recibe `SIGTERM` directamente, así que hace un *graceful
  shutdown* (`--graceful-timeout 30`, y `stop_grace_period: 30s` en Compose). Nunca se usa `runserver` en el contenedor.
- Access log de Gunicorn con formato `clave=valor` (`method`, `path`, `status`, `duration_ms`) hacia stdout, para
  que `docker compose logs web` sea fácil de filtrar.

**Docker Compose**
- **Credenciales fuera del YAML**: se interpolan desde `.env` (`${VAR:?mensaje}` hace obligatorias las críticas).
  `.env` está en `.gitignore` y en `.dockerignore`, y tiene permisos 600.
- **La base no publica puertos** (no hay `ports:` en `db`) y vive en una red `internal`.
- **Volumen con nombre** `pgdata` montado en `/var/lib/postgresql/data` (el `PGDATA` de `postgres:17`):
  los datos sobreviven a `docker compose down`/`up` (verificado, evidencia 10).
- **`depends_on` con condiciones**: `service_healthy` (pg_isready) y `service_completed_successfully` (migrate).
- **Servicio `migrate` separado**: las migraciones corren una sola vez antes de `web`. Si cada réplica de `web`
  migrara al arrancar, con `--scale web=2` las dos aplicarían migraciones a la vez.
  `seed_products` es idempotente: solo carga el fixture si la tabla está vacía.
- **Endurecimiento de los contenedores Python**: `read_only: true` + `tmpfs: /tmp`, `cap_drop: [ALL]`,
  `no-new-privileges`, puerto publicado solo en `127.0.0.1` y límites `cpus: 0.50` / `memory: 256M` para `web`.
- `name: product_service` fija el prefijo de contenedores, redes y volumen, así no choca con otros proyectos del equipo.

**Django**
- `settings.py` sigue *12-factor*: todo por variables de entorno, y con `DEBUG=False` falla al arrancar si falta
  `DJANGO_SECRET_KEY` o `POSTGRES_HOST` (nunca cae a SQLite en producción).
- `CONN_MAX_AGE=60` + `CONN_HEALTH_CHECKS=True`: reutiliza conexiones y descarta las rotas (por ejemplo, tras
  reiniciar la base; la evidencia 07 muestra la recuperación automática).
- Con `DEBUG=False` DRF solo usa `JSONRenderer` (sin la interfaz navegable).
- Django **5.2 LTS** en lugar de 5.1: la serie 5.1 dejó de recibir parches de seguridad en diciembre de 2025.

---

## Diferencias respecto a la guía

| Guía | Implementación | Motivo |
|---|---|---|
| PostgreSQL 15 | **PostgreSQL 17.11** (imagen `postgres:17`) | Se usó la imagen que ya estaba descargada en el equipo para no descargar otra. Django 5.2 soporta PostgreSQL 14+, así que no hay incompatibilidades. |
| 2 servicios (web + db) | web + db + **migrate** (tarea de un solo uso) | Evita migraciones concurrentes al escalar. Los servicios de larga duración siguen siendo solo web y db. |
| Django 5.x | Django 5.2 LTS | 5.x con soporte vigente. |
| `--scale web=2` | Funciona con `WEB_PORTS=8000-8001` (una réplica por puerto) | Dos contenedores no pueden publicar el mismo puerto del host. No hay balanceador delante (ver limitaciones). |

**Sobre la base de datos existente**: el equipo ya tenía un contenedor detenido `postgis-db`
(`postgis/postgis:17-3.5`) y `pgadmin`. **No** se reutilizaron ni se modificaron: siguen detenidos, con sus
volúmenes intactos. Siguiendo la indicación de usar la imagen local `postgres:17`, la base de esta práctica es el
servicio `db` de Compose, con su propio volumen `product_service_pgdata`. Así Compose administra el ciclo de vida
completo (healthcheck, `depends_on`, red interna) sin tocar datos ajenos al proyecto.

---

## Problemas encontrados y cómo se resolvieron

1. **`__pycache__` dentro de la imagen.** `__pycache__/` en `.dockerignore` solo excluía la carpeta de la raíz del
   contexto; aparecía `api/__pycache__`. Se cambió a `**/__pycache__/` y `**/*.py[cod]` (comentario `# IA:` en `.dockerignore`).
2. **Puerto no determinista.** Con `ports: "127.0.0.1:8000-8001:8000"` una sola réplica a veces quedaba en 8001.
   Ahora el puerto por defecto es 8000 y el rango se usa solo al escalar con `WEB_PORTS` (comentario `# IA:` en `docker-compose.yml`).
3. **`makemigrations` fallaba sin variables.** Es intencional: con `DJANGO_DEBUG=False` (valor por defecto)
   `settings.py` exige `DJANGO_SECRET_KEY`. En local se exporta `DJANGO_DEBUG=True`.
4. **`# syntax=docker/dockerfile:1`** se eliminó del Dockerfile: obliga a BuildKit a descargar una imagen
   frontend adicional y no aporta nada a este Dockerfile.

---

## Validación realizada

| Prueba | Resultado |
|---|---|
| `runserver` local + `GET /api/products/` | 200, 5 productos |
| Build de la imagen | OK; usuario final `app` (UID 10001), sin escritura en `/app`, 0 `__pycache__` |
| `docker compose up --build -d` | db *healthy* → migrate `Exited (0)` → web *healthy* |
| `GET /health/` | 200, `server_version` 17.11 |
| `/health/` con `db` detenido | **503** y web pasa a *unhealthy* tras 3 fallos; al volver la base, 200 y *healthy* |
| CRUD | GET 200 · POST 201 · PATCH 200 · validación 400 · inexistente 404 |
| Persistencia | El producto creado sigue tras `docker compose down` + `up` |
| `--scale web=2` | 2 réplicas *healthy* (puertos 8000 y 8001, `instance` distinto), ambas 200 |
| `docker stats` bajo carga (~2 800 peticiones en 15 s) | web ≈ 46–51 % CPU (tope del límite 0.5 CPU), ~95 MiB de 256 MiB; db ≈ 13–18 % CPU, ~30 MiB |
| `docker compose logs web` | 3 250 peticiones, todas `status=200`, 0 errores/excepciones/timeouts |
| Puerto 5432 en el host | No publicado |

## Evidencias (`evidencias/`)

| Archivo | Contenido |
|---|---|
| `01_paso1_estructura_y_runserver.png` | Estructura del proyecto, `manage.py check`, `curl` y log de `runserver` |
| `02_paso1_api_products_runserver_navegador.png` | API navegable de DRF con `runserver` |
| `03_paso2_dockerfile_multistage.png` | Dockerfile completo (builder + runtime, `USER app`) |
| `04_paso2_build_imagen_usuario_noroot.png` | Build con capas en cache, tamaño, usuario no-root |
| `05_paso3_docker_compose_yml.png` | `docker-compose.yml` completo |
| `06_paso3_compose_red_volumen_conexion_db.png` | Redes, volumen, DNS `db`, conexión Django→PostgreSQL, variables segregadas (solo nombres) |
| `07_paso4_health_check_postgres_200_y_503.png` | `/health/` 200, historial del HEALTHCHECK, prueba 503/unhealthy y recuperación |
| `08_paso4_health_json_navegador.png` | JSON de `/health/` en el navegador |
| `09_paso5_docker_compose_up_build.png` | `docker compose up --build -d` y `ps -a` |
| `10_paso5_api_crud_y_persistencia.png` | CRUD con `curl` y persistencia tras `down`/`up` |
| `11_paso5_escalado_web_x2.png` | `--scale web=2` |
| `12_docker_stats.png` | `docker stats` bajo carga |
| `13_docker_compose_logs_web.png` | `docker compose logs web` |
| `14_paso5_api_products_navegador_gunicorn.png` | `GET /api/products/` servido por Gunicorn en el contenedor |
| `15_docker_compose_ps.png` | `docker compose ps` con los servicios activos |

Las capturas de terminal son la salida real de los comandos indicados en cada una, convertida a imagen. Las rutas
del usuario y el nombre del equipo se reemplazaron automáticamente, y no se muestra ningún valor de `.env`.
Las capturas del navegador se tomaron con Firefox en modo headless.

**Pendiente:** la captura de **Postman** (`GET /api/products/`). Postman está instalado, pero su interfaz no se
pudo automatizar desde la terminal. Hay que importar `postman/product_service.postman_collection.json`, ejecutar
`GET /api/products/` con el stack levantado y guardar la captura como `evidencias/16_postman_get_products.png`.

---

## Limitaciones conocidas

- **La API no tiene autenticación**: cualquiera con acceso a `127.0.0.1:8000` puede crear, modificar o borrar
  productos. Basta para la práctica (el puerto solo escucha en localhost), pero en un entorno real habría que añadir
  `DEFAULT_PERMISSION_CLASSES` (por ejemplo `IsAuthenticatedOrReadOnly`) y autenticación por token/JWT.
- **Sin balanceador de carga**: al escalar, cada réplica tiene su propio puerto. En la práctica grupal de
  microservicios lo natural es poner un reverse proxy (Nginx/Traefik) delante y quitar `ports:` de `web`.
- **Archivos estáticos**: Gunicorn no sirve `/static/`, así que con `DEBUG=False` el admin se ve sin estilos.
  Se resolvería con WhiteNoise o con un Nginx que sirva `collectstatic`.
- **Sin HTTPS**: solo despliegue local.
- El healthcheck mide la base y no la lógica de negocio; no distingue *liveness* de *readiness* en endpoints separados.

---

## Uso de herramientas de IA

Este proyecto se desarrolló con asistencia de **Claude Code**. Los problemas de contenedorización resueltos con
ayuda de IA están marcados en el código con el formato que pide la guía:
`# IA: [problema] → Solución manual: [explicación técnica]` (en `.dockerignore` y `docker-compose.yml`).
