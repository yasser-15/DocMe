from django.db import transaction
from rest_framework import status
from rest_framework.exceptions import APIException, NotFound, ValidationError
from rest_framework.parsers import BaseParser, JSONParser
from rest_framework.response import Response
from rest_framework.views import APIView

from accounts.models import User
from care.views import Conflict, results, validated

from .models import MedicineOrder, Pharmacy, PrescriptionPhoto
from .serializers import (
    PHOTO_TOO_LARGE,
    MedicineOrderSerializer,
    NewOrderSerializer,
    PharmacySerializer,
)

MAX_PHARMACIES = 2000
MAX_OPEN_ORDERS = 10
MAX_BODY_BYTES = 4_500_000  # The largest photo in base64, and room for the rest.

Status = MedicineOrder.Status


class PhotoTooLarge(APIException):
    status_code = status.HTTP_413_REQUEST_ENTITY_TOO_LARGE
    default_detail = PHOTO_TOO_LARGE


class OrderParser(BaseParser):
    """JSON with a size limit of its own.

    Not a subclass of JSONParser: the framework holds those to
    DATA_UPLOAD_MAX_MEMORY_SIZE, which is right everywhere else but too small for a photo.
    """

    media_type = JSONParser.media_type

    def parse(self, stream, media_type=None, parser_context=None):
        if int(parser_context["request"].META.get("CONTENT_LENGTH", 0)) > MAX_BODY_BYTES:
            raise PhotoTooLarge
        return JSONParser().parse(stream, media_type, parser_context)


class PharmacyListView(APIView):
    """Takes no location: the app works out the distances itself."""

    def get(self, request):
        return results(PharmacySerializer, Pharmacy.objects.filter(is_active=True)[:MAX_PHARMACIES])


@transaction.atomic
def place_order(patient, request_id, pharmacy_id, photo, **details):
    """Returns the order and whether it is new."""
    # Locked, so that two requests at once cannot both take the last place, and a
    # repeated request waits for the first one and then finds its order.
    User.objects.select_for_update().get(pk=patient.pk)
    orders = patient.medicine_orders.select_related("pharmacy")
    if first := orders.filter(request_id=request_id).first():
        return first, False
    pharmacy = Pharmacy.objects.filter(pk=pharmacy_id, is_active=True).first()
    if pharmacy is None:
        raise NotFound("This pharmacy could not be found.")
    if not pharmacy.accepts_orders:
        raise Conflict("This pharmacy does not take orders in DocMe. Please call it.")
    if details["delivery"] and not pharmacy.delivers:
        raise ValidationError({"delivery": ["This pharmacy does not deliver."]})
    if orders.filter(status__in=MedicineOrder.OPEN).count() >= MAX_OPEN_ORDERS:
        raise Conflict(
            f"You already have {MAX_OPEN_ORDERS} open orders. Wait until one is over, or cancel one."
        )
    order = patient.medicine_orders.create(pharmacy=pharmacy, request_id=request_id, **details)
    PrescriptionPhoto.objects.create(order=order, jpeg=photo)
    return order, True


class OrderListView(APIView):
    parser_classes = [OrderParser]

    def get(self, request):
        orders = request.user.medicine_orders.select_related("pharmacy")
        return results(MedicineOrderSerializer, orders)

    def post(self, request):
        # Read before the transaction starts, so that a slow upload holds no lock.
        new_order = validated(NewOrderSerializer, request.data)
        order, created = place_order(request.user, **new_order)
        return Response(
            MedicineOrderSerializer(order).data,
            status=status.HTTP_201_CREATED if created else status.HTTP_200_OK,
        )


class OrderCancelView(APIView):
    @transaction.atomic
    def post(self, request, order_id):
        order = (
            request.user.medicine_orders.select_related("pharmacy")
            .select_for_update(of=("self",))
            .filter(pk=order_id)
            .first()
        )
        if order is None:
            raise NotFound("This order could not be found.")
        if order.status == Status.CANCELLED:
            raise Conflict("This order is already cancelled.")
        if order.status == Status.READY:
            raise Conflict(
                "The pharmacy has already prepared this order. Please call it to cancel."
            )
        if order.status not in MedicineOrder.OPEN:
            raise Conflict("This order is over, so it cannot be cancelled.")
        order.status = Status.CANCELLED
        order.save(update_fields=["status"])
        PrescriptionPhoto.objects.filter(order=order).delete()
        return Response(MedicineOrderSerializer(order).data)
