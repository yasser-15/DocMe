from django.urls import path

from . import views

urlpatterns = [
    path("connections/", views.ConnectionListView.as_view()),
    path("connections/finish/", views.ConnectionFinishView.as_view()),
    path("connections/<slug:service>/", views.ConnectionView.as_view()),
]
