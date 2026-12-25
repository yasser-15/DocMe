from django.urls import path

from . import views

urlpatterns = [
    path("record/", views.RecordView.as_view()),
    path("record/file/", views.MedicalFileView.as_view()),
    path("record/history/", views.HistoryListView.as_view()),
    path("record/history/<uuid:entry_id>/", views.HistoryEntryView.as_view()),
]
