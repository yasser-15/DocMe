from datetime import date

from django.urls import path, register_converter

from . import views
from .models import TIME_PATTERN


class DayConverter:
    regex = "[0-9]{4}-[0-9]{2}-[0-9]{2}"

    def to_python(self, value):
        # A day that does not exist raises ValueError, which Django treats as no match.
        return date.fromisoformat(value)

    def to_url(self, value):
        return value.isoformat()


class TimeConverter:
    regex = TIME_PATTERN

    def to_python(self, value):
        return value

    def to_url(self, value):
        return value


register_converter(DayConverter, "day")
register_converter(TimeConverter, "time")

urlpatterns = [
    path("medicines/", views.MedicineListView.as_view()),
    path("medicines/<uuid:medicine_id>/", views.MedicineView.as_view()),
    path("medicines/<uuid:medicine_id>/stop/", views.MedicineStopView.as_view()),
    path("medicines/<uuid:medicine_id>/doses/<day:day>/<time:time>/", views.DoseView.as_view()),
    path("doses/", views.DoseListView.as_view()),
]
