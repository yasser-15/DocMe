from zoneinfo import ZoneInfo

from django.contrib import admin
from django.utils import timezone

from .models import Appointment, OpeningTime, Provider, Review, Service, Specialty

Status = Appointment.Status


@admin.register(Specialty)
class SpecialtyAdmin(admin.ModelAdmin):
    list_display = ["name", "slug"]
    prepopulated_fields = {"slug": ["name"]}


class ServiceInline(admin.TabularInline):
    model = Service
    extra = 0
    show_change_link = True
    fields = ["name", "visit_mode", "price", "currency", "duration_min", "is_published"]


@admin.register(Provider)
class ProviderAdmin(admin.ModelAdmin):
    list_display = ["full_name", "specialty", "clinic", "city", "is_verified", "is_listed"]
    list_filter = ["is_listed", "is_verified", "specialty", "city"]
    list_select_related = ["specialty"]
    search_fields = ["full_name", "clinic", "user__email"]
    raw_id_fields = ["user"]
    inlines = [ServiceInline]


class OpeningTimeInline(admin.TabularInline):
    model = OpeningTime
    extra = 1
    verbose_name_plural = "weekly opening times (in the provider's time zone)"


@admin.register(Service)
class ServiceAdmin(admin.ModelAdmin):
    list_display = ["name", "provider", "visit_mode", "price", "currency", "is_published"]
    list_filter = ["is_published", "visit_mode", "provider"]
    list_select_related = ["provider"]
    search_fields = ["name", "provider__full_name"]
    autocomplete_fields = ["provider"]
    inlines = [OpeningTimeInline]


@admin.register(Appointment)
class AppointmentAdmin(admin.ModelAdmin):
    """Read-only apart from the actions.

    Editing a time or reopening a cancelled appointment here would skip the
    overlap check in booking.py.
    """

    list_display = ["local_start", "provider", "patient", "patient_phone", "service", "status"]
    list_filter = ["status", "visit_mode", "starts_at", "provider"]
    list_select_related = ["provider", "patient", "service"]
    search_fields = ["patient__email", "patient__full_name", "provider__full_name"]
    readonly_fields = [field.name for field in Appointment._meta.fields]
    actions = ["confirm", "complete", "mark_no_show", "cancel"]

    def has_add_permission(self, request):
        return False

    @admin.display(description="Starts (clinic time)", ordering="starts_at")
    def local_start(self, appointment):
        zone = ZoneInfo(appointment.provider.timezone)
        return f"{timezone.localtime(appointment.starts_at, zone):%a %d %b %Y, %H:%M}"

    # Each action is one UPDATE that checks the current status, so a patient who
    # cancels at the same moment is never overwritten.

    @admin.action(description="Confirm requested appointments", permissions=["change"])
    def confirm(self, request, queryset):
        self._move(request, queryset, Status.CONFIRMED, status=Status.REQUESTED)

    @admin.action(description="Mark as completed", permissions=["change"])
    def complete(self, request, queryset):
        self._move(
            request,
            queryset,
            Status.COMPLETED,
            status=Status.CONFIRMED,
            starts_at__lte=timezone.now(),
        )

    @admin.action(description="Mark as no-show", permissions=["change"])
    def mark_no_show(self, request, queryset):
        self._move(
            request,
            queryset,
            Status.NO_SHOW,
            status=Status.CONFIRMED,
            starts_at__lte=timezone.now(),
        )

    @admin.action(description="Cancel appointments", permissions=["change"])
    def cancel(self, request, queryset):
        self._move(
            request,
            queryset,
            Status.CANCELLED,
            cancelled_by=Appointment.CancelledBy.CLINIC,
            status__in=Appointment.ACTIVE,
        )

    def _move(self, request, queryset, new_status, cancelled_by="", **allowed):
        selected = queryset.count()
        changed = queryset.filter(**allowed).update(
            status=new_status, cancelled_by=cancelled_by
        )
        self.message_user(
            request, f"{changed} of {selected} appointments are now {new_status.label.lower()}."
        )


@admin.register(Review)
class ReviewAdmin(admin.ModelAdmin):
    list_display = ["provider", "stars", "source", "created_at"]
    list_filter = ["source", "stars", "provider"]
    list_select_related = ["provider"]
    raw_id_fields = ["appointment"]
