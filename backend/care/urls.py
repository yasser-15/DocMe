from django.urls import path

from . import views

urlpatterns = [
    path("specialties/", views.SpecialtyListView.as_view()),
    path("providers/", views.ProviderListView.as_view()),
    path("providers/<uuid:provider_id>/reviews/", views.ReviewListView.as_view()),
    path("providers/<uuid:provider_id>/slots/", views.SlotListView.as_view()),
    path("photos/<uuid:photo_id>/", views.photo),
    path("appointments/", views.AppointmentListView.as_view()),
    path("appointments/<uuid:appointment_id>/cancel/", views.AppointmentCancelView.as_view()),
]
