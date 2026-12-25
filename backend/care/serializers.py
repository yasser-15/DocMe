from datetime import UTC

from django.utils import timezone
from rest_framework import serializers

from .booking import HORIZON_DAYS
from .models import Appointment, Provider, Review, Service, Specialty, VisitMode

NO_REASON = "Say what the problem is."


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


class ProviderSerializer(serializers.ModelSerializer):
    """Needs the annotations and `published_services` that ProviderListView adds."""

    specialty_name = serializers.CharField(source="specialty.name")
    specialty_slug = serializers.CharField(source="specialty.slug")
    average_rating = serializers.SerializerMethodField()
    review_count = serializers.IntegerField()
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
            "city",
            "region",
            "latitude",
            "longitude",
            "average_rating",
            "review_count",
            "from_price",
            "currency",
            "services",
        ]

    def get_average_rating(self, provider):
        if provider.average_rating is None:
            return None
        return round(provider.average_rating, 1)

    # Services are ordered by price, so the first is the cheapest.
    def get_from_price(self, provider):
        return str(provider.published_services[0].price)

    def get_currency(self, provider):
        return provider.published_services[0].currency


class ReviewSerializer(serializers.ModelSerializer):
    class Meta:
        model = Review
        fields = ["id", "provider_id", "stars", "review", "created_at"]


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

    def validate(self, data):
        service = Service.objects.filter(pk=data["service_id"], is_published=True).first()
        if service and service.visit_mode == VisitMode.HOME_VISIT:
            if not data["address"]:
                raise serializers.ValidationError(
                    {"address": ["Enter the address for the home visit."]}
                )
        else:
            data["address"] = ""
        return data
