import uuid
import zoneinfo

from django.conf import settings
from django.core.exceptions import ValidationError
from django.core.validators import MaxValueValidator, MinValueValidator, RegexValidator
from django.db import models
from django.db.models import F, Q
from django.utils import timezone


def validate_timezone(value):
    if value not in zoneinfo.available_timezones():
        raise ValidationError("Use an IANA time zone name, such as Africa/Kampala.")


def validate_languages(value):
    if not isinstance(value, list) or not all(isinstance(x, str) and x.strip() for x in value):
        raise ValidationError('Use a list of names, such as ["English", "Luganda"].')


def currency_field():
    return models.CharField(
        max_length=3,
        validators=[RegexValidator(r"^[A-Z]{3}\Z", "Use a three-letter code, such as USD.")],
    )


class VisitMode(models.TextChoices):
    IN_PERSON = "in_person", "In person"
    VIDEO = "video", "Video call"
    HOME_VISIT = "home_visit", "Home visit"


class Weekday(models.IntegerChoices):
    MONDAY = 1
    TUESDAY = 2
    WEDNESDAY = 3
    THURSDAY = 4
    FRIDAY = 5
    SATURDAY = 6
    SUNDAY = 7


class Specialty(models.Model):
    id = models.UUIDField(primary_key=True, default=uuid.uuid4, editable=False)
    slug = models.SlugField(unique=True)
    name = models.CharField(max_length=100, unique=True)

    class Meta:
        ordering = ["name"]
        verbose_name_plural = "specialties"

    def __str__(self):
        return self.name


class Provider(models.Model):
    id = models.UUIDField(primary_key=True, default=uuid.uuid4, editable=False)
    full_name = models.CharField(max_length=150)
    specialty = models.ForeignKey(Specialty, on_delete=models.PROTECT, related_name="providers")
    clinic = models.CharField(max_length=150)
    bio = models.TextField(blank=True)
    years_experience = models.PositiveSmallIntegerField(default=0)
    languages = models.JSONField(default=list, blank=True, validators=[validate_languages])
    is_verified = models.BooleanField(default=False)
    city = models.CharField(max_length=100, blank=True)
    region = models.CharField(max_length=100, blank=True)
    latitude = models.FloatField(
        null=True, blank=True, validators=[MinValueValidator(-90), MaxValueValidator(90)]
    )
    longitude = models.FloatField(
        null=True, blank=True, validators=[MinValueValidator(-180), MaxValueValidator(180)]
    )
    timezone = models.CharField(
        max_length=64,
        validators=[validate_timezone],
        help_text="Opening times are in this zone, for example Africa/Kampala.",
    )
    # The account that manages this profile. Empty for one added in the admin.
    user = models.OneToOneField(
        settings.AUTH_USER_MODEL,
        on_delete=models.SET_NULL,
        null=True,
        blank=True,
        related_name="provider",
    )
    phone = models.CharField("clinic phone", max_length=32, blank=True)
    address = models.CharField("clinic address", max_length=300, blank=True)
    is_listed = models.BooleanField(
        "patients can find them",
        default=False,
        help_text="Ticked by itself once their Google Business account shows more than 5 reviews.",
    )

    class Meta:
        ordering = ["full_name"]

    def __str__(self):
        return self.full_name


class ProviderPhoto(models.Model):
    """In the database like the prescription photos, so there is no file storage to run."""

    class Source(models.TextChoices):
        UPLOAD = "upload"
        GOOGLE = "google"

    id = models.UUIDField(primary_key=True, default=uuid.uuid4, editable=False)
    provider = models.ForeignKey(Provider, on_delete=models.CASCADE, related_name="photos")
    jpeg = models.BinaryField()
    source = models.CharField(max_length=10, choices=Source, default=Source.UPLOAD)
    # Google's name for it, so that importing again does not add it twice.
    external_id = models.CharField(max_length=300, blank=True)
    position = models.PositiveSmallIntegerField(default=0)
    created_at = models.DateTimeField(default=timezone.now, editable=False)

    class Meta:
        ordering = ["position", "created_at", "id"]
        constraints = [
            models.UniqueConstraint(
                fields=["provider", "external_id"],
                condition=~Q(external_id=""),
                name="provider_photo_external_unique",
            )
        ]

    def __str__(self):
        return f"Photo of {self.provider}"


class Service(models.Model):
    id = models.UUIDField(primary_key=True, default=uuid.uuid4, editable=False)
    provider = models.ForeignKey(Provider, on_delete=models.CASCADE, related_name="services")
    name = models.CharField(max_length=100)
    description = models.TextField(blank=True)
    price = models.DecimalField(
        max_digits=10, decimal_places=2, validators=[MinValueValidator(0)]
    )
    currency = currency_field()
    duration_min = models.PositiveSmallIntegerField(
        "duration (minutes)", validators=[MinValueValidator(1)]
    )
    visit_mode = models.CharField(max_length=10, choices=VisitMode)
    is_published = models.BooleanField(default=False)

    class Meta:
        ordering = ["price", "name", "id"]
        constraints = [
            models.CheckConstraint(condition=Q(price__gte=0), name="service_price_not_negative"),
            models.CheckConstraint(
                condition=Q(duration_min__gt=0), name="service_duration_positive"
            ),
            models.CheckConstraint(
                condition=Q(visit_mode__in=VisitMode.values), name="service_visit_mode_valid"
            ),
        ]

    def __str__(self):
        return f"{self.name}, {self.provider}"


