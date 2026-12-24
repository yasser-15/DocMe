import re
import uuid

from django.conf import settings
from django.core.exceptions import ValidationError
from django.db import models
from django.db.models.functions import Lower
from django.utils import timezone

# Days and times here are the patient's wall clock: "08:00" stays 08:00 when they
# travel. That is why they are stored without a time zone.
TIME_PATTERN = r"(?:[01][0-9]|2[0-3]):[0-5][0-9]"


def validate_times(value):
    if (
        not isinstance(value, list)
        or not 1 <= len(value) <= 12
        or not all(isinstance(x, str) and re.fullmatch(TIME_PATTERN, x) for x in value)
    ):
        raise ValidationError('Use 1 to 12 times on the 24-hour clock, such as ["08:00", "20:00"].')
    if len(set(value)) < len(value):
        raise ValidationError("Use each time only once.")


# Neither model has a __str__: when staff delete a user, the admin site lists what
# goes with it by that text, and it would show them the medicine names.


class Medicine(models.Model):
    id = models.UUIDField(primary_key=True, default=uuid.uuid4, editable=False)
    patient = models.ForeignKey(
        settings.AUTH_USER_MODEL, on_delete=models.CASCADE, related_name="medicines"
    )
    name = models.CharField(max_length=100)
    strength = models.CharField(max_length=50, blank=True)
    dosage = models.CharField(max_length=100, blank=True)
    times = models.JSONField(validators=[validate_times])
    started_at = models.DateTimeField()
    stopped_at = models.DateTimeField(null=True, blank=True)
    created_at = models.DateTimeField(default=timezone.now, editable=False)

    class Meta:
        ordering = [Lower("name"), "created_at"]


class DoseLog(models.Model):
    """What the patient said about one dose. No row means they said nothing."""

    id = models.UUIDField(primary_key=True, default=uuid.uuid4, editable=False)
    medicine = models.ForeignKey(Medicine, on_delete=models.CASCADE, related_name="doses")
    day = models.DateField()
    time = models.CharField(max_length=5)
    skipped = models.BooleanField()
    logged_at = models.DateTimeField()

    class Meta:
        ordering = ["day", "time", "id"]
        constraints = [
            models.UniqueConstraint(fields=["medicine", "day", "time"], name="dose_log_unique")
        ]
