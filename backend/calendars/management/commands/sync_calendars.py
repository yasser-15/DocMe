import logging
import time as clock

from django.core.management.base import BaseCommand
from django.db import close_old_connections

from calendars.models import Calendar
from calendars.sync import has_changes, sync_calendar, write_visits
from google_business.importing import refresh_due

log = logging.getLogger(__name__)

ROUND_SECONDS = 60
READ_EVERY_SECONDS = 5 * 60
# So that a new calendar with hundreds of visits to add does not hold up the others.
WRITE_SECONDS = 15


class Command(BaseCommand):
    help = (
        "Reads the busy times of every connected calendar and writes the visits to them. "
        "Also refreshes what came from Google Business."
    )

    def add_arguments(self, parser):
        parser.add_argument(
            "--watch",
            action="store_true",
            help="Keep going until stopped: visits within a minute, busy times every five.",
        )

    def handle(self, *args, watch, **options):
        if not watch:
            for calendar in _calendars():
                sync_calendar(calendar)
            refresh_due()
            return
        read_at = {}
        try:
            while True:
                started = clock.monotonic()
                # Whatever goes wrong, such as a database that is away for a moment, the
                # next round comes.
                for work in (lambda: sync_round(read_at), refresh_due):
                    close_old_connections()
                    try:
                        work()
                    except Exception:
                        log.exception("A round of sync_calendars failed.")
                close_old_connections()
                clock.sleep(max(1, ROUND_SECONDS - (clock.monotonic() - started)))
        except KeyboardInterrupt:
            pass


def _calendars():
    return list(Calendar.objects.select_related("connection", "provider").order_by("pk"))


def sync_round(read_at):
    """[read_at] is when each calendar was last read, and is kept between rounds."""
    started = clock.monotonic()
    calendars = _calendars()
    for calendar in calendars:
        # One with a problem waits until it is read again, so that it does not hold up
        # the others every minute.
        if not calendar.problem and has_changes(calendar):
            if problem := write_visits(calendar, clock.monotonic() + WRITE_SECONDS):
                calendar.problem = problem
                Calendar.objects.filter(pk=calendar.pk).update(problem=problem)
    due = [c for c in calendars if started - read_at.get(c.pk, -1e9) >= READ_EVERY_SECONDS]
    # The longest ago first: many slow ones can take more than a round.
    for calendar in sorted(due, key=lambda c: read_at.get(c.pk, -1e9)):
        if clock.monotonic() - started > ROUND_SECONDS:
            break
        read_at[calendar.pk] = clock.monotonic()
        sync_calendar(calendar, clock.monotonic() + WRITE_SECONDS)
