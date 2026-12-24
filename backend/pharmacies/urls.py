from django.urls import path

from . import views

urlpatterns = [
    path("pharmacies/", views.PharmacyListView.as_view()),
    path("orders/", views.OrderListView.as_view()),
    path("orders/<uuid:order_id>/cancel/", views.OrderCancelView.as_view()),
]
