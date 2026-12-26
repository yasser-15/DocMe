from django.urls import path

from . import views

urlpatterns = [
    path("calendars/", views.CalendarListView.as_view()),
    path("calendars/choices/", views.ChoiceListView.as_view()),
    path("calendars/sync/", views.SyncView.as_view()),
    path("calendars/busy/", views.BusyView.as_view()),
    path("calendars/feed/reset/", views.FeedResetView.as_view()),
    path("calendars/<uuid:calendar_id>/", views.CalendarView.as_view()),
]
