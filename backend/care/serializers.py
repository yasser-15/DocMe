import re
from datetime import UTC

from django.conf import settings
from django.utils import timezone
from rest_framework import serializers

from .booking import HORIZON_DAYS
from .models import (
    Appointment,
    Provider,
    ProviderPhoto,
    Review,
    Service,
    Specialty,
    VisitMode,
)

NO_REASON = "Say what the problem is."
NO_PHONE = "Enter a phone number the clinic can call."


def is_phone(text):
    return bool(re.fullmatch(r"[0-9 +().-]{6,32}", text)) and len(re.findall("[0-9]", text)) >= 6


class SpecialtySerializer(serializers.ModelSerializer):
    class Meta:
        model = Specialty
        fields = ["id", "slug", "name"]


class ServiceSerializer(serializers.ModelSerializer):
    weekdays = serializers.SerializerMethodField()

    class Meta:
        model = Service
        fields = [
            "id",
            "provider_id",
            "name",
            "description",
            "price",
            "currency",
            "duration_min",
            "visit_mode",
            "weekdays",
        ]

    def get_weekdays(self, service):
        return sorted({opening.weekday for opening in service.opening_times.all()})


class PhotoSerializer(serializers.ModelSerializer):
    path = serializers.SerializerMethodField()

    class Meta:
        model = ProviderPhoto
        fields = ["id", "path", "source"]

    def get_path(self, photo):
        return f"/api/photos/{photo.pk}/"


def google_clinic(provider):
    """What was imported from Google, or None. `with_details` already loaded it."""
    return getattr(provider, "google_clinic", None)


class ProviderSerializer(serializers.ModelSerializer):
    """Needs what `with_details` adds, and the `published_services` of ProviderListView."""

    specialty_name = serializers.CharField(source="specialty.name", read_only=True)
    specialty_slug = serializers.CharField(source="specialty.slug", read_only=True)
    photos = PhotoSerializer(many=True, read_only=True)
    average_rating = serializers.SerializerMethodField()
    review_count = serializers.IntegerField(read_only=True)
    google_rating = serializers.SerializerMethodField()
    google_review_count = serializers.SerializerMethodField()
    from_price = serializers.SerializerMethodField()
    currency = serializers.SerializerMethodField()
    services = ServiceSerializer(source="published_services", many=True)

    class Meta:
        model = Provider
        fields = [
            "id",
            "full_name",
            "specialty_name",
            "specialty_slug",
            "clinic",
            "bio",
            "years_experience",
            "languages",
            "is_verified",
            "phone",
            "address",
            "city",
            "region",
            "latitude",
            "longitude",
            "photos",
            "average_rating",
            "review_count",
            "google_rating",
            "google_review_count",
            "from_price",
            "currency",
            "services",
        ]

    def get_average_rating(self, provider):
        if provider.average_rating is None:
            return None
        return round(provider.average_rating, 1)

    def google(self, provider):
        return google_clinic(provider) if settings.GOOGLE_REVIEWS_PUBLIC else None

    def get_google_rating(self, provider):
        clinic = self.google(provider)
        return clinic.average_rating if clinic else None

    def get_google_review_count(self, provider):
        clinic = self.google(provider)
        return clinic.review_count if clinic else 0

    # Services are ordered by price, so the first is the cheapest.
    def get_from_price(self, provider):
        return str(provider.published_services[0].price)

    def get_currency(self, provider):
        return provider.published_services[0].currency


class ReviewSerializer(serializers.ModelSerializer):
    author_name = serializers.SerializerMethodField()

    class Meta:
        model = Review
        fields = ["id", "provider_id", "stars", "review", "author_name", "source", "created_at"]

    # A patient of DocMe is never named.
    def get_author_name(self, review):
        return review.author_name if review.source == Review.Source.GOOGLE else ""


class AppointmentSerializer(serializers.ModelSerializer):
    provider_name = serializers.CharField(source="provider.full_name")
    specialty_name = serializers.CharField(source="provider.specialty.name")
    clinic = serializers.CharField(source="provider.clinic")
    service_name = serializers.CharField(source="service.name")

    class Meta:
        model = Appointment
        fields = [
            "id",
            "patient_id",
            "provider_id",
            "service_id",
            "status",
            "visit_mode",
            "reason",
            "address",
            "provider_name",
            "specialty_name",
            "clinic",
            "service_name",
            "starts_at",
            "ends_at",
            "price",
            "currency",
            "created_at",
            "cancelled_by",
            "clinic_note",
        ]


class ProviderQuerySerializer(serializers.Serializer):
    q = serializers.CharField(max_length=100, required=False, allow_blank=True)
    category = serializers.CharField(max_length=50, required=False, allow_blank=True)


class SlotQuerySerializer(serializers.Serializer):
    service = serializers.UUIDField()
    days = serializers.IntegerField(min_value=1, max_value=HORIZON_DAYS, default=28)


class AppointmentQuerySerializer(serializers.Serializer):
    upcoming = serializers.BooleanField(default=False)


class AwareDateTimeField(serializers.DateTimeField):
    """DRF would read a time without a zone as UTC; this rejects it."""

    default_error_messages = {"no_zone": "Include a time zone, such as 2027-01-05T09:00:00Z."}

    def enforce_timezone(self, value):
        if timezone.is_naive(value):
            self.fail("no_zone")
        return super().enforce_timezone(value)


class BookingSerializer(serializers.Serializer):
    service_id = serializers.UUIDField()
    starts_at = AwareDateTimeField(default_timezone=UTC)
    # What the patient wants to be seen for. The clinic sees this and nothing from
    # the medical file.
    reason = serializers.CharField(
        max_length=1000,
        error_messages={"required": NO_REASON, "blank": NO_REASON, "null": NO_REASON},
    )
    address = serializers.CharField(max_length=500, default="", allow_blank=True)
    phone = serializers.CharField(default="", allow_blank=True, allow_null=True)

    def validate(self, data):
        service = Service.objects.filter(pk=data["service_id"], is_published=True).first()
        if service and service.visit_mode == VisitMode.HOME_VISIT:
            if not data["address"]:
                raise serializers.ValidationError(
                    {"address": ["Enter the address for the home visit."]}
                )
            data["phone"] = ""
        else:
            data["address"] = ""
            # Without a service the answer is a 404, whatever the phone number.
            if service and not is_phone(data["phone"] or ""):
                raise serializers.ValidationError({"phone": [NO_PHONE]})
        return data
