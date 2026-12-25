import uuid

from django.conf import settings
from django.core.validators import MaxValueValidator, MinValueValidator
from django.db import models
from django.db.models import Q
from django.utils import timezone


class Pharmacy(models.Model):
    id = models.UUIDField(primary_key=True, default=uuid.uuid4, editable=False)
    name = models.CharField(max_length=150)
    address = models.CharField(max_length=200, blank=True)
    city = models.CharField(max_length=100, blank=True)
    phone = models.CharField(max_length=32, blank=True)
    latitude = models.FloatField(validators=[MinValueValidator(-90), MaxValueValidator(90)])
    longitude = models.FloatField(validators=[MinValueValidator(-180), MaxValueValidator(180)])
    delivers = models.BooleanField(default=False)
    accepts_orders = models.BooleanField(
        default=False,
        help_text="Tick this only once the pharmacy has agreed to answer orders here.",
    )
    is_active = models.BooleanField(
        default=True, help_text="Untick to hide the pharmacy from patients."
    )
    # Set by import_pharmacies, such as "node/123". Empty for one added by hand.
    osm_id = models.CharField("OpenStreetMap id", max_length=32, null=True, unique=True)

    class Meta:
        ordering = ["name", "id"]
        verbose_name_plural = "pharmacies"

    def __str__(self):
        return self.name


class MedicineOrder(models.Model):
    class Status(models.TextChoices):
        REQUESTED = "requested"
        CONFIRMED = "confirmed"
        READY = "ready"
        COMPLETED = "completed"
        DECLINED = "declined"
        CANCELLED = "cancelled"

    OPEN = [Status.REQUESTED, Status.CONFIRMED, Status.READY]

    id = models.UUIDField(primary_key=True, default=uuid.uuid4, editable=False)
    patient = models.ForeignKey(
        settings.AUTH_USER_MODEL, on_delete=models.CASCADE, related_name="medicine_orders"
    )
    pharmacy = models.ForeignKey(Pharmacy, on_delete=models.PROTECT, related_name="orders")
    # Chosen by the app, so that sending the same order again does not make a second one.
    request_id = models.UUIDField()
    status = models.CharField(max_length=10, choices=Status, default=Status.REQUESTED)
    items = models.JSONField(default=list, blank=True)
    reason = models.TextField(
        "what it is for", blank=True, help_text="In the patient's own words. Not checked."
    )
    delivery = models.BooleanField()
    address = models.TextField(blank=True)
    pharmacy_note = models.TextField(
        blank=True,
        max_length=300,
        help_text="The patient sees this: the price, when to collect, or why you declined.",
    )
    created_at = models.DateTimeField(default=timezone.now, editable=False)

    class Meta:
        ordering = ["-created_at", "id"]
        constraints = [
            models.UniqueConstraint(
                fields=["patient", "request_id"], name="medicine_order_request_unique"
            ),
            models.CheckConstraint(
                condition=Q(
                    status__in=[
                        "requested",
                        "confirmed",
                        "ready",
                        "completed",
                        "declined",
                        "cancelled",
                    ]
                ),
                name="medicine_order_status_valid",
            ),
        ]

    # The admin site shows this text in its lists and history, so it names neither
    # the patient nor the medicines.
    def __str__(self):
        return f"{self.pharmacy}, {self.created_at:%Y-%m-%d %H:%M} UTC"


class PrescriptionPhoto(models.Model):
    """The photo of an open order. It is deleted when the order is over.

    In its own table, so that listing orders never loads it. In the database and not
    in a file, so that it is private and goes away together with the order.
    """

    id = models.UUIDField(primary_key=True, default=uuid.uuid4, editable=False)
    order = models.OneToOneField(MedicineOrder, on_delete=models.CASCADE, related_name="photo")
    jpeg = models.BinaryField()
