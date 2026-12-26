"""Keeps the calendars of doctors and DocMe the same, in both directions.

Busy times come from the calendar. Visits go to it: DocMe decides when a visit is, so a
visit that the doctor moves in their calendar stays where it is here, and one that they
delete there is not added again.

No transaction is open while an outside service answers.
"""

import logging
import time as clock
import traceback
from datetime import timedelta
from zoneinfo import ZoneInfo

from cryptography.fernet import InvalidToken
from django.db import transaction
from django.db.models import F, Q
from django.utils import timezone

from care.booking import HORIZON_DAYS
from care.models import Appointment, VisitMode
from connections.crypto import decrypt

from . import links
from .accounts import account_for, is_own
from .models import BusyTime, Calendar, VisitEvent
from .problems import Problem, Refused

log = logging.getLogger(__name__)

Status = Appointment.Status
# A visit that is over stays in the doctor's calendar.
KEPT = [Status.CONFIRMED, Status.COMPLETED, Status.NO_SHOW]


def sync_calendar(calendar, until=None):
    """Reads the busy times and writes the visits. A failure is kept with the calendar,
    and leaves the busy times as they were. After [until], a time from
    time.monotonic(), it writes no more visits; the next sync does the rest."""
    busy, problem = None, ""
    try:
        busy = read_busy(calendar)
    except Exception as error:
        problem = _explain(error)
    write_problem = write_visits(calendar, until)
    _save(calendar, busy, problem or write_problem)


def write_visits(calendar, until=None):
    """Returns the problem there was, or an empty text."""
    try:
        # Nothing is written to a link, so it has no changes.
        if has_changes(calendar):
            _write(calendar, until)
    except Exception as error:
        return _explain(error)
    return ""


def has_changes(calendar):
    return any(rows.exists() for rows in _changes(calendar))


def _changes(calendar):
    """What to remove, to move and to add."""
    events = calendar.visit_events.select_related("appointment__patient")
    if not calendar.adds_visits:
        return events, events.none(), Appointment.objects.none()
    now = timezone.now()
    written = events.filter(appointment__isnull=False).exclude(external_id="")
    return (
        events.filter(Q(appointment=None) | ~Q(appointment__status__in=KEPT)),
        written.filter(
            appointment__status=Status.CONFIRMED, appointment__ends_at__gt=now
        ).exclude(starts_at=F("appointment__starts_at"), ends_at=F("appointment__ends_at")),
        Appointment.objects.filter(
            provider=calendar.provider_id, status=Status.CONFIRMED, ends_at__gt=now
        )
        .exclude(pk__in=written.values("appointment"))
        .select_related("patient")
        .order_by("starts_at"),
    )


def _write(calendar, until):
    account = account_for(calendar.connection)
    to_remove, to_move, to_add = _changes(calendar)
    steps = [
        *((_remove, event) for event in to_remove),
        *((_move, event) for event in to_move),
        *((_add, visit) for visit in to_add),
    ]
    refused = None
    for step, row in steps:
        if until is not None and clock.monotonic() > until:
            break
        try:
            step(account, calendar, row)
        except Refused as error:
            refused = error
    if refused:
        raise refused


def _remove(account, calendar, event):
    account.remove(calendar.external_id, event.external_id, event.key)
    event.delete()


def _move(account, calendar, event):
    event.starts_at, event.ends_at = event.appointment.starts_at, event.appointment.ends_at
    account.move(calendar.external_id, event.external_id, event)
    event.save(update_fields=["starts_at", "ends_at"])


def _add(account, calendar, visit):
    event, is_new = VisitEvent.objects.get_or_create(
        calendar=calendar,
        appointment=visit,
        defaults={"starts_at": visit.starts_at, "ends_at": visit.ends_at},
    )
    # It may have moved since an earlier try.
    event.starts_at, event.ends_at = visit.starts_at, visit.ends_at
    event.external_id, event.ical_uid = account.add(
        calendar.external_id, event, visit_title(visit), visit_place(visit), not is_new
    )
    saved = VisitEvent.objects.filter(pk=event.pk).update(
        starts_at=event.starts_at,
        ends_at=event.ends_at,
        external_id=event.external_id,
        ical_uid=event.ical_uid,
    )
    if not saved:
        # The doctor took the calendar out of DocMe in the meantime.
        account.remove(calendar.external_id, event.external_id, event.key)


