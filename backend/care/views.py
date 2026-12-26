from django.conf import settings
from django.db import transaction
from django.db.models import Avg, Count, F, Prefetch, Q
from django.http import HttpResponse, JsonResponse
from django.utils import timezone
from django.views.decorators.http import require_safe
from rest_framework import status
from rest_framework.exceptions import APIException, NotFound
from rest_framework.response import Response
from rest_framework.serializers import DateTimeField
from rest_framework.views import APIView

from .booking import TimeNotAvailable, book, open_starts
from .models import Appointment, Provider, ProviderPhoto, Review, Service, Specialty
from .serializers import (
    AppointmentQuerySerializer,
    AppointmentSerializer,
    BookingSerializer,
    ProviderQuerySerializer,
    ProviderSerializer,
    ReviewSerializer,
    SlotQuerySerializer,
    SpecialtySerializer,
)


class Conflict(APIException):
    status_code = status.HTTP_409_CONFLICT


def validated(serializer_class, data):
    serializer = serializer_class(data=data)
    serializer.is_valid(raise_exception=True)
    return serializer.validated_data


def results(serializer_class, rows):
    return Response({"results": serializer_class(rows, many=True).data})


def with_details(providers):
    """Adds what a profile shows besides its own fields."""
    # Google does not allow counting its reviews together with ours.
    ours = Q(reviews__source=Review.Source.DOCME)
    return (
        providers.select_related("specialty", "google_clinic")
        .annotate(
            average_rating=Avg("reviews__stars", filter=ours),
            review_count=Count("reviews", filter=ours),
        )
        .prefetch_related(Prefetch("photos", queryset=ProviderPhoto.objects.defer("jpeg")))
    )


@require_safe
def photo(request, photo_id):
    """For anyone. Not an APIView: those refuse a browser that only accepts images."""
    found = ProviderPhoto.objects.filter(pk=photo_id).first()
    if found is None:
        return JsonResponse({"detail": "This photo could not be found."}, status=404)
    response = HttpResponse(bytes(found.jpeg), content_type="image/jpeg")
    if found.source == ProviderPhoto.Source.GOOGLE:
        # Google limits how long copies are kept.
        response["Cache-Control"] = "public, max-age=86400"
    else:
        # It never changes: a new one has a new id.
        response["Cache-Control"] = "public, max-age=31536000, immutable"
    response["X-Content-Type-Options"] = "nosniff"
    return response


class SpecialtyListView(APIView):
    def get(self, request):
        return results(SpecialtySerializer, Specialty.objects.all())


class ProviderListView(APIView):
    def get(self, request):
        query = validated(ProviderQuerySerializer, request.query_params)
        published = Service.objects.filter(is_published=True)
        providers = (
            # A subquery, because joining services would count each review once per service.
            with_details(
                Provider.objects.filter(is_listed=True, pk__in=published.values("provider"))
            )
            .prefetch_related(
                Prefetch(
                    "services",
                    queryset=published.prefetch_related("opening_times"),
                    to_attr="published_services",
                )
            )
            .order_by(F("average_rating").desc(nulls_last=True), "full_name", "id")
        )
        if text := query.get("q"):
            providers = providers.filter(
                Q(full_name__icontains=text)
                | Q(specialty__name__icontains=text)
                | Q(clinic__icontains=text)
            )
        if category := query.get("category"):
            providers = providers.filter(specialty__slug=category)
        return results(ProviderSerializer, providers[:50])


class ReviewListView(APIView):
    def get(self, request, provider_id):
        provider = Provider.objects.filter(pk=provider_id, is_listed=True).first()
        if provider is None:
            raise NotFound("This provider could not be found.")
        reviews = provider.reviews.exclude(review="")
        if not settings.GOOGLE_REVIEWS_PUBLIC:
            reviews = reviews.exclude(source=Review.Source.GOOGLE)
        return results(ReviewSerializer, reviews[:20])


class SlotListView(APIView):
    def get(self, request, provider_id):
        query = validated(SlotQuerySerializer, request.query_params)
        service = (
            Service.objects.filter(
                pk=query["service"],
                provider=provider_id,
                provider__is_listed=True,
                is_published=True,
            )
            .select_related("provider")
            .first()
        )
        if service is None:
            raise NotFound("This service could not be found.")
        starts = open_starts(service, request.user, query["days"])
        to_json = DateTimeField().to_representation
        return Response({"results": [to_json(start) for start in starts]})


class AppointmentListView(APIView):
    def get(self, request):
        query = validated(AppointmentQuerySerializer, request.query_params)
        appointments = request.user.appointments.select_related("provider__specialty", "service")
        if query["upcoming"]:
            appointments = appointments.filter(
                status__in=Appointment.ACTIVE, ends_at__gt=timezone.now()
            ).order_by("starts_at")
        return results(AppointmentSerializer, appointments)

    def post(self, request):
        booking = validated(BookingSerializer, request.data)
        try:
            appointment = book(request.user, **booking)
        except (Provider.DoesNotExist, Service.DoesNotExist):
            raise NotFound("This service could not be found.")
        except TimeNotAvailable:
            raise Conflict("This time is no longer available. Please choose another.")
        return Response(AppointmentSerializer(appointment).data, status=status.HTTP_201_CREATED)


class AppointmentCancelView(APIView):
    @transaction.atomic
    def post(self, request, appointment_id):
        appointment = (
            request.user.appointments.select_related("provider__specialty", "service")
            .select_for_update(of=("self",))
            .filter(pk=appointment_id)
            .first()
        )
        if appointment is None:
            raise NotFound("This appointment could not be found.")
        if appointment.status == Appointment.Status.CANCELLED:
            raise Conflict("This appointment is already cancelled.")
        if appointment.status not in Appointment.ACTIVE:
            raise Conflict("This appointment is over, so it cannot be cancelled.")
        if appointment.starts_at <= timezone.now():
            raise Conflict("This appointment has already started, so it cannot be cancelled.")
        appointment.status = Appointment.Status.CANCELLED
        appointment.cancelled_by = Appointment.CancelledBy.PATIENT
        appointment.save(update_fields=["status", "cancelled_by"])
        return Response(AppointmentSerializer(appointment).data)
