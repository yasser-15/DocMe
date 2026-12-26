import uuid

from django.conf import settings
from django.db import models
from django.utils import timezone


class Service(models.TextChoices):
    GOOGLE_CALENDAR = "google_calendar", "Google Calendar"
    MICROSOFT_CALENDAR = "microsoft_calendar", "Microsoft Outlook"
    GOOGLE_BUSINESS = "google_business", "Google Business"


class Connection(models.Model):
    """Permission from a doctor to use one of their outside accounts."""

    id = models.UUIDField(primary_key=True, default=uuid.uuid4, editable=False)
    user = models.ForeignKey(
        settings.AUTH_USER_MODEL, on_delete=models.CASCADE, related_name="connections"
    )
    service = models.CharField(max_length=20, choices=Service)
    account = models.CharField(max_length=254, blank=True)
    # Encrypted; see crypto.py.
    access_token = models.TextField()
    refresh_token = models.TextField(blank=True)
    expires_at = models.DateTimeField()
    # The doctor took the permission back, or it ran out.
    needs_sign_in = models.BooleanField(default=False)
    created_at = models.DateTimeField(default=timezone.now, editable=False)

    class Meta:
        constraints = [
            models.UniqueConstraint(fields=["user", "service"], name="connection_unique")
        ]

    def __str__(self):
        return f"{self.get_service_display()} of {self.user_id}"


class SignInAttempt(models.Model):
    """Ties an answer from Google or Microsoft to the doctor who asked for it."""

    state = models.CharField(primary_key=True, max_length=64)
    user = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE)
    service = models.CharField(max_length=20, choices=Service)
    verifier = models.CharField(max_length=128)
    created_at = models.DateTimeField(default=timezone.now, editable=False)
