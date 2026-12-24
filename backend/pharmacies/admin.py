from django.contrib import admin
from django.core.exceptions import PermissionDenied
from django.db import transaction
from django.http import HttpResponse
from django.shortcuts import get_object_or_404
from django.urls import path, reverse
from django.utils.html import format_html

from .models import MedicineOrder, Pharmacy, PrescriptionPhoto

Status = MedicineOrder.Status

# PrescriptionPhoto is not registered on purpose: staff see a photo only on its order.


@admin.register(Pharmacy)
class PharmacyAdmin(admin.ModelAdmin):
    list_display = ["name", "city", "phone", "accepts_orders", "delivers", "is_active"]
    list_filter = ["accepts_orders", "city"]
    search_fields = ["name", "address", "city"]
    readonly_fields = ["osm_id"]


@admin.register(MedicineOrder)
class MedicineOrderAdmin(admin.ModelAdmin):
    """Read-only apart from the pharmacy's note and the actions."""

    list_display = ["created_at", "pharmacy", "patient", "status", "delivery"]
    list_filter = [
        "status",
        "delivery",
        "created_at",
        ("pharmacy", admin.RelatedOnlyFieldListFilter),
    ]
    list_select_related = ["pharmacy", "patient"]
    search_fields = ["patient__email", "patient__full_name", "pharmacy__name"]
    readonly_fields = [
        "prescription",
        *(field.name for field in MedicineOrder._meta.fields if field.name != "pharmacy_note"),
    ]
    actions = ["confirm", "mark_ready", "complete", "decline"]

    def has_add_permission(self, request):
        return False

    def save_model(self, request, obj, form, change):
        # Only the note. Saving every field would undo a cancellation made meanwhile.
        obj.save(update_fields=form.changed_data)

    def get_urls(self):
        photo = path(
            "<uuid:order_id>/photo/",
            self.admin_site.admin_view(self.photo_view),
            name="pharmacies_medicineorder_photo",
        )
        return [photo, *super().get_urls()]

    def photo_view(self, request, order_id):
        if not self.has_view_permission(request):
            raise PermissionDenied
        photo = get_object_or_404(PrescriptionPhoto, order=order_id)
        return HttpResponse(
            photo.jpeg,
            content_type="image/jpeg",
            headers={"Cache-Control": "private, no-store", "X-Content-Type-Options": "nosniff"},
        )

    @admin.display(description="Prescription")
    def prescription(self, order):
        if not PrescriptionPhoto.objects.filter(order=order).exists():
            return "Deleted, because the order is over."
        return format_html(
            '<a href="{0}"><img src="{0}" alt="Open the photo" style="max-width: 100%"></a>',
            reverse("admin:pharmacies_medicineorder_photo", args=[order.pk]),
        )

    # Each action is one UPDATE that checks the current status, so a patient who
    # cancels at the same moment is never overwritten.

    @admin.action(description="Confirm requested orders", permissions=["change"])
    def confirm(self, request, queryset):
        self._move(request, queryset, Status.CONFIRMED, status=Status.REQUESTED)

    @admin.action(description="Mark as ready", permissions=["change"])
    def mark_ready(self, request, queryset):
        self._move(request, queryset, Status.READY, status=Status.CONFIRMED)

    @admin.action(description="Mark as completed", permissions=["change"])
    def complete(self, request, queryset):
        self._move(request, queryset, Status.COMPLETED, status=Status.READY)

    @admin.action(description="Decline orders", permissions=["change"])
    def decline(self, request, queryset):
        self._move(
            request,
            queryset,
            Status.DECLINED,
            status__in=[Status.REQUESTED, Status.CONFIRMED],
        )

    @transaction.atomic
    def _move(self, request, queryset, new_status, **allowed):
        # The ids first: the list may be filtered by status, and then the changed
        # orders are no longer in `queryset`.
        selected = list(queryset.values_list("pk", flat=True))
        changed = MedicineOrder.objects.filter(pk__in=selected, **allowed).update(
            status=new_status
        )
        # Orders that were over already have no photo, so this takes only the changed ones.
        PrescriptionPhoto.objects.filter(order__in=selected).exclude(
            order__status__in=MedicineOrder.OPEN
        ).delete()
        self.message_user(
            request, f"{changed} of {len(selected)} orders are now {new_status.label.lower()}."
        )
