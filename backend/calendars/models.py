import secrets
import uuid

from django.db import models


def new_token():
    return secrets.token_urlsafe(32)


def new_key():
    # Only letters and digits that Google accepts in the id of an event.
    return f"docme{uuid.uuid4().hex}"


class Calendar(models.Model):
    """A calendar outside DocMe that a doctor keeps."""

    class Kind(models.TextChoices):
        GOOGLE = "google"
        MICROSOFT = "microsoft"
        LINK = "link"

    id = models.UUIDField(primary_key=True, default=uuid.uuid4, editable=False)
    provider = models.ForeignKey(
        "care.Provider", on_delete=models.CASCADE, related_name="calendars"
    )
    kind = models.CharField(max_length=10, choices=Kind)
    # For Google and Microsoft.
    connection = models.ForeignKey(
        "connections.Connection", on_delete=models.CASCADE, null=True, related_name="calendars"
    )
    external_id = models.CharField(max_length=300, blank=True)
    # For a link. Whoever has it can read the calendar, so it is encrypted.
    url = models.TextField(blank=True)
    name = models.CharField(max_length=200)
    # Whether DocMe adds confirmed visits. Never true for a link, which is read only.
    adds_visits = models.BooleanField(default=False)
    synced_at = models.DateTimeField(null=True)
    problem = models.CharField(max_length=200, blank=True)

    class Meta:
        ordering = ["name", "id"]

    def __str__(self):
        return self.name


class BusyTime(models.Model):
    """When the doctor cannot see patients. What for is never stored."""

    calendar = models.ForeignKey(Calendar, on_delete=models.CASCADE, related_name="busy_times")
    starts_at = models.DateTimeField()
    ends_at = models.DateTimeField()

    class Meta:
        ordering = ["starts_at"]
        indexes = [models.Index(fields=["calendar", "ends_at"])]


class VisitEvent(models.Model):
    """A confirmed visit as DocMe last wrote it to a calendar.

    It is saved before the calendar is told, so that asking again after a lost answer
    uses the same key and does not add the visit twice.
    """

    calendar = models.ForeignKey(Calendar, on_delete=models.CASCADE, related_name="visit_events")
    # Empty when the visit was deleted, so that it still gets removed there.
    appointment = models.ForeignKey("care.Appointment", on_delete=models.SET_NULL, null=True)
    key = models.CharField(max_length=40, default=new_key, editable=False)
    # Empty until the calendar has answered.
    external_id = models.CharField(max_length=1024, blank=True)
    # To recognise it when the same calendar is also read from a link.
    ical_uid = models.CharField(max_length=1024, blank=True)
    starts_at = models.DateTimeField()
    ends_at = models.DateTimeField()

    class Meta:
        constraints = [
            models.UniqueConstraint(
                fields=["calendar", "appointment"], name="visit_event_unique"
            )
        ]


class VisitFeed(models.Model):
    """The link a doctor adds to any calendar app to see their DocMe visits."""

    provider = models.OneToOneField(
        "care.Provider", on_delete=models.CASCADE, related_name="visit_feed"
    )
    token = models.CharField(max_length=64, unique=True, default=new_token)
