from django.urls import path

from .views import visit_feed

urlpatterns = [path("<str:token>.ics", visit_feed)]
