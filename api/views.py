from rest_framework import viewsets

from .models import Product
from .serializers import ProductSerializer


class ProductViewSet(viewsets.ModelViewSet):
    """CRUD de productos: GET/POST /api/products/ y GET/PUT/PATCH/DELETE /api/products/{id}/.

    Filtro opcional por categoría: /api/products/?categoria=Laptops
    """

    serializer_class = ProductSerializer

    def get_queryset(self):
        queryset = Product.objects.all()
        categoria = self.request.query_params.get("categoria")
        if categoria:
            queryset = queryset.filter(categoria__iexact=categoria)
        return queryset
