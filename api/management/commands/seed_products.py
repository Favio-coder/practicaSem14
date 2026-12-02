from django.core.management import call_command
from django.core.management.base import BaseCommand

from api.models import Product


class Command(BaseCommand):
    help = "Carga el fixture de productos de ejemplo solo si la tabla está vacía (idempotente)."

    def handle(self, *args, **options):
        if Product.objects.exists():
            self.stdout.write(f"seed_products: {Product.objects.count()} productos existentes, no se carga nada")
            return
        call_command("loaddata", "products", verbosity=0)
        self.stdout.write(self.style.SUCCESS(f"seed_products: cargados {Product.objects.count()} productos"))
