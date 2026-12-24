"""Which times can be booked, and booking one of them.

`slots/` and booking both use `open_starts`, so they cannot disagree.
"""

from datetime import UTC, datetime, timedelta
from zoneinfo import ZoneInfo

from django.contrib.auth import get_user_model
from django.db import IntegrityError, transaction
from django.db.models import Q
from django.utils import timezone

from .models import Appointment, Provider, Service

HORIZON_DAYS = 60


class TimeNotAvailable(Exception):
    pass


def local_start(day, start_time, zone):
    """The UTC moment of a local time, or None if clocks skip it that day."""
    local = datetime.combine(day, start_time)
    moment = local.replace(tzinfo=zone).astimezone(UTC)
    if moment.astimezone(zone).replace(tzinfo=None) != local:
        return None
    return moment


def open_starts(service, patient, days):
    now = timezone.now()
    until = now + timedelta(days=days)
    duration = timedelta(minutes=service.duration_min)
    zone = ZoneInfo(service.provider.timezone)

    times_by_weekday = {}
    for opening in service.opening_times.all():
        times_by_weekday.setdefault(opening.weekday, []).append(opening.start_time)

    busy = list(
        Appointment.objects.filter(
            Q(provider=service.provider) | Q(patient=patient),
            status__in=Appointment.ACTIVE,
            ends_at__gt=now,
            starts_at__lt=until + duration,
        ).values_list("starts_at", "ends_at")
    )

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


def book(patient, service_id, starts_at, reason="", address=""):
    """Books the time, or raises TimeNotAvailable or Service.DoesNotExist."""
    try:
        with transaction.atomic():
            # Provider first, then patient, always: the same order everywhere
            # means two bookings can never wait for each other.
            provider = Provider.objects.select_for_update(of=("self",)).get(
                services=service_id
            )
            get_user_model().objects.select_for_update().get(pk=patient.pk)
            service = Service.objects.select_related("provider").get(
                pk=service_id, provider=provider, is_published=True
            )
            if starts_at not in open_starts(service, patient, HORIZON_DAYS):
                raise TimeNotAvailable
            return Appointment.objects.create(
                patient=patient,
                provider=service.provider,
                service=service,
                visit_mode=service.visit_mode,
                reason=reason,
                address=address,
                starts_at=starts_at,
                ends_at=starts_at + timedelta(minutes=service.duration_min),
                price=service.price,
                currency=service.currency,
            )
    except IntegrityError:
        raise TimeNotAvailable
