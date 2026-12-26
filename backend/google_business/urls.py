from django.urls import path

from . import views

urlpatterns = [
    path("google-business/", views.ClinicView.as_view()),
    path("google-business/locations/", views.LocationListView.as_view()),
    path("google-business/import/", views.ImportView.as_view()),
]
