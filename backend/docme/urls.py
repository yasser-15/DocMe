from django.contrib import admin
from django.urls import include, path, re_path

from .views import not_found

urlpatterns = [
    path("admin/", admin.site.urls),
    path("api/", include("accounts.urls")),
    path("api/", include("care.urls")),
    path("api/provider/", include("care.provider_urls")),
    path("api/provider/", include("connections.urls")),
    path("api/provider/", include("calendars.urls")),
    path("api/provider/", include("google_business.urls")),
    path("api/calendar-feed/", include("calendars.feed_urls")),
    path("api/", include("medicines.urls")),
    path("api/", include("pharmacies.urls")),
    path("api/", include("records.urls")),
    # Django's own 404 page is HTML. This also catches ids that are not UUIDs.
    re_path(r"^api/", not_found),
]