class OpeningTime(models.Model):
    """A start time a service offers every week, in the provider's time zone."""

    id = models.UUIDField(primary_key=True, default=uuid.uuid4, editable=False)
    service = models.ForeignKey(Service, on_delete=models.CASCADE, related_name="opening_times")
    weekday = models.PositiveSmallIntegerField(choices=Weekday)
    start_time = models.TimeField()

    class Meta:
        ordering = ["weekday", "start_time"]
        constraints = [
            models.UniqueConstraint(
                fields=["service", "weekday", "start_time"], name="opening_time_unique"
            ),
            models.CheckConstraint(
                condition=Q(weekday__range=(1, 7)), name="opening_time_weekday_valid"
            ),
        ]

    def __str__(self):
        return f"{self.get_weekday_display()} {self.start_time:%H:%M}"


class Appointment(models.Model):
    class Status(models.TextChoices):
        REQUESTED = "requested"
        CONFIRMED = "confirmed"
        COMPLETED = "completed"
        CANCELLED = "cancelled"
        NO_SHOW = "no_show"

    class CancelledBy(models.TextChoices):
        PATIENT = "patient"
        CLINIC = "clinic"

    # These hold the time for both the provider and the patient.
    ACTIVE = [Status.REQUESTED, Status.CONFIRMED]

    id = models.UUIDField(primary_key=True, default=uuid.uuid4, editable=False)
    patient = models.ForeignKey(
        settings.AUTH_USER_MODEL, on_delete=models.CASCADE, related_name="appointments"
    )
    provider = models.ForeignKey(Provider, on_delete=models.PROTECT, related_name="appointments")
    service = models.ForeignKey(Service, on_delete=models.PROTECT, related_name="appointments")
    status = models.CharField(max_length=10, choices=Status, default=Status.REQUESTED)
    visit_mode = models.CharField(max_length=10, choices=VisitMode)
    reason = models.TextField(blank=True)
    address = models.TextField(blank=True)
    # So that the clinic can call to confirm or to agree on another time.
    patient_phone = models.CharField(max_length=32, blank=True)
    cancelled_by = models.CharField(max_length=10, choices=CancelledBy, blank=True)
    clinic_note = models.TextField(
        blank=True, max_length=300, help_text="From the clinic. The patient sees this."
    )
    starts_at = models.DateTimeField()
    ends_at = models.DateTimeField()
    price = models.DecimalField(max_digits=10, decimal_places=2)
    currency = currency_field()
    created_at = models.DateTimeField(default=timezone.now, editable=False)

    class Meta:
        ordering = ["-starts_at"]
        indexes = [
            models.Index(fields=["patient", "starts_at"]),
            models.Index(fields=["provider", "starts_at"]),
        ]
        constraints = [
            models.CheckConstraint(
                condition=Q(ends_at__gt=F("starts_at")), name="appointment_ends_after_start"
            ),
            models.CheckConstraint(
                condition=Q(price__gte=0), name="appointment_price_not_negative"
            ),
            models.CheckConstraint(
                condition=Q(
                    status__in=["requested", "confirmed", "completed", "cancelled", "no_show"]
                ),
                name="appointment_status_valid",
            ),
            # The booking code prevents every overlap; this stops the exact
            # duplicate even if that code is bypassed.
            models.UniqueConstraint(
                fields=["provider", "starts_at"],
                condition=Q(status__in=["requested", "confirmed"]),
                name="appointment_provider_start_unique",
            ),
        ]

    def __str__(self):
        return f"{self.provider}, {self.starts_at:%Y-%m-%d %H:%M} UTC"


class Review(models.Model):
    class Source(models.TextChoices):
        DOCME = "docme"
        GOOGLE = "google"

    id = models.UUIDField(primary_key=True, default=uuid.uuid4, editable=False)
    provider = models.ForeignKey(Provider, on_delete=models.CASCADE, related_name="reviews")
    appointment = models.OneToOneField(
        Appointment, on_delete=models.SET_NULL, null=True, blank=True, related_name="review"
    )
    stars = models.PositiveSmallIntegerField(
        validators=[MinValueValidator(1), MaxValueValidator(5)]
    )
    review = models.TextField(blank=True)
    source = models.CharField(max_length=10, choices=Source, default=Source.DOCME)
    # Only for reviews from Google, where the name is public and has to be shown.
    author_name = models.CharField(max_length=150, blank=True)
    external_id = models.CharField(max_length=300, blank=True)
    created_at = models.DateTimeField(default=timezone.now)

    class Meta:
        ordering = ["-created_at"]
        constraints = [
            models.CheckConstraint(condition=Q(stars__range=(1, 5)), name="review_stars_valid"),
            models.UniqueConstraint(
                fields=["provider", "external_id"],
                condition=~Q(external_id=""),
                name="review_external_unique",
            ),
        ]

    def __str__(self):
        return f"{self.stars} stars for {self.provider}"