def visit_title(visit):
    """All that DocMe tells a calendar about a visit, with [visit_place]: other people
    may see it. Never the problem, the phone number or the service."""
    return f"{visit.patient.full_name} ({visit.get_visit_mode_display().lower()})"


def visit_place(visit):
    return visit.address if visit.visit_mode == VisitMode.HOME_VISIT else ""


def read_busy(calendar):
    """Merged (start, end) pairs, without what DocMe wrote. Raises Problem."""
    if calendar.kind == Calendar.Kind.LINK:
        if not (url := link_of(calendar)):
            raise Problem("DocMe lost this link. Remove it here and add it again.")
        return read_link(url, calendar.provider)
    zone = ZoneInfo(calendar.provider.timezone)
    account = account_for(calendar.connection)
    start, end = _span()
    return _others(
        calendar.provider, account.busy(calendar.external_id, start, end, zone), start, end
    )


def link_of(calendar):
    """Empty when SECRET_KEY was changed since."""
    try:
        return decrypt(calendar.url)
    except InvalidToken:
        return ""


def read_link(url, provider):
    start, end = _span()
    content = links.fetch(url)
    return _others(
        provider, links.busy(content, start, end, ZoneInfo(provider.timezone)), start, end
    )


def _span():
    # Longer than patients can book ahead, for when a calendar cannot be read for a while.
    now = timezone.now()
    return now - timedelta(days=1), now + timedelta(days=HORIZON_DAYS + 7)


def _others(provider, times, start, end):
    written = VisitEvent.objects.filter(calendar__provider=provider)
    own = {i for ids in written.values_list("external_id", "ical_uid") for i in ids if i}
    return merged(
        (max(begins, start), min(ends, end))
        for ids, begins, ends in times
        if begins < ends
        and begins < end
        and ends > start
        and not is_own(*ids)
        and own.isdisjoint(ids)
    )


def merged(times):
    result = []
    for start, end in sorted(times):
        if result and start <= result[-1][1]:
            result[-1] = (result[-1][0], max(end, result[-1][1]))
        else:
            result.append((start, end))
    return result


def _save(calendar, busy, problem):
    calendar.problem = problem
    if busy is None:
        Calendar.objects.filter(pk=calendar.pk).update(problem=problem)
        return
    calendar.synced_at = timezone.now()
    with transaction.atomic():
        # The lock keeps two syncs at once from both adding their times. The doctor may
        # also have removed the calendar by now.
        if Calendar.objects.select_for_update().filter(pk=calendar.pk).first() is None:
            return
        save_busy(calendar, busy)
        Calendar.objects.filter(pk=calendar.pk).update(
            problem=problem, synced_at=calendar.synced_at
        )


def save_busy(calendar, busy):
    calendar.busy_times.all().delete()
    BusyTime.objects.bulk_create(
        BusyTime(calendar=calendar, starts_at=start, ends_at=end) for start, end in busy
    )


def remove_visits(calendars, seconds=10):
    """Takes the visits out of calendars that are about to go, as far as that works
    within [seconds]. Those still to come go first."""
    until = clock.monotonic() + seconds
    for calendar in calendars:
        try:
            account = None
            for event in calendar.visit_events.order_by("-starts_at"):
                if clock.monotonic() > until:
                    return
                account = account or account_for(calendar.connection)
                _remove(account, calendar, event)
        except Exception as error:
            _explain(error)


def _explain(error):
    """A sentence for the doctor. Something unexpected is logged by place only, because
    its text can have a link or a patient in it."""
    if isinstance(error, Problem):
        return str(error)
    log.error(
        "%s in a calendar sync\n%s",
        type(error).__name__,
        "".join(traceback.format_tb(error.__traceback__)),
    )
    return "DocMe could not read this calendar. It tries again by itself."
