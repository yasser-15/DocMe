from django.urls import path

from . import provider_views as views
from .models import Appointment

VISIT = "appointments/<uuid:visit_id>/"

urlpatterns = [
    path("", views.ProfileView.as_view()),
    path("photos/", views.PhotoListView.as_view()),
    path("photos/order/", views.PhotoOrderView.as_view()),
    path("photos/<uuid:photo_id>/", views.PhotoView.as_view()),
    path("services/", views.ServiceListView.as_view()),
    path("services/<uuid:service_id>/", views.ServiceView.as_view()),
    path("reviews/", views.ReviewListView.as_view()),
    path("appointments/", views.VisitListView.as_view()),
    path(VISIT + "confirm/", views.VisitConfirmView.as_view()),
    path(VISIT + "cancel/", views.VisitCancelView.as_view()),
    path(VISIT + "reschedule/", views.VisitRescheduleView.as_view()),
    path(
        VISIT + "complete/",
        views.VisitOverView.as_view(new_status=Appointment.Status.COMPLETED),
    ),
    path(
        VISIT + "no-show/", views.VisitOverView.as_view(new_status=Appointment.Status.NO_SHOW)
    ),
    path(VISIT + "open-times/", views.VisitOpenTimesView.as_view()),
]
