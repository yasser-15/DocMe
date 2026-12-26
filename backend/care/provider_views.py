"""What doctors do in their own app: /api/provider/."""

import base64
from datetime import timedelta

from django.db import IntegrityError, transaction
from django.db.models import Exists, OuterRef, ProtectedError
from django.utils import timezone
from rest_framework import status
from rest_framework.exceptions import APIException, NotFound, ValidationError
from rest_framework.parsers import BaseParser, JSONParser
from rest_framework.response import Response
from rest_framework.serializers import DateTimeField
from rest_framework.views import APIView

from accounts.permissions import IsProvider
from calendars.models import BusyTime
from google_business.listing import listing

from .booking import active_visits, lock_people, open_starts
from .models import Appointment, Provider, ProviderPhoto
from .photos import MAX_PHOTOS, TooManyPhotos, add_photo
from .provider_serializers import (
    MAX_PHOTO_BYTES,
    PHOTO_TOO_LARGE,
    NewPhotoSerializer,
    NoteSerializer,
    OpenTimesQuerySerializer,
    OwnProfileSerializer,
    OwnServiceSerializer,
    PhotoOrderSerializer,
    RescheduleSerializer,
    VisitQuerySerializer,
    VisitSerializer,
)
from .serializers import PhotoSerializer, ReviewSerializer
from .views import Conflict, results, validated, with_details

MAX_ROWS = 500
MAX_BODY_BYTES = MAX_PHOTO_BYTES * 4 // 3 + 1000  # The largest photo in base64.

Status = Appointment.Status


def own_provider(request):
    """The profile of the signed-in doctor. Everything a doctor sees starts from it."""
    provider = Provider.objects.filter(user=request.user).first()
    if provider is None:
        raise Conflict("Fill in your profile first.")
    return provider


def lock(provider):
    """Bookings lock the same row, so none is made in the meantime."""
    return Provider.objects.select_for_update(of=("self",)).get(pk=provider.pk)


class ProviderView(APIView):
    permission_classes = [IsProvider]


class ProfileView(ProviderView):
    def get(self, request):
        provider = with_details(Provider.objects.filter(user=request.user)).first()
        return Response(
            {
                "profile": OwnProfileSerializer(provider).data if provider else None,
                "listing": listing(provider),
            }
        )

    def patch(self, request):
        data = request.data  # Before the lock, so that a slow request holds none.
        try:
            with transaction.atomic():
                # Locked, because saving writes every field, also what Google changed.
                provider = (
                    Provider.objects.select_for_update(of=("self",))
                    .filter(user=request.user)
                    .first()
                )
                serializer = OwnProfileSerializer(
                    provider, data=data, partial=provider is not None
                )
                serializer.is_valid(raise_exception=True)
                serializer.save(user=request.user)
        except IntegrityError:
            # Two first requests at once.
            raise Conflict("Your profile was just created. Please try again.")
        return self.get(request)


class PhotoTooLarge(APIException):
    status_code = status.HTTP_413_REQUEST_ENTITY_TOO_LARGE
    default_detail = PHOTO_TOO_LARGE


class PhotoParser(BaseParser):
    """JSON with a size limit of its own, like OrderParser in pharmacies."""

    media_type = JSONParser.media_type

    def parse(self, stream, media_type=None, parser_context=None):
        if int(parser_context["request"].META.get("CONTENT_LENGTH") or 0) > MAX_BODY_BYTES:
            raise PhotoTooLarge
        return JSONParser().parse(stream, media_type, parser_context)


class PhotoListView(ProviderView):
    parser_classes = [PhotoParser]

    def post(self, request):
        provider = own_provider(request)
        image = validated(NewPhotoSerializer, request.data)["image"]
        try:
            photo = add_photo(
                provider, base64.b64decode(image, validate=True), ProviderPhoto.Source.UPLOAD
            )
        except ValueError:
            raise ValidationError(
                {"image": ["This photo could not be read. Choose a JPEG, PNG or WebP."]}
            )
        except TooManyPhotos:
            raise Conflict(f"You already have {MAX_PHOTOS} photos. Remove one first.")
        return Response(PhotoSerializer(photo).data, status=status.HTTP_201_CREATED)


