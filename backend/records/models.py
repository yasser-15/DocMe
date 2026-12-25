import re
import uuid
from datetime import date, timedelta

from django.conf import settings
from django.core.exceptions import ValidationError
from django.core.validators import MinValueValidator, RegexValidator
from django.db import models
from django.utils import timezone

FIRST_YEAR = 1900


def tidy_number(value):
    """ "u 123-4567" is the same number as "U1234567"."""
    return re.sub(r"[\s.\-]", "", value).upper()


def latest_today():
    """A day ahead of UTC, because that is already today in some places."""
    return timezone.now().date() + timedelta(days=1)


def validate_birth_date(day):
    if not date(FIRST_YEAR, 1, 1) <= day <= latest_today():
        raise ValidationError("Check the date of birth.")


def validate_year(year):
    if year > latest_today().year:
        raise ValidationError("This year is in the future.")


# Neither model has a __str__: when staff delete a user, the admin site lists what
# goes with it by that text, and it would show them the number or the condition.


class MedicalFile(models.Model):
    """Who the patient is, as on their identity card.

    The patient typed it or read it from the card. Nobody has checked it with the
    state, so the number must never be used to give anyone access to a file.
    """

    class Sex(models.TextChoices):
        FEMALE = "F"
        MALE = "M"

    id = models.UUIDField(primary_key=True, default=uuid.uuid4, editable=False)
    patient = models.OneToOneField(
        settings.AUTH_USER_MODEL, on_delete=models.CASCADE, related_name="medical_file"
    )
    # As on the card: ISO 3166-1 alpha-3, or a single D for Germany.
    country = models.CharField(
        max_length=3,
        validators=[RegexValidator(r"^[A-Z]{1,3}\Z", "Use the country code on the card, such as MAR.")],
    )
    id_number = models.CharField(
        max_length=20,
        validators=[
            RegexValidator(r"^[A-Z0-9]{4,20}\Z", "Check the identity number: use letters and digits only.")
        ],
    )
    surname = models.CharField(max_length=100)
    given_names = models.CharField(max_length=100)
    birth_date = models.DateField(validators=[validate_birth_date])
    sex = models.CharField(max_length=1, choices=Sex, blank=True)
    birth_place = models.CharField(max_length=100, blank=True)
    address = models.CharField(max_length=200, blank=True)
    father_name = models.CharField(max_length=100, blank=True)
    mother_name = models.CharField(max_length=100, blank=True)
    card_expires_on = models.DateField(null=True, blank=True)
    created_at = models.DateTimeField(default=timezone.now, editable=False)

    class Meta:
        constraints = [
            models.UniqueConstraint(fields=["country", "id_number"], name="medical_file_number_unique")
        ]


class HistoryEntry(models.Model):
    """One thing in the patient's medical history, in their own words."""

    class Kind(models.TextChoices):
        CONDITION = "condition"
        ALLERGY = "allergy"
        OPERATION = "operation"
        VACCINATION = "vaccination"

    id = models.UUIDField(primary_key=True, default=uuid.uuid4, editable=False)
    patient = models.ForeignKey(
        settings.AUTH_USER_MODEL, on_delete=models.CASCADE, related_name="medical_history"
    )
    kind = models.CharField(max_length=11, choices=Kind)
    title = models.CharField(max_length=100)
    notes = models.CharField(max_length=500, blank=True)
    # People often know the year and not the day.
    year = models.PositiveSmallIntegerField(
        null=True,
        blank=True,
        validators=[
            MinValueValidator(FIRST_YEAR, f"Use a year from {FIRST_YEAR} on."),
            validate_year,
        ],
    )
    created_at = models.DateTimeField(default=timezone.now, editable=False)

    class Meta:
        ordering = [models.F("year").desc(nulls_last=True), "-created_at", "id"]
