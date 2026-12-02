"""Rutas de product_service.

/health/        -> estado del servicio y de PostgreSQL (api/health.py)
/api/products/  -> CRUD de productos (DRF ViewSet)
/admin/         -> administración de Django
"""

from django.contrib import admin
from django.urls import include, path

from api.health import health_check

urlpatterns = [
    path("health/", health_check, name="health"),
    path("api/", include("api.urls")),
    path("admin/", admin.site.urls),
]