class PhotoView(ProviderView):
    def delete(self, request, photo_id):
        deleted, _ = own_provider(request).photos.filter(pk=photo_id).delete()
        if not deleted:
            raise NotFound("This photo could not be found.")
        return Response(status=status.HTTP_204_NO_CONTENT)


class PhotoOrderView(ProviderView):
    @transaction.atomic
    def post(self, request):
        ids = validated(PhotoOrderSerializer, request.data)["ids"]
        provider = lock(own_provider(request))
        photos = {photo.pk: photo for photo in provider.photos.defer("jpeg")}
        if len(ids) != len(photos) or set(ids) != set(photos):
            raise ValidationError({"ids": ["Send every photo once."]})
        for position, photo_id in enumerate(ids):
            photos[photo_id].position = position
        ProviderPhoto.objects.bulk_update(photos.values(), ["position"])
        return results(PhotoSerializer, [photos[photo_id] for photo_id in ids])


def services_of(provider):
    return provider.services.prefetch_related("opening_times")


class ServiceListView(ProviderView):
    def get(self, request):
        return results(OwnServiceSerializer, services_of(own_provider(request)))

    def post(self, request):
        provider = own_provider(request)
        serializer = OwnServiceSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        service = serializer.save(provider=provider)
        return Response(
            OwnServiceSerializer(services_of(provider).get(pk=service.pk)).data,
            status=status.HTTP_201_CREATED,
        )


class ServiceView(ProviderView):
    def find(self, provider, service_id):
        service = provider.services.filter(pk=service_id).first()
        if service is None:
            raise NotFound("This service could not be found.")
        return service

    @transaction.atomic
    def patch(self, request, service_id):
        data = request.data  # Before the lock, as above.
        provider = lock(own_provider(request))
        serializer = OwnServiceSerializer(
            self.find(provider, service_id), data=data, partial=True
        )
        serializer.is_valid(raise_exception=True)
        serializer.save()
        return Response(OwnServiceSerializer(services_of(provider).get(pk=service_id)).data)

    @transaction.atomic
    def delete(self, request, service_id):
        provider = lock(own_provider(request))
        try:
            self.find(provider, service_id).delete()
        except ProtectedError:
            raise Conflict("Patients have booked this service. You can hide it instead.")
        return Response(status=status.HTTP_204_NO_CONTENT)


class ReviewListView(ProviderView):
    def get(self, request):
        return results(ReviewSerializer, own_provider(request).reviews.all()[:MAX_ROWS])


def visits_of(provider):
    overlapping = BusyTime.objects.filter(
        calendar__provider=provider,
        starts_at__lt=OuterRef("ends_at"),
        ends_at__gt=OuterRef("starts_at"),
    )
    return provider.appointments.select_related("patient", "service").annotate(
        overlaps_calendar=Exists(overlapping)
    )


class VisitListView(ProviderView):
    def get(self, request):
        query = validated(VisitQuerySerializer, request.query_params)
        visits = visits_of(own_provider(request)).order_by("starts_at", "id")
        if "status" in query:
            visits = visits.filter(status=query["status"])
        if "from" in query:
            visits = visits.filter(starts_at__gte=query["from"])
        elif query.get("status") == Status.REQUESTED:
            visits = visits.filter(starts_at__gt=timezone.now())
        if "to" in query:
            visits = visits.filter(starts_at__lt=query["to"])
        return results(VisitSerializer, visits[:MAX_ROWS])


