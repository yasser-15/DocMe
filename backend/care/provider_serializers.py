from datetime import UTC

from django.db import transaction
from rest_framework import serializers

from .booking import HORIZON_DAYS
from .models import Appointment, OpeningTime, Provider, Service, Specialty
from .photos import MAX_PHOTOS
from .serializers import (
    AwareDateTimeField,
    ProviderSerializer,
    ServiceSerializer,
    google_clinic,
    is_phone,
)

MAX_PHOTO_BYTES = 10 * 1024 * 1024
PHOTO_TOO_LARGE = "This photo is too large. Send one of at most 10 MB."


class OwnProfileSerializer(ProviderSerializer):
    """What patients see, and what only the doctor needs. Also takes the changes."""

    specialty_id = serializers.PrimaryKeyRelatedField(
        source="specialty", queryset=Specialty.objects.all()
    )
    languages = serializers.ListField(
        child=serializers.CharField(max_length=50), max_length=20, required=False
    )

    class Meta:
        model = Provider
        fields = [
            "id",
            "full_name",
            "specialty_id",
            "specialty_name",
            "specialty_slug",
            "clinic",
            "bio",
            "years_experience",
            "languages",
            "phone",
            "address",
            "city",
            "region",
            "latitude",
            "longitude",
            "timezone",
            "is_verified",
            "average_rating",
            "review_count",
            "google_rating",
            "google_review_count",
            "photos",
        ]
        read_only_fields = ["is_verified"]
        extra_kwargs = {"bio": {"max_length": 5000}, "years_experience": {"max_value": 80}}

    def google(self, provider):
        return google_clinic(provider)

    def validate_phone(self, phone):
        if phone and not is_phone(phone):
            raise serializers.ValidationError("Enter a phone number patients can call.")
        return phone

    def update(self, provider, data):
        # The badge says that DocMe checked who this is, so it does not follow a new
        # name or specialty.
        if any(
            field in data and data[field] != getattr(provider, field)
            for field in ("full_name", "specialty")
        ):
            provider.is_verified = False
        return super().update(provider, data)


class NewPhotoSerializer(serializers.Serializer):
    # Base64 turns 3 bytes into 4 characters, and rounds up.
    image = serializers.CharField(
        max_length=(MAX_PHOTO_BYTES + 2) // 3 * 4,
        trim_whitespace=False,
        error_messages={"max_length": PHOTO_TOO_LARGE},
    )


class PhotoOrderSerializer(serializers.Serializer):
    ids = serializers.ListField(child=serializers.UUIDField(), max_length=MAX_PHOTOS)


class OpeningTimeSerializer(serializers.Serializer):
    weekday = serializers.IntegerField(min_value=1, max_value=7)
    time = serializers.TimeField(source="start_time", format="%H:%M", input_formats=["%H:%M"])

    # Changing a service asks for no field in particular, and that applies here too.
    def validate(self, opening):
        if len(opening) < 2:
            raise serializers.ValidationError("Give the weekday and the time.")
        return opening


class OwnServiceSerializer(ServiceSerializer):
    opening_times = OpeningTimeSerializer(many=True, required=False, max_length=500)

    class Meta(ServiceSerializer.Meta):
        fields = [*ServiceSerializer.Meta.fields, "is_published", "opening_times"]
        extra_kwargs = {
            "description": {"max_length": 2000},
            "duration_min": {"min_value": 5, "max_value": 480},
        }

    def validate_opening_times(self, times):
        if len({(time["weekday"], time["start_time"]) for time in times}) < len(times):
            raise serializers.ValidationError("Two opening times are the same.")
        return times

    @transaction.atomic
    def create(self, data):
        times = data.pop("opening_times", [])
        service = super().create(data)
        self._open(service, times)
        return service

    @transaction.atomic
    def update(self, service, data):
        times = data.pop("opening_times", None)
        service = super().update(service, data)
        if times is not None:
            service.opening_times.all().delete()
            self._open(service, times)
        return service

    def _open(self, service, times):
        OpeningTime.objects.bulk_create(OpeningTime(service=service, **time) for time in times)


class VisitSerializer(serializers.ModelSerializer):
    """What a clinic sees of a visit: never anything from the medical file."""

    patient_name = serializers.CharField(source="patient.full_name")
    patient_phone = serializers.SerializerMethodField()
    service_name = serializers.CharField(source="service.name")
    overlaps_calendar = serializers.BooleanField()

    class Meta:
        model = Appointment
        fields = [
            "id",
            "status",
            "visit_mode",
            "patient_name",
            "patient_phone",
            "reason",
            "address",
            "service_id",
            "service_name",
            "starts_at",
            "ends_at",
            "price",
            "currency",
            "created_at",
            "cancelled_by",
            "clinic_note",
            "overlaps_calendar",
        ]

    # Once the visit is over there is no reason left to call.
    def get_patient_phone(self, visit):
        return visit.patient_phone if visit.status in Appointment.ACTIVE else ""


class VisitQuerySerializer(serializers.Serializer):
    status = serializers.ChoiceField(Appointment.Status.choices, required=False)
    to = AwareDateTimeField(default_timezone=UTC, required=False)

    def get_fields(self):
        # `from` cannot be the name of an attribute in Python.
        start = AwareDateTimeField(default_timezone=UTC, required=False)
        return {**super().get_fields(), "from": start}


class OpenTimesQuerySerializer(serializers.Serializer):
    days = serializers.IntegerField(min_value=1, max_value=HORIZON_DAYS, default=28)


class NoteSerializer(serializers.Serializer):
    # The patient reads this.
    note = serializers.CharField(max_length=300, default="", allow_blank=True)


class RescheduleSerializer(NoteSerializer):
    starts_at = AwareDateTimeField(default_timezone=UTC)
