"""Which times can be booked, and booking one of them.

`slots/` and booking both use `open_starts`, so they cannot disagree.
"""

from datetime import UTC, datetime, timedelta
from zoneinfo import ZoneInfo

from django.contrib.auth import get_user_model
from django.db import IntegrityError, transaction
from django.db.models import Q
from django.utils import timezone

from calendars.models import BusyTime

from .models import Appointment, Provider, Service

HORIZON_DAYS = 60


class TimeNotAvailable(Exception):
    pass


def active_visits(provider, patient, start, end):
    """What keeps the provider or the patient busy between two moments."""
    return Appointment.objects.filter(
        Q(provider=provider) | Q(patient=patient),
        status__in=Appointment.ACTIVE,
        ends_at__gt=start,
        starts_at__lt=end,
    )


def lock_people(providers, patient_id):
    """Locks and returns the one provider in `providers`, then locks the patient.

    Always in this order, so that two requests can never wait for each other.
    """
    provider = providers.select_for_update(of=("self",)).get()
    get_user_model().objects.select_for_update().get(pk=patient_id)
    return provider


def local_start(day, start_time, zone):
    """The UTC moment of a local time, or None if clocks skip it that day."""
    local = datetime.combine(day, start_time)
    moment = local.replace(tzinfo=zone).astimezone(UTC)
    if moment.astimezone(zone).replace(tzinfo=None) != local:
        return None
    return moment


def open_starts(service, patient, days, moving=None):
    """`moving` is a visit that looks for another time, so its own time counts as free."""
    now = timezone.now()
    until = now + timedelta(days=days)
    if moving:
        duration = moving.ends_at - moving.starts_at
    else:
        duration = timedelta(minutes=service.duration_min)
    zone = ZoneInfo(service.provider.timezone)

    times_by_weekday = {}
    for opening in service.opening_times.all():
        times_by_weekday.setdefault(opening.weekday, []).append(opening.start_time)

    visits = active_visits(service.provider, patient, now, until + duration)
    if moving:
        visits = visits.exclude(pk=moving.pk)
    busy = list(visits.values_list("starts_at", "ends_at"))
    # From the calendars the doctor connected.
    busy += BusyTime.objects.filter(
        calendar__provider=service.provider, ends_at__gt=now, starts_at__lt=until + duration
    ).values_list("starts_at", "ends_at")

    starts = []
    today = now.astimezone(zone).date()
    # `days` spans of 24 hours can touch two more local dates when clocks change.
    for offset in range(days + 2):
        day = today + timedelta(days=offset)
        for start_time in times_by_weekday.get(day.isoweekday(), []):
            start = local_start(day, start_time, zone)
            if start is None or not now < start <= until:
                continue
            end = start + duration
            if not any(start < busy_end and end > busy_start for busy_start, busy_end in busy):
                starts.append(start)
    return sorted(starts)


def book(patient, service_id, starts_at, reason, address="", phone=""):
    """Books the time, or raises TimeNotAvailable or Service.DoesNotExist."""
    try:
        with transaction.atomic():
            provider = lock_people(
                Provider.objects.filter(services=service_id, is_listed=True), patient.pk
            )
            service = Service.objects.select_related("provider").get(
                pk=service_id, provider=provider, is_published=True
            )
            if starts_at not in open_starts(service, patient, HORIZON_DAYS):
                raise TimeNotAvailable
            if phone:
                patient.phone = phone
                patient.save(update_fields=["phone"])
            return Appointment.objects.create(
                patient=patient,
                provider=service.provider,
                service=service,
                visit_mode=service.visit_mode,
                reason=reason,
                address=address,
                patient_phone=phone,
                starts_at=starts_at,
                ends_at=starts_at + timedelta(minutes=service.duration_min),
                price=service.price,
                currency=service.currency,
            )
    except IntegrityError:
        raise TimeNotAvailable