class VisitView(ProviderView):
    """One visit of the doctor. The visit is locked before its status is read, so of a
    clinic and a patient who change it at once, the second sees what the first did."""

    def find(self, provider, visit_id, locked=False):
        visits = provider.appointments.select_related("service__provider")
        if locked:
            visits = visits.select_for_update(of=("self",))
        visit = visits.filter(pk=visit_id).first()
        if visit is None:
            raise NotFound("This visit could not be found.")
        return visit

    def check_not_over(self, visit):
        if visit.status == Status.CANCELLED:
            if visit.cancelled_by == Appointment.CancelledBy.PATIENT:
                raise Conflict("The patient cancelled this visit.")
            raise Conflict("This visit is already cancelled.")
        if visit.status not in Appointment.ACTIVE:
            raise Conflict("This visit is over.")

    def check_still_to_come(self, visit):
        self.check_not_over(visit)
        if visit.starts_at <= timezone.now():
            raise Conflict("This visit has already started.")

    def save(self, visit, **changes):
        for field, value in changes.items():
            setattr(visit, field, value)
        visit.save(update_fields=list(changes))
        return Response(VisitSerializer(visits_of(visit.provider).get(pk=visit.pk)).data)


class VisitConfirmView(VisitView):
    # Active visits never overlap, so there is nothing else to check.
    @transaction.atomic
    def post(self, request, visit_id):
        visit = self.find(own_provider(request), visit_id, locked=True)
        self.check_still_to_come(visit)
        if visit.status == Status.CONFIRMED:
            raise Conflict("This visit is already confirmed.")
        return self.save(visit, status=Status.CONFIRMED)


class VisitCancelView(VisitView):
    @transaction.atomic
    def post(self, request, visit_id):
        note = validated(NoteSerializer, request.data)["note"]
        visit = self.find(own_provider(request), visit_id, locked=True)
        self.check_still_to_come(visit)
        return self.save(
            visit,
            status=Status.CANCELLED,
            cancelled_by=Appointment.CancelledBy.CLINIC,
            clinic_note=note,
        )


class VisitRescheduleView(VisitView):
    @transaction.atomic
    def post(self, request, visit_id):
        change = validated(RescheduleSerializer, request.data)
        provider = own_provider(request)
        # As for a booking: with both locked, nobody takes the new time meanwhile.
        patient_id = self.find(provider, visit_id).patient_id
        lock_people(Provider.objects.filter(pk=provider.pk), patient_id)
        visit = self.find(provider, visit_id, locked=True)
        self.check_still_to_come(visit)

        now = timezone.now()
        start = change["starts_at"]
        if not now < start <= now + timedelta(days=366):
            raise Conflict("Choose a time within the next year.")
        end = start + (visit.ends_at - visit.starts_at)
        others = active_visits(provider, patient_id, start, end).exclude(pk=visit.pk)
        if others.filter(provider=provider).exists():
            raise Conflict("You have another visit at this time. Please choose another.")
        if others.exists():
            raise Conflict("The patient is not free at this time. Please choose another.")
        return self.save(
            visit,
            status=Status.CONFIRMED,
            starts_at=start,
            ends_at=end,
            clinic_note=change["note"],
        )


class VisitOverView(VisitView):
    new_status = None

    @transaction.atomic
    def post(self, request, visit_id):
        visit = self.find(own_provider(request), visit_id, locked=True)
        self.check_not_over(visit)
        if visit.status != Status.CONFIRMED:
            raise Conflict("This visit was never confirmed.")
        if visit.starts_at > timezone.now():
            raise Conflict("This visit has not started yet.")
        return self.save(visit, status=self.new_status)


class VisitOpenTimesView(VisitView):
    def get(self, request, visit_id):
        days = validated(OpenTimesQuerySerializer, request.query_params)["days"]
        visit = self.find(own_provider(request), visit_id)
        self.check_still_to_come(visit)
        starts = open_starts(visit.service, visit.patient_id, days, moving=visit)
        to_json = DateTimeField().to_representation
        return Response({"results": [to_json(start) for start in starts]})
