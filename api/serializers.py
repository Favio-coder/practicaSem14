from rest_framework import serializers

from .models import Product


class ProductSerializer(serializers.ModelSerializer):
    class Meta:
        model = Product
        fields = ["id", "nombre", "precio", "stock", "categoria", "creado", "actualizado"]
        read_only_fields = ["id", "creado", "actualizado"]
