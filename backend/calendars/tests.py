import gzip
import re
import socket
import ssl
import tempfile
import threading
import time as clock
from datetime import UTC, date, datetime, timedelta
from pathlib import Path
from unittest import mock
from zoneinfo import ZoneInfo

import icalendar
import requests
from cryptography import x509
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec
from cryptography.x509.oid import NameOID
from django.core.management import call_command
from django.test import SimpleTestCase, TestCase, override_settings
from rest_framework.test import APIClient

from care.models import Appointment
from connections.models import Connection
from docme.testing import (
    MEDICAL_FILE_SECRETS,
    MONDAY,
    CleanCacheMixin,
    add_appointment,
    add_medical_file,
    client_for,
    fast_passwords,
    freeze,
    iso,
    make_doctor,
    make_service,
    make_user,
)

from . import links
from .management.commands.sync_calendars import sync_round
from .models import BusyTime, Calendar, VisitEvent, VisitFeed
from .problems import Problem
from .sync import sync_calendar
from .testing import FakeGoogle, FakeMicrosoft, Outside, answer, connect, oauth_clients
from .views import CalendarThrottle

URL = "/api/provider/calendars/"
Status = Appointment.Status
KAMPALA = ZoneInfo("Africa/Kampala")
NOON = datetime(2027, 1, 4, 9, 0, tzinfo=UTC)  # Monday 12:00 in Kampala
HOUR = timedelta(hours=1)
DAY = timedelta(days=1)
WEEK = timedelta(days=7)
MAIN = "doctor@example.com"
LINK = "https://calendar.example.com/secret-abc/basic.ics"


def ics(*events, before=""):
    lines = ["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:test", *before.split("\n")]
    for number, event in enumerate(events):
        lines += ["BEGIN:VEVENT", f"UID:event-{number}", *event.split("\n"), "END:VEVENT"]
    return "\r\n".join([*filter(None, lines), "END:VCALENDAR", ""]).encode()


class CalendarTestCase(CleanCacheMixin, TestCase):
    """The clock stands at Monday 4 January 2027, 09:00 in Kampala."""

    def setUp(self):
        super().setUp()
        patcher = freeze(MONDAY)
        patcher.start()
        self.addCleanup(patcher.stop)
        self.provider = make_doctor()
        self.client = client_for(self.provider.user)
        self.ann = make_user()
        self.service = make_service(self.provider)

    def visit(self, starts_at=NOON, status=Status.CONFIRMED, **fields):
        return add_appointment(self.service, self.ann, starts_at, status=status, **fields)

    def busy(self):
        return list(
            BusyTime.objects.filter(calendar__provider=self.provider).values_list(
                "starts_at", "ends_at"
            )
        )

    def sync(self):
        response = self.client.post(f"{URL}sync/")
        self.assertEqual(response.status_code, 200, response.content)
        return response.json()["results"]

    def slots(self, client=None):
        response = (client or client_for(self.ann)).get(
            f"/api/providers/{self.provider.pk}/slots/", {"service": self.service.pk}
        )
        self.assertEqual(response.status_code, 200, response.content)
        return response.json()["results"]

    def serve(self, content):
        """The link gives this from now on."""
        patcher = mock.patch("calendars.links.fetch", return_value=content)
        self.fetch = patcher.start()
        self.addCleanup(patcher.stop)

    def add_link(self, url=LINK, **fields):
        return self.client.post(URL, {"url": url, "name": "Hospital", **fields})


class AccountTestCase(CalendarTestCase):
    service_name = "google_calendar"
    external_id = MAIN

    def add_calendar(self, adds_visits=True, external_id=None):
        response = self.client.post(
            URL,
            {
                "service": self.service_name,
                "external_id": external_id or self.external_id,
                "adds_visits": adds_visits,
            },
        )
        self.assertEqual(response.status_code, 201, response.content)
        return response.json()


@fast_passwords
@oauth_clients
class GoogleTests(AccountTestCase):
    def setUp(self):
        super().setUp()
        self.google = FakeGoogle(self)
        connect(self.provider.user)

    def test_reads_busy_times_without_titles(self):
        self.google.add("a", NOON, NOON + HOUR, summary="Dentist")
        row = self.add_calendar(adds_visits=False)
        self.assertEqual(row["kind"], "google")
        self.assertEqual(row["name"], "Dr. One")
        self.assertEqual(row["synced_at"], iso(MONDAY))
        self.assertEqual(row["problem"], "")
        self.assertEqual(self.busy(), [(NOON, NOON + HOUR)])

    def test_what_does_not_keep_the_doctor_busy(self):
        self.google.add("free", NOON, NOON + HOUR, transparency="transparent")
        self.google.add("cancelled", NOON, NOON + HOUR, status="cancelled")
        self.google.add("office", NOON, NOON + HOUR, eventType="workingLocation")
        no = [{"self": True, "responseStatus": "declined"}]
        self.google.add("declined", NOON, NOON + HOUR, attendees=no)
        self.google.add("empty", NOON, NOON)
        self.add_calendar()
        self.assertEqual(self.busy(), [])
        maybe = [{"self": True, "responseStatus": "tentative"}]
        self.google.add("maybe", NOON, NOON + HOUR, attendees=maybe)
        self.sync()
        self.assertEqual(self.busy(), [(NOON, NOON + HOUR)])

    def test_a_busy_day_is_a_day_where_the_doctor_is(self):
        self.google.add("holiday", date(2027, 1, 6), date(2027, 1, 7))
        self.add_calendar()
        start = datetime(2027, 1, 6, tzinfo=KAMPALA).astimezone(UTC)
        self.assertEqual(self.busy(), [(start, start + DAY)])

    def test_every_page_is_read_and_overlaps_are_merged(self):
        self.google.page_size = 2
        for number in range(5):
            self.google.add(f"e{number}", NOON + number * DAY, NOON + number * DAY + HOUR)
        self.google.add("overlap", NOON + HOUR / 2, NOON + 2 * HOUR)
        self.google.add("after", NOON + 2 * HOUR, NOON + 3 * HOUR)
        self.add_calendar()
        self.assertEqual(len(self.busy()), 5)
        self.assertEqual(self.busy()[0], (NOON, NOON + 3 * HOUR))

    def test_what_is_gone_from_the_calendar_is_free_again(self):
        self.google.add("a", NOON, NOON + HOUR)
        self.add_calendar()
        self.google.events[MAIN].clear()
        self.sync()
        self.assertEqual(self.busy(), [])

    def test_a_confirmed_visit_is_added_once(self):
        add_medical_file(self.ann)
        visit = self.visit(reason="Chest pain", patient_phone="+256700000000")
        self.visit(NOON + DAY, status=Status.REQUESTED)
        self.add_calendar()
        self.sync()
        [event] = self.google.visits()
        self.assertEqual(event["summary"], "Ann Example (in person)")
        self.assertEqual(event["start"]["dateTime"], iso(visit.starts_at))
        self.assertEqual(event["end"]["dateTime"], iso(visit.ends_at))
        self.assertEqual(event["visibility"], "private")
        for secret in [*MEDICAL_FILE_SECRETS, "Chest pain", "+256700000000", "Visit"]:
            self.assertNotIn(secret, str(event))
        # Its own visit is not something else the doctor is busy with.
        self.assertEqual(self.busy(), [])

    def test_the_address_of_a_home_visit_is_the_place(self):
        self.visit(visit_mode="home_visit", address="Plot 5, Kampala")
        self.add_calendar()
        [event] = self.google.visits()
        self.assertEqual(event["summary"], "Ann Example (home visit)")
        self.assertEqual(event["location"], "Plot 5, Kampala")

    def test_a_visit_that_moved_is_moved(self):
        visit = self.visit()
        self.add_calendar()
        visit.starts_at, visit.ends_at = NOON + DAY, NOON + DAY + HOUR
        visit.save()
        self.sync()
        [event] = self.google.visits()
        self.assertEqual(event["start"]["dateTime"], iso(NOON + DAY))
        self.assertEqual(event["end"]["dateTime"], iso(NOON + DAY + HOUR))
        self.google.requests.clear()
        self.sync()
        self.assertEqual([r for r in self.google.requests if not r.startswith("GET")], [])

    def test_a_cancelled_visit_is_removed(self):
        visit = self.visit()
        self.add_calendar()
        visit.status = Status.CANCELLED
        visit.save()
        self.sync()
        self.assertEqual(self.google.visits(), [])
        self.assertFalse(VisitEvent.objects.exists())

    def test_a_visit_that_is_over_stays(self):
        visit = self.visit()
        self.add_calendar()
        for status in (Status.COMPLETED, Status.NO_SHOW):
            visit.status = status
            visit.save()
            self.sync()
            self.assertEqual(len(self.google.visits()), 1)

    def test_a_deleted_visit_is_removed(self):
        visit = self.visit()
        self.add_calendar()
        visit.delete()
        self.sync()
        self.assertEqual(self.google.visits(), [])

    def test_what_the_doctor_deleted_does_not_come_back(self):
        visit = self.visit()
        self.add_calendar()
        [event] = self.google.visits()
        event["status"] = "cancelled"
        self.sync()
        self.assertEqual(self.google.visits(), [])
        visit.starts_at, visit.ends_at = NOON + DAY, NOON + DAY + HOUR
        visit.save()
        self.assertEqual(self.sync()[0]["problem"], "")
        self.assertEqual(self.google.visits(), [])

    def test_what_the_doctor_moved_there_does_not_move_the_visit(self):
        visit = self.visit()
        self.add_calendar()
        [event] = self.google.visits()
        event["start"] = {"dateTime": iso(NOON + DAY)}
        event["end"] = {"dateTime": iso(NOON + DAY + HOUR)}
        self.sync()
        visit.refresh_from_db()
        self.assertEqual(visit.starts_at, NOON)
        self.assertEqual(self.busy(), [])

    def test_a_lost_answer_does_not_add_it_twice(self):
        visit = self.visit()
        self.google.loses_answers = True
        self.assertIn("did not answer", self.add_calendar()["problem"])
        self.assertEqual(len(self.google.visits()), 1)
        # Not even when it moved in between.
        visit.starts_at, visit.ends_at = NOON + DAY, NOON + DAY + HOUR
        visit.save()
        self.google.loses_answers = False
        self.assertEqual(self.sync()[0]["problem"], "")
        [event] = self.google.visits()
        self.assertEqual(event["start"]["dateTime"], iso(NOON + DAY))
        self.assertEqual(self.busy(), [])

    def test_a_visit_cancelled_after_a_lost_answer_is_removed(self):
        visit = self.visit()
        self.google.loses_answers = True
        self.add_calendar()
        self.google.loses_answers = False
        visit.status = Status.CANCELLED
        visit.save()
        self.sync()
        self.assertEqual(self.google.visits(), [])

    def test_the_feed_in_the_same_calendar_is_not_busy(self):
        visit = self.visit()
        self.google.add("copy", NOON, NOON + HOUR, iCalUID=f"{visit.pk}@docme")
        self.add_calendar()
        self.assertEqual(self.busy(), [])

    def test_the_same_calendar_read_from_a_link_is_not_busy(self):
        self.visit()
        self.add_calendar()
        uid = self.google.visits()[0]["iCalUID"]
        self.serve(ics("DTSTART:20270104T090000Z\nDTEND:20270104T093000Z").replace(
            b"UID:event-0", f"UID:{uid}".encode()
        ))
        self.assertEqual(self.add_link().status_code, 201)
        self.assertEqual(self.busy(), [])

    def test_failures_keep_what_was_known(self):
        self.google.add("a", NOON, NOON + HOUR)
        self.add_calendar()
        limit = {"error": {"errors": [{"reason": "userRateLimitExceeded"}]}}
        for failure, sentence in (
            (answer(429), "did not answer"),
            (answer(503), "did not answer"),
            (answer(403, limit), "did not answer"),
            (requests.ReadTimeout(), "did not answer"),
            (requests.ConnectionError(), "did not answer"),
            (answer(403), "does not let DocMe"),
            (answer(404), "no longer in"),
        ):
            with self.subTest(sentence=sentence, failure=failure):
                self.google.broken = {"GET /calendar/v3/calendars": failure}
                [row] = self.sync()
                self.assertIn(sentence, row["problem"])
                self.assertEqual(self.busy(), [(NOON, NOON + HOUR)])
        self.google.broken = {}
        self.assertEqual(self.sync()[0]["problem"], "")

    def test_the_permission_was_taken_back(self):
        self.google.add("a", NOON, NOON + HOUR)
        self.add_calendar()
        # The token looks good for a year, but Google does not take it any more.
        self.google.tokens = set()
        self.google.token_answers = [answer(400, {"error": "invalid_grant"})]
        self.assertEqual(
            self.sync()[0]["problem"], "Connect your Google Calendar account again."
        )
        self.assertTrue(Connection.objects.get().needs_sign_in)
        self.assertEqual(self.busy(), [(NOON, NOON + HOUR)])

    def test_a_token_that_stopped_working_early_is_replaced(self):
        self.google.tokens = {"access-2"}
        body = {"access_token": "access-2", "expires_in": 3600}
        self.google.token_answers = [answer(200, body)]
        self.assertEqual(self.add_calendar()["problem"], "")

    def test_a_problem_with_one_calendar_leaves_the_others_alone(self):
        self.google.calendars["b"] = {"summary": "B", "accessRole": "owner"}
        self.google.events["b"] = {}
        self.add_calendar()
        self.add_calendar(external_id="b")
        self.google.add("x", NOON, NOON + HOUR, calendar="b")
        self.google.broken = {f"GET /calendar/v3/calendars/{MAIN}": answer(500)}
        rows = {row["name"]: row["problem"] for row in self.sync()}
        self.assertTrue(rows["Dr. One"])
        self.assertEqual(rows["B"], "")
        self.assertEqual(self.busy(), [(NOON, NOON + HOUR)])

    def test_a_visit_that_is_refused_does_not_hold_up_the_next(self):
        self.visit()
        self.visit(NOON + DAY)
        self.google.broken = {f"POST /calendar/v3/calendars/{MAIN}": answer(400)}
        self.assertIn("did not accept", self.add_calendar()["problem"])
        self.assertEqual(sum(r.startswith("POST") for r in self.google.requests), 2)

    def test_something_unexpected_is_logged_without_what_it_was_about(self):
        self.google.broken = {
            "GET /calendar/v3/calendars": answer(200, {"items": [{"summary": "Secret"}]})
        }
        self.visit()
        with self.assertLogs("calendars", "ERROR") as logs:
            row = self.add_calendar()
        self.assertIn("could not read", row["problem"])
        self.assertEqual(len(self.google.visits()), 1)
        self.assertIn("KeyError", logs.output[0])
        self.assertNotIn("Secret", logs.output[0])

    def test_a_request_does_not_go_on_with_visits_forever(self):
        self.visit()
        self.google.add("a", NOON + DAY, NOON + DAY + HOUR)
        with mock.patch("calendars.views.WORK_SECONDS", -1):
            row = self.add_calendar()
        self.assertEqual((row["problem"], self.google.visits()), ("", []))
        self.assertEqual(self.busy(), [(NOON + DAY, NOON + DAY + HOUR)])
        call_command("sync_calendars")
        self.assertEqual(len(self.google.visits()), 1)

    def test_choices(self):
        self.google.calendars["team"] = {"summary": "Team", "accessRole": "reader"}
        self.google.calendars["b"] = {
            "summary": "Long name", "summaryOverride": "B", "accessRole": "writer"
        }  # fmt: skip
        query = {"service": "google_calendar"}
        body = self.client.get(f"{URL}choices/", query).json()
        self.assertEqual(
            body["results"],
            [
                {"id": MAIN, "name": "Dr. One", "detail": "Main calendar"},
                {"id": "team", "name": "Team", "detail": "Read only"},
                {"id": "b", "name": "B", "detail": ""},
            ],
        )
        self.google.events["b"] = {}
        self.add_calendar(external_id="b")
        body = self.client.get(f"{URL}choices/", query).json()
        self.assertEqual([row["id"] for row in body["results"]], [MAIN, "team"])

    def test_choices_with_a_problem(self):
        query = {"service": "google_calendar"}
        self.google.broken = {"GET /calendar/v3/users": answer(500)}
        self.assertEqual(self.client.get(f"{URL}choices/", query).status_code, 502)
        Connection.objects.update(needs_sign_in=True)
        response = self.client.get(f"{URL}choices/", query)
        self.assertEqual(response.status_code, 409)
        self.assertIn("Connect your Google Calendar account again", response.json()["detail"])
        Connection.objects.all().delete()
        self.assertEqual(self.client.get(f"{URL}choices/", query).status_code, 409)
        self.assertEqual(
            self.client.get(f"{URL}choices/", {"service": "google_business"}).status_code, 400
        )

    def test_visits_need_a_calendar_that_can_be_written_to(self):
        self.google.calendars["team"] = {"summary": "Team", "accessRole": "reader"}
        self.google.events["team"] = {}
        body = {"service": "google_calendar", "external_id": "team", "adds_visits": True}
        response = self.client.post(URL, body)
        self.assertEqual(response.status_code, 400)
        self.assertIn("adds_visits", response.json())
        row = self.add_calendar(adds_visits=False, external_id="team")
        response = self.client.patch(f"{URL}{row['id']}/", {"adds_visits": True})
        self.assertEqual(response.status_code, 400)
        self.assertFalse(Calendar.objects.get().adds_visits)

    def test_a_calendar_that_does_not_exist(self):
        body = {"service": "google_calendar", "external_id": "nope"}
        response = self.client.post(URL, body)
        self.assertEqual(response.status_code, 400)
        self.assertIn("external_id", response.json())
        self.assertFalse(Calendar.objects.exists())

    def test_the_same_calendar_twice(self):
        self.add_calendar()
        body = {"service": "google_calendar", "external_id": MAIN}
        self.assertEqual(self.client.post(URL, body).status_code, 409)
        self.assertEqual(Calendar.objects.count(), 1)

    def test_turning_visits_off_and_on(self):
        self.visit()
        row = self.add_calendar()
        response = self.client.patch(f"{URL}{row['id']}/", {"adds_visits": False})
        self.assertEqual(response.status_code, 200)
        self.assertFalse(response.json()["adds_visits"])
        self.assertEqual(self.google.visits(), [])
        self.client.patch(f"{URL}{row['id']}/", {"adds_visits": True})
        self.assertEqual(len(self.google.visits()), 1)

    def test_removing_and_adding_the_calendar(self):
        self.visit()
        row = self.add_calendar()
        self.assertEqual(self.client.delete(f"{URL}{row['id']}/").status_code, 204)
        self.assertEqual(self.google.visits(), [])
        self.assertEqual(self.client.get(URL).json()["results"], [])
        self.add_calendar()
        self.assertEqual(len(self.google.visits()), 1)

    def test_a_calendar_can_be_removed_when_google_is_away(self):
        self.visit()
        row = self.add_calendar()
        self.google.broken = {"DELETE": requests.ConnectTimeout()}
        self.assertEqual(self.client.delete(f"{URL}{row['id']}/").status_code, 204)
        self.assertFalse(Calendar.objects.exists())

    def test_removed_while_a_visit_is_being_added(self):
        self.visit()
        self.add_calendar(adds_visits=False)
        calendar = Calendar.objects.get()
        calendar.adds_visits = True
        real = self.google.answer

        def answer_late(method, *args):
            response = real(method, *args)
            if method == "POST":
                Calendar.objects.all().delete()
            return response

        self.google.answer = answer_late
        sync_calendar(calendar)
        self.assertEqual(self.google.visits(), [])
        self.assertFalse(BusyTime.objects.exists())

    def test_patients_cannot_book_a_busy_time(self):
        self.assertIn(iso(NOON), self.slots())
        self.google.add("a", NOON - HOUR, NOON + timedelta(minutes=1))
        self.add_calendar()
        self.assertNotIn(iso(NOON), self.slots())
        body = {
            "service_id": self.service.pk,
            "starts_at": iso(NOON),
            "reason": "Headache",
            "phone": "+256700000000",
        }
        self.assertEqual(client_for(self.ann).post("/api/appointments/", body).status_code, 409)
        body["starts_at"] = iso(NOON + WEEK)
        response = client_for(self.ann).post("/api/appointments/", body)
        self.assertEqual(response.status_code, 201, response.content)

    def test_a_cancelled_visit_frees_its_time_for_others(self):
        visit = self.visit()
        self.add_calendar()
        other = client_for(make_user("other@example.com"))
        self.assertNotIn(iso(NOON), self.slots(other))
        response = client_for(self.ann).post(f"/api/appointments/{visit.pk}/cancel/")
        self.assertEqual(response.status_code, 200, response.content)
        # At once, although the calendar does not know yet.
        self.assertIn(iso(NOON), self.slots(other))
        self.sync()
        self.assertIn(iso(NOON), self.slots(other))


@fast_passwords
@oauth_clients
class MicrosoftTests(AccountTestCase):
    service_name = "microsoft_calendar"
    external_id = "cal-1"

    def setUp(self):
        super().setUp()
        self.microsoft = FakeMicrosoft(self)
        connect(self.provider.user, "microsoft_calendar")

    def test_reads_busy_times(self):
        self.microsoft.page_size = 2
        self.microsoft.add("busy", NOON, NOON + HOUR)
        self.microsoft.add("away", NOON + DAY, NOON + DAY + HOUR, showAs="oof")
        self.microsoft.add("maybe", NOON + 2 * DAY, NOON + 2 * DAY + HOUR, showAs="tentative")
        self.microsoft.add("free", NOON + 3 * DAY, NOON + 4 * DAY, showAs="free")
        self.microsoft.add("home", NOON + 3 * DAY, NOON + 4 * DAY, showAs="workingElsewhere")
        self.microsoft.add("cancelled", NOON + 3 * DAY, NOON + 4 * DAY, isCancelled=True)
        declined = {"response": "declined"}
        self.microsoft.add("no", NOON + 3 * DAY, NOON + 4 * DAY, responseStatus=declined)
        row = self.add_calendar()
        self.assertEqual((row["kind"], row["name"]), ("microsoft", "Calendar"))
        self.assertEqual(self.busy(), [(NOON + n * DAY, NOON + n * DAY + HOUR) for n in range(3)])

    def test_a_busy_day_is_a_day_where_the_doctor_is(self):
        midnight = datetime(2027, 1, 6)
        self.microsoft.add("holiday", midnight, midnight + DAY, isAllDay=True)
        self.add_calendar()
        start = midnight.replace(tzinfo=KAMPALA).astimezone(UTC)
        self.assertEqual(self.busy(), [(start, start + DAY)])

    def test_a_visit_is_added_moved_and_removed(self):
        visit = self.visit(reason="Chest pain")
        self.add_calendar()
        self.sync()
        [event] = self.microsoft.visits()
        self.assertEqual(event["subject"], "Ann Example (in person)")
        self.assertEqual(
            event["start"], {"dateTime": "2027-01-04T09:00:00", "timeZone": "UTC"}
        )
        self.assertNotIn("Chest pain", str(event))
        self.assertEqual(self.busy(), [])

        visit.starts_at, visit.ends_at = NOON + DAY, NOON + DAY + HOUR
        visit.save()
        self.sync()
        [event] = self.microsoft.visits()
        self.assertEqual(event["start"]["dateTime"], "2027-01-05T09:00:00")

        visit.status = Status.CANCELLED
        visit.save()
        self.sync()
        self.assertEqual(self.microsoft.visits(), [])

    def test_a_lost_answer_does_not_add_it_twice(self):
        self.visit()
        self.microsoft.loses_answers = True
        self.assertIn("did not answer", self.add_calendar()["problem"])
        self.microsoft.loses_answers = False
        self.assertEqual(self.sync()[0]["problem"], "")
        [event] = self.microsoft.visits()
        self.assertEqual(VisitEvent.objects.get().external_id, event["id"])

    def test_a_visit_cancelled_after_a_lost_answer_is_removed(self):
        visit = self.visit()
        self.microsoft.loses_answers = True
        self.add_calendar()
        self.microsoft.loses_answers = False
        visit.status = Status.CANCELLED
        visit.save()
        self.sync()
        self.assertEqual(self.microsoft.visits(), [])

    def test_a_repeated_visit_that_microsoft_refuses_was_deleted_there(self):
        self.visit()
        self.microsoft.broken = {"POST /v1.0/me": answer(409)}
        self.assertEqual(self.add_calendar()["problem"], "")
        self.microsoft.broken = {}
        self.sync()
        self.assertEqual(self.microsoft.visits(), [])

    def test_what_the_doctor_deleted_does_not_come_back(self):
        visit = self.visit()
        self.add_calendar()
        self.microsoft.events.clear()
        self.sync()
        visit.starts_at, visit.ends_at = NOON + DAY, NOON + DAY + HOUR
        visit.save()
        self.assertEqual(self.sync()[0]["problem"], "")
        self.assertEqual(self.microsoft.events, {})

    def test_the_feed_in_the_same_calendar_is_not_busy(self):
        visit = self.visit()
        uid = f"{visit.pk}@docme"
        self.microsoft.add("plain", NOON, NOON + HOUR, iCalUId=uid)
        wrapped = f"040000008200E00074C5B7101A82E008{uid.encode().hex().upper()}00"
        self.microsoft.add("wrapped", NOON, NOON + HOUR, iCalUId=wrapped)
        self.add_calendar()
        self.assertEqual(self.busy(), [])

    def test_the_same_calendar_read_from_a_link_is_not_busy(self):
        self.visit()
        self.add_calendar()
        uid = self.microsoft.visits()[0]["iCalUId"]
        self.serve(ics("DTSTART:20270104T090000Z\nDTEND:20270104T093000Z").replace(
            b"UID:event-0", f"UID:{uid}".encode()
        ))
        self.assertEqual(self.add_link().status_code, 201)
        self.assertEqual(self.busy(), [])

    def test_the_token_is_not_sent_elsewhere(self):
        page = {"value": [], "@odata.nextLink": "https://evil.example.com/next"}
        self.microsoft.broken = {"GET /v1.0/me/calendars/cal-1/calendarView": answer(200, page)}
        self.assertIn("did not answer", self.add_calendar()["problem"])
        self.assertNotIn("GET /next", self.microsoft.requests)

    def test_choices(self):
        self.microsoft.calendars["cal-2"] = {"name": "Birthdays", "canEdit": False}
        response = self.client.get(f"{URL}choices/", {"service": "microsoft_calendar"})
        self.assertEqual(
            response.json()["results"],
            [
                {"id": "cal-1", "name": "Calendar", "detail": "Main calendar"},
                {"id": "cal-2", "name": "Birthdays", "detail": "Read only"},
            ],
        )


@fast_passwords
class LinkTests(CalendarTestCase):
    def test_adding_one(self):
        self.serve(ics("DTSTART:20270104T090000Z\nDTEND:20270104T100000Z\nSUMMARY:Dentist"))
        response = self.add_link("webcal://calendar.example.com/secret-abc/basic.ics")
        self.assertEqual(response.status_code, 201, response.content)
        row = response.json()
        self.assertEqual(
            row,
            {
                "id": row["id"],
                "kind": "link",
                "name": "Hospital",
                "adds_visits": False,
                "synced_at": iso(MONDAY),
                "problem": "",
            },
        )
        self.fetch.assert_called_with(LINK)
        self.assertEqual(self.busy(), [(NOON, NOON + HOUR)])
        self.assertNotIn(iso(NOON), self.slots())

    def test_the_link_stays_secret(self):
        self.serve(ics())
        self.add_link()
        self.assertNotIn("secret-abc", str(Calendar.objects.values().get()))
        self.fetch.side_effect = ValueError(f"Something with {LINK}")
        with self.assertLogs("calendars", "ERROR") as logs:
            rows = self.sync()
        self.assertTrue(rows[0]["problem"])
        self.assertNotIn("secret-abc", str(rows) + str(logs.output))
        self.assertNotIn("secret-abc", self.client.get(URL).content.decode())

    def test_a_link_that_cannot_be_read_is_not_added(self):
        self.serve(b"<html>Sign in</html>")
        response = self.add_link()
        self.assertEqual(response.status_code, 400)
        self.assertEqual(response.json(), {"url": [links.NOT_A_CALENDAR]})
        self.fetch.side_effect = Problem(links.STOPPED)
        self.assertEqual(self.add_link().json(), {"url": [links.STOPPED]})
        self.assertFalse(Calendar.objects.exists())

    def test_a_link_that_stops_working_keeps_what_was_known(self):
        self.serve(ics("DTSTART:20270104T090000Z\nDTEND:20270104T100000Z"))
        self.add_link()
        self.fetch.side_effect = Problem(links.NO_ANSWER)
        self.assertEqual(self.sync()[0]["problem"], links.NO_ANSWER)
        self.assertEqual(self.busy(), [(NOON, NOON + HOUR)])
        self.fetch.side_effect = None
        self.assertEqual(self.sync()[0]["problem"], "")

    def test_after_the_secret_key_changed(self):
        self.serve(ics())
        self.add_link()
        with override_settings(SECRET_KEY="another key"):
            sync_calendar(Calendar.objects.get())
        self.assertIn("add it again", Calendar.objects.get().problem)

    def test_the_same_link_twice(self):
        self.serve(ics())
        self.assertEqual(self.add_link().status_code, 201)
        response = self.add_link("webcal://CALENDAR.example.com/secret-abc/basic.ics")
        self.assertEqual(response.status_code, 409)
        self.assertEqual(self.add_link(f"{LINK}?other=1").status_code, 201)

    def test_at_most_ten(self):
        self.serve(ics())
        for number in range(10):
            self.assertEqual(self.add_link(f"{LINK}?n={number}").status_code, 201)
        response = self.add_link()
        self.assertEqual(response.status_code, 409)
        self.assertIn("up to 10", response.json()["detail"])

    def test_docme_cannot_write_to_a_link(self):
        self.serve(ics())
        self.visit()
        calendar_id = self.add_link(adds_visits=True).json()["id"]
        self.assertFalse(Calendar.objects.get().adds_visits)
        response = self.client.patch(f"{URL}{calendar_id}/", {"adds_visits": True})
        self.assertEqual(response.status_code, 400)
        self.assertEqual(self.client.delete(f"{URL}{calendar_id}/").status_code, 204)

    def test_not_too_often(self):
        self.serve(ics())
        with mock.patch.object(CalendarThrottle, "rate", "2/hour"):
            self.assertEqual(self.add_link().status_code, 201)
            self.sync()
            self.assertEqual(self.client.post(f"{URL}sync/").status_code, 429)
            self.assertEqual(self.client.get(URL).status_code, 200)

    def test_strange_requests(self):
        for body in ([], {}, {"url": ""}, {"url": 5}, {"url": "x" * 3000}, {"url": "a\0b"}):
            response = self.client.post(URL, body)
            self.assertEqual(response.status_code, 400, body)


class IcalTests(SimpleTestCase):
    """What of an iCal file counts as busy, for a doctor in Kampala (UTC+3)."""

    def busy(self, *events, zone=KAMPALA, before=""):
        content = ics(*events, before=before)
        times = links.busy(content, MONDAY - DAY, MONDAY + 60 * DAY, zone)
        return [(start, end) for _, start, end in times]

    def starts(self, *events, **options):
        return sorted(start for start, _ in self.busy(*events, **options))

    def test_times(self):
        times = "DTSTART{0}:20270104T{1}\nDTEND{0}:20270104T{2}"
        for event in (
            times.format("", "090000Z", "100000Z"),
            times.format(";TZID=Europe/Paris", "100000", "110000"),
            times.format(";TZID=Romance Standard Time", "100000", "110000"),
            times.format(';TZID="/example.org/Europe/Paris"', "100000", "110000"),
            # Without a zone it is the time where the doctor is.
            times.format("", "120000", "130000"),
            times.format(";TZID=Nowhere", "120000", "130000"),
            "DTSTART:20270104T090000Z\nDURATION:PT1H",
        ):
            with self.subTest(event):
                self.assertEqual(self.busy(event), [(NOON, NOON + HOUR)])

    def test_the_zone_of_the_calendar(self):
        event = "DTSTART:20270104T100000\nDTEND:20270104T110000"
        found = self.busy(event, before="X-WR-TIMEZONE:Europe/Paris")
        self.assertEqual(found, [(NOON, NOON + HOUR)])

    def test_two_calendars_with_their_own_zone_of_the_same_name(self):
        event = "DTSTART;TZID=Custom:20270104T{0}0000\nDTEND;TZID=Custom:20270104T{0}3000"
        zone = (
            "BEGIN:VTIMEZONE\nTZID:Custom\nBEGIN:STANDARD\nDTSTART:19700101T000000\n"
            "TZOFFSETFROM:{0}\nTZOFFSETTO:{0}\nEND:STANDARD\nEND:VTIMEZONE"
        )
        for hour, offset in (("13", "+0400"), ("14", "+0500"), ("13", "+0400")):
            found = self.starts(event.format(hour), before=zone.format(offset))
            self.assertEqual(found, [NOON])

    def test_what_is_not_busy(self):
        event = "DTSTART:20270104T090000Z\nDTEND:20270104T100000Z\n"
        for line in (
            "TRANSP:TRANSPARENT",
            "STATUS:CANCELLED",
            "X-MICROSOFT-CDO-BUSYSTATUS:FREE",
            "X-MICROSOFT-CDO-BUSYSTATUS:WORKINGELSEWHERE",
        ):
            self.assertEqual(self.busy(event + line), [], line)
        self.assertEqual(len(self.busy(event + "TRANSP:OPAQUE")), 1)

    def test_a_whole_day_only_when_it_says_busy(self):
        event = "DTSTART;VALUE=DATE:20270106\nDTEND;VALUE=DATE:20270107\n"
        self.assertEqual(self.busy(event), [])
        self.assertEqual(self.busy(event + "TRANSP:TRANSPARENT"), [])
        start = datetime(2027, 1, 6, tzinfo=KAMPALA)
        for line in ("TRANSP:OPAQUE", "X-MICROSOFT-CDO-BUSYSTATUS:OOF"):
            self.assertEqual(self.busy(event + line), [(start, start + DAY)])

    def test_repeating(self):
        event = "DTSTART:20200106T090000Z\nDTEND:20200106T100000Z\nRRULE:FREQ=WEEKLY"
        found = self.starts(event)
        self.assertEqual(found[:2], [NOON, NOON + WEEK])
        self.assertEqual(len(found), 9)
        found = self.starts(f"{event}\nEXDATE:20270111T090000Z")
        self.assertEqual(found[:2], [NOON, NOON + 2 * WEEK])

    def test_repeating_keeps_the_local_time_when_clocks_change(self):
        event = (
            "DTSTART;TZID=America/New_York:20270201T120000\n"
            "DTEND;TZID=America/New_York:20270201T130000\nRRULE:FREQ=WEEKLY;UNTIL=20270401T000000Z"
        )
        times = links.busy(ics(event), MONDAY, MONDAY + 90 * DAY, KAMPALA)
        hours = {start.strftime("%m-%d"): start.hour for _, start, _ in times}
        self.assertEqual((hours["03-08"], hours["03-15"]), (17, 16))

    def test_one_of_a_series_that_was_moved_or_cancelled(self):
        rows = ics("DTSTART:20270104T090000Z\nDTEND:20270104T100000Z\nRRULE:FREQ=WEEKLY;COUNT=3")
        changed = (
            "BEGIN:VEVENT\r\nUID:event-0\r\nRECURRENCE-ID:{0}T090000Z\r\n"
            "DTSTART:{1}\r\nDTEND:{2}\r\n{3}END:VEVENT\r\n"
        )
        moved = changed.format("20270111", "20270112T090000Z", "20270112T100000Z", "")
        # To beyond what patients can book, and still not where it was.
        gone = changed.format("20270118", "20280118T090000Z", "20280118T100000Z", "")
        end = b"END:VCALENDAR"
        content = rows.replace(end, (moved + gone).encode() + end)
        found = [s for _, s, _ in links.busy(content, MONDAY, MONDAY + 60 * DAY, KAMPALA)]
        self.assertEqual(sorted(found), [NOON, NOON + 8 * DAY])

    def test_folded_lines_and_alarms(self):
        event = (
            "DTSTART:20270104T0900\n 00Z\nDTEND:20270104T100000Z\nDESCRIPTION:Long\n  text\n"
            "BEGIN:VALARM\nTRIGGER:-PT15M\nDURATION:PT5M\nEND:VALARM"
        )
        self.assertEqual(self.busy(event), [(NOON, NOON + HOUR)])

    def test_an_event_that_makes_no_sense_does_not_hide_the_others(self):
        good = "DTSTART:20270104T090000Z\nDTEND:20270104T100000Z"
        for bad in (
            "SUMMARY:No times",
            "DTSTART:rubbish\nDTEND:20270104T100000Z",
            "DTSTART:20270104T090000Z\nRRULE:FREQ=WEEKLY;UNTIL=rubbish",
        ):
            with self.subTest(bad):
                self.assertIn((NOON, NOON + HOUR), self.busy(bad, good))

    def test_not_a_calendar(self):
        whole = ics("DTSTART:20270104T090000Z\nDTEND:20270104T100000Z")
        for content in (b"", b"<html></html>", b"\xff\xfe", whole[:-20]):
            with self.assertRaisesMessage(Problem, links.NOT_A_CALENDAR):
                list(links.busy(content, MONDAY, MONDAY + DAY, KAMPALA))

    def test_what_would_take_forever(self):
        start = "DTSTART:20000101T000000Z\nDURATION:PT1S\n"
        for rule in (
            "RRULE:FREQ=SECONDLY",
            "RRULE:FREQ=MINUTELY;BYMONTH=2;BYMONTHDAY=30",
            "RRULE:FREQ=HOURLY",
            "RRULE:FREQ=DAILY;BYHOUR=1,2,3;BYMINUTE=1,2,3",
            "RRULE:FREQ=DAILY\nRRULE:FREQ=WEEKLY",
        ):
            with self.assertRaisesMessage(Problem, links.TOO_OFTEN):
                self.busy(start + rule)

    def test_limits(self):
        event = "DTSTART:20270104T090000Z\nDTEND:20270104T100000Z"
        with mock.patch.object(links, "MAX_EVENTS", 2):
            self.assertEqual(len(self.busy(event, event)), 2)
            with self.assertRaisesMessage(Problem, links.TOO_LARGE):
                self.busy(event, event, event)
        with mock.patch.object(links, "MAX_OCCURRENCES", 5):
            with self.assertRaisesMessage(Problem, links.TOO_LARGE):
                self.busy(f"{event}\nRRULE:FREQ=DAILY")
        with mock.patch.object(links, "EXPAND_SECONDS", -1):
            with self.assertRaisesMessage(Problem, links.TOO_LARGE):
                self.busy(event)

    def test_a_large_calendar_is_read_quickly(self):
        old = "DTSTART:20150104T090000Z\nDTEND:20150104T100000Z\nDESCRIPTION:" + "x" * 300
        started = clock.monotonic()
        new = "DTSTART:20270104T090000Z\nDTEND:20270104T100000Z"
        self.assertEqual(self.busy(*[old] * 10_000, new), [(NOON, NOON + HOUR)])
        self.assertLess(clock.monotonic() - started, 5)


class CleanLinkTests(SimpleTestCase):
    def test_accepted(self):
        for given, expected in {
            f" {LINK} ": LINK,
            "webcal://example.com/a.ics": "https://example.com/a.ics",
            "WEBCAL://Example.com:443/a%20b.ics?key=1&x=y#part": (
                "https://example.com/a%20b.ics?key=1&x=y"
            ),
            "https://example.com/a b.ics": "https://example.com/a%20b.ics",
            "https://example.com": "https://example.com/",
            "https://bücher.example/é.ics": "https://xn--bcher-kva.example/%C3%A9.ics",
        }.items():
            self.assertEqual(links.clean(given), expected)

    def test_refused(self):
        for url in (
            "", "calendar", "http://example.com/a.ics", "ftp://example.com/a.ics",
            "file:///etc/passwd", "https://", "https://localhost/a", "https://127.0.0.1/a",
            "https://2130706433/a", "https://0x7f.1/a", "https://[::1]/a", "https://[::1/a",
            "https://user:pass@example.com/a", "https://example.com@127.0.0.1/a",
            "https://example.com:8443/a", "https://example.com:x/a", "https://a..b/c",
            "https://example.com/" + "a" * 2000, "https://exa\nmple.com\\@localhost/",
        ):  # fmt: skip
            with self.subTest(url), self.assertRaisesMessage(Problem, links.NOT_A_LINK):
                links.clean(url)

    def test_public_addresses(self):
        for address in ("8.8.8.8", "2606:4700::1", "64:ff9b::808:808"):
            self.assertTrue(links.is_public(address), address)
        for address in (
            "127.0.0.1", "10.0.0.1", "172.16.0.1", "192.168.1.1", "169.254.169.254",
            "100.64.0.1", "0.0.0.0", "224.0.0.1", "255.255.255.255", "::1", "::", "fe80::1",
            "fc00::1", "fd00:ec2::254", "ff02::1", "::ffff:127.0.0.1", "::ffff:8.8.8.8",
            "64:ff9b::7f00:1", "64:ff9b::a9fe:a9fe", "2002:7f00:1::", "fec0::1", "::7f00:1",
        ):  # fmt: skip
            self.assertFalse(links.is_public(address), address)


class FetchTests(SimpleTestCase):
    """Which servers it talks to."""

    def fetch(self, pages, addresses, url=LINK):
        self.asked = []

        def get(host, found, url, until):
            self.asked.append((url, found))
            return pages[url]

        def look_up(host, port, **options):
            if host not in addresses:
                raise socket.gaierror
            return [(0, 0, 0, "", (a, port)) for a in addresses[host]]

        with (
            mock.patch.object(links, "_get", get),
            mock.patch("socket.getaddrinfo", look_up),
        ):
            return links.fetch(url)

    def test_goes_to_the_address_that_was_checked(self):
        body = self.fetch({LINK: (None, b"ok")}, {"calendar.example.com": ["8.8.8.8"]})
        self.assertEqual(body, b"ok")
        self.assertEqual(self.asked, [(LINK, ["8.8.8.8"])])

    def test_never_asks_an_address_that_is_not_public(self):
        for addresses in (["127.0.0.1"], ["8.8.8.8", "10.0.0.1"], ["::1"], []):
            with self.assertRaisesMessage(Problem, links.STOPPED):
                self.fetch({}, {"calendar.example.com": addresses})
            self.assertEqual(self.asked, [])

    def test_an_unknown_name(self):
        with self.assertRaisesMessage(Problem, links.STOPPED):
            self.fetch({}, {})

    def test_redirects_are_checked_too(self):
        addresses = {
            "calendar.example.com": ["8.8.8.8"],
            "new.example.com": ["1.1.1.1"],
            "inside.example.com": ["10.0.0.1"],
        }
        new = "https://new.example.com/a.ics"
        body = self.fetch({LINK: (new, None), new: ("/b.ics", None),
                           "https://new.example.com/b.ics": (None, b"ok")}, addresses)  # fmt: skip
        self.assertEqual(body, b"ok")
        for target in (
            "http://new.example.com/a.ics",
            "https://127.0.0.1/a.ics",
            "https://inside.example.com/a.ics",
            "https://new.example.com:22/",
            "file:///etc/passwd",
        ):
            with self.subTest(target), self.assertRaises(Problem):
                self.fetch({LINK: (target, None)}, addresses)
            self.assertEqual(len(self.asked), 1)

    def test_redirects_do_not_go_on_forever(self):
        with self.assertRaisesMessage(Problem, links.STOPPED):
            self.fetch({LINK: (LINK, None)}, {"calendar.example.com": ["8.8.8.8"]})
        self.assertEqual(len(self.asked), 6)


class ConnectionTests(SimpleTestCase):
    """The real connection, with a server on this computer in place of the calendar's."""

    host = "calendar.example.com"

    @classmethod
    def setUpClass(cls):
        super().setUpClass()
        folder = tempfile.TemporaryDirectory()
        cls.addClassCleanup(folder.cleanup)
        cls.certificate = Path(folder.name) / "certificate.pem"
        key = ec.generate_private_key(ec.SECP256R1())
        name = x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, cls.host)])
        now = datetime.now(UTC)
        certificate = (
            x509.CertificateBuilder()
            .subject_name(name)
            .issuer_name(name)
            .public_key(key.public_key())
            .serial_number(1)
            .not_valid_before(now - DAY)
            .not_valid_after(now + DAY)
            .add_extension(x509.SubjectAlternativeName([x509.DNSName(cls.host)]), False)
            .add_extension(x509.BasicConstraints(ca=True, path_length=0), True)
            .sign(key, hashes.SHA256())
        )
        pem = serialization.Encoding.PEM
        cls.certificate.write_bytes(
            certificate.public_bytes(pem)
            + key.private_bytes(
                pem, serialization.PrivateFormat.PKCS8, serialization.NoEncryption()
            )
        )

    def setUp(self):
        self.server = socket.create_server(("127.0.0.1", 0))
        self.addCleanup(self.server.close)
        self.looked_up = []
        real = socket.getaddrinfo

        def look_up(host, port, *args, **options):
            self.looked_up.append(host)
            return real("127.0.0.1", port, *args, **options)

        for patcher in (
            mock.patch("socket.getaddrinfo", look_up),
            mock.patch.object(links, "PORT", self.server.getsockname()[1]),
            mock.patch.object(links, "is_public", lambda address: address == "127.0.0.1"),
            mock.patch("certifi.where", return_value=str(self.certificate)),
        ):
            patcher.start()
            self.addCleanup(patcher.stop)

    def fetch(self, *parts, host=None, pause=0):
        """What it gets when the server sends these parts."""
        context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        context.load_cert_chain(self.certificate)
        self.request = b""

        def serve():
            plain, _ = self.server.accept()
            try:
                with context.wrap_socket(plain, server_side=True) as connection:
                    while b"\r\n\r\n" not in self.request:
                        self.request += connection.recv(4096)
                    for part in parts:
                        connection.sendall(part)
                        clock.sleep(pause)
            except OSError:
                pass  # The other side hung up, which some tests are about.

        thread = threading.Thread(target=serve, daemon=True)
        thread.start()
        try:
            return links.fetch(f"https://{host or self.host}/secret/basic.ics?a=1")
        finally:
            thread.join(5)

    def test_a_calendar(self):
        head = b"HTTP/1.1 200 OK\r\nContent-Length: 8\r\n\r\n"
        self.assertEqual(self.fetch(head, b"BEGI", b"N:VC"), b"BEGIN:VC")
        self.assertTrue(self.request.startswith(b"GET /secret/basic.ics?a=1 HTTP/1.1\r\n"))
        self.assertIn(b"Host: calendar.example.com\r\n", self.request)
        # The name is looked up once. After that only the address is used.
        self.assertEqual(self.looked_up, [self.host, "127.0.0.1"])

    def test_a_certificate_for_another_name(self):
        with self.assertRaisesMessage(Problem, links.NO_ANSWER):
            self.fetch(b"HTTP/1.1 200 OK\r\n\r\nsecret", host="other.example.com")
        self.assertEqual(self.request, b"")

    def test_a_server_that_drips(self):
        head = b"HTTP/1.1 200 OK\r\nContent-Length: 1000\r\n\r\n"
        for parts in ([head, *[b"x"] * 40], [b"HTTP/1.1 200 OK\r\n", *[b"A: b\r\n"] * 40]):
            started = clock.monotonic()
            with mock.patch.object(links, "FETCH_SECONDS", 1):
                with self.assertRaisesMessage(Problem, links.NO_ANSWER):
                    self.fetch(*parts, pause=0.1)
            self.assertLess(clock.monotonic() - started, 4)

    def test_an_answer_that_is_cut_off(self):
        with self.assertRaisesMessage(Problem, links.NO_ANSWER):
            self.fetch(b"HTTP/1.1 200 OK\r\nContent-Length: 100\r\n\r\nBEGIN")

    def test_too_large(self):
        head = b"HTTP/1.1 200 OK\r\n\r\n"
        with mock.patch.object(links, "MAX_BYTES", 100_000):
            with self.assertRaisesMessage(Problem, links.TOO_LARGE):
                self.fetch(head, b"x" * 100_001)
            # Small on the way, large when unpacked.
            head = b"HTTP/1.1 200 OK\r\nContent-Encoding: gzip\r\n\r\n"
            with self.assertRaisesMessage(Problem, links.TOO_LARGE):
                self.fetch(head, gzip.compress(b"x" * 50_000_000))

    def test_other_answers(self):
        for status, sentence in (
            (b"404 Not Found", links.STOPPED),
            (b"403 Forbidden", links.STOPPED),
            (b"500 Error", links.NO_ANSWER),
            (b"204 No Content", links.NO_ANSWER),
        ):
            with self.subTest(status), self.assertRaisesMessage(Problem, sentence):
                self.fetch(b"HTTP/1.1 " + status + b"\r\nContent-Length: 0\r\n\r\n")
        with self.assertRaisesMessage(Problem, links.NO_ANSWER):
            self.fetch(b"rubbish\r\n\r\n")


@fast_passwords
@oauth_clients
class WatchTests(AccountTestCase):
    def setUp(self):
        super().setUp()
        self.google = FakeGoogle(self)
        connect(self.provider.user)
        self.add_calendar()
        self.google.requests.clear()
        self.seconds = 0.0
        self.read_at = {}

    def round(self, after=60):
        self.seconds += after
        with mock.patch(
            "calendars.management.commands.sync_calendars.clock.monotonic",
            return_value=self.seconds,
        ):
            sync_round(self.read_at)
        asked, self.google.requests[:] = list(self.google.requests), []
        return asked

    def reads(self, asked):
        return [r for r in asked if re.fullmatch(r"GET .*/events", r)]

    def test_reads_every_five_minutes_and_writes_every_minute(self):
        self.assertEqual(len(self.reads(self.round())), 1)
        self.assertEqual(self.round(), [])
        visit = self.visit()
        self.assertEqual([r.split()[0] for r in self.round()], ["POST"])
        visit.starts_at += DAY
        visit.ends_at += DAY
        visit.save()
        self.assertEqual([r.split()[0] for r in self.round()], ["GET", "PATCH"])
        Appointment.objects.update(status=Status.CANCELLED)
        self.assertEqual([r.split()[0] for r in self.round()], ["DELETE"])
        self.assertEqual(len(self.reads(self.round())), 1)

    def test_one_with_a_problem_is_not_asked_every_minute(self):
        self.round()
        self.visit()
        self.google.broken = {"POST": answer(500)}
        self.assertEqual(len(self.round()), 1)
        self.assertTrue(Calendar.objects.get().problem)
        self.assertEqual(self.round(), [])
        self.google.broken = {}
        self.round(after=300)
        self.assertEqual(Calendar.objects.get().problem, "")
        self.assertEqual(len(self.google.visits()), 1)

    def test_once(self):
        self.visit()
        call_command("sync_calendars")
        self.assertEqual(len(self.google.visits()), 1)

    def test_watch_survives_errors_until_it_is_stopped(self):
        command = "calendars.management.commands.sync_calendars"
        naps = [None, None, KeyboardInterrupt]
        with (
            mock.patch(f"{command}.clock.sleep", side_effect=naps) as sleep,
            mock.patch(f"{command}.sync_round", side_effect=[OSError, None, None]) as work,
            mock.patch(f"{command}.refresh_due", side_effect=[None, OSError, None]) as refresh,
            self.assertLogs(command, "ERROR") as logs,
        ):
            call_command("sync_calendars", watch=True)
        self.assertEqual((work.call_count, refresh.call_count), (3, 3))
        self.assertEqual(sleep.call_count, 3)
        self.assertEqual(len(logs.output), 2)


@fast_passwords
class FeedTests(CalendarTestCase):
    def setUp(self):
        super().setUp()
        self.path = self.client.get(URL).json()["feed_path"]

    def feed(self, path=None):
        # What a calendar app sends: no account, and a type the API does not have.
        return APIClient().get(path or self.path, HTTP_ACCEPT="text/calendar")

    def events(self):
        response = self.feed()
        self.assertEqual(response.status_code, 200)
        return icalendar.Calendar.from_ical(response.content).walk("VEVENT")

    def test_the_visits(self):
        add_medical_file(self.ann)
        visit = self.visit(reason="Chest pain", patient_phone="+256700000000")
        self.visit(MONDAY - 29 * DAY, status=Status.COMPLETED)
        self.visit(MONDAY - 31 * DAY)
        self.visit(NOON + DAY, status=Status.REQUESTED)
        self.visit(NOON + 2 * DAY, status=Status.CANCELLED)
        other = make_doctor("two@example.com")
        add_appointment(make_service(other), self.ann, NOON + 3 * DAY, status=Status.CONFIRMED)

        response = self.feed()
        self.assertEqual(response["Content-Type"], "text/calendar; charset=utf-8")
        self.assertEqual(response["Cache-Control"], "private, no-store")
        _, event = self.events()
        self.assertEqual(event["UID"], f"{visit.pk}@docme")
        self.assertEqual(event["SUMMARY"], "Ann Example (in person)")
        self.assertEqual((event["DTSTART"].dt, event["DTEND"].dt), (NOON, NOON + HOUR / 2))
        self.assertIn("LAST-MODIFIED", event)
        for secret in [*MEDICAL_FILE_SECRETS, "Chest pain", "+256700000000", "Visit "]:
            self.assertNotIn(secret, response.content.decode())

    def test_an_address_cannot_add_lines(self):
        self.visit(visit_mode="home_visit", address="Plot 5\r\nEND:VEVENT\r\nX: y")
        [event] = self.events()
        self.assertIn("Plot 5", event["LOCATION"])

    def test_a_visit_that_moved_keeps_its_id(self):
        visit = self.visit()
        [before] = self.events()
        visit.starts_at, visit.ends_at = NOON + DAY, NOON + DAY + HOUR
        visit.save()
        with freeze(MONDAY + HOUR):
            [after] = self.events()
        self.assertEqual(before["UID"], after["UID"])
        self.assertEqual(after["DTSTART"].dt, NOON + DAY)
        self.assertGreater(after["LAST-MODIFIED"].dt, before["LAST-MODIFIED"].dt)

    def test_reading_it_back_is_not_busy(self):
        self.visit()
        self.serve(self.feed().content)
        self.assertEqual(self.add_link().status_code, 201)
        self.assertEqual(self.busy(), [])

    def test_an_unknown_address(self):
        self.assertEqual(self.feed("/api/calendar-feed/unknown.ics").status_code, 404)
        self.assertEqual(APIClient().post(self.path).status_code, 405)

    def test_reset(self):
        self.assertEqual(self.client.get(URL).json()["feed_path"], self.path)
        body = self.client.post(f"{URL}feed/reset/").json()
        self.assertEqual(body["results"], [])
        self.assertNotEqual(body["feed_path"], self.path)
        self.assertEqual(self.feed().status_code, 404)
        self.assertEqual(self.feed(body["feed_path"]).status_code, 200)
        self.assertGreaterEqual(len(VisitFeed.objects.get().token), 43)


@fast_passwords
@oauth_clients
class AccessTests(CalendarTestCase):
    def setUp(self):
        super().setUp()
        Outside(self)
        self.calendar = self.provider.calendars.create(
            kind="google", connection=connect(self.provider.user), external_id=MAIN, name="Mine"
        )
        self.calendar.busy_times.create(starts_at=NOON, ends_at=NOON + HOUR)
        self.requests = [
            ("get", URL, None),
            ("post", URL, {"service": "google_calendar", "external_id": MAIN}),
            ("post", URL, {"url": LINK}),
            ("patch", f"{URL}{self.calendar.pk}/", {"adds_visits": True}),
            ("delete", f"{URL}{self.calendar.pk}/", None),
            ("get", f"{URL}choices/?service=google_calendar", None),
            ("post", f"{URL}sync/", None),
            ("post", f"{URL}feed/reset/", None),
            ("get", f"{URL}busy/", None),
        ]

    def test_only_doctors(self):
        for client, status in ((client_for(self.ann), 403), (APIClient(), 401)):
            for method, url, body in self.requests:
                self.assertEqual(getattr(client, method)(url, body).status_code, status, url)

    def test_without_a_profile(self):
        client = client_for(make_user("new@example.com", role="provider"))
        for method, url, body in self.requests:
            self.assertEqual(getattr(client, method)(url, body).status_code, 409, url)

    def test_another_doctor(self):
        client = client_for(make_doctor("two@example.com").user)
        self.assertEqual(client.get(URL).json()["results"], [])
        self.assertEqual(client.post(f"{URL}sync/").json()["results"], [])
        self.assertEqual(client.get(f"{URL}busy/").json()["results"], [])
        own = f"{URL}{self.calendar.pk}/"
        self.assertEqual(client.patch(own, {"adds_visits": True}).status_code, 404)
        self.assertEqual(client.delete(own).status_code, 404)
        # Not with the account of the first doctor either.
        self.assertEqual(client.get(f"{URL}choices/?service=google_calendar").status_code, 409)
        body = {"service": "google_calendar", "external_id": MAIN}
        self.assertEqual(client.post(URL, body).status_code, 409)
        self.calendar.refresh_from_db()
        self.assertFalse(self.calendar.adds_visits)
        path = client.get(URL).json()["feed_path"]
        self.assertNotEqual(path, self.client.get(URL).json()["feed_path"])

    def test_busy_times(self):
        second = self.provider.calendars.create(kind="link", name="Second")
        second.busy_times.create(starts_at=NOON + HOUR / 2, ends_at=NOON + 2 * HOUR)
        second.busy_times.create(starts_at=NOON + DAY, ends_at=NOON + DAY + HOUR)
        rows = self.client.get(f"{URL}busy/").json()["results"]
        first = {"starts_at": iso(NOON), "ends_at": iso(NOON + 2 * HOUR)}
        self.assertEqual(rows[0], first)
        self.assertEqual(len(rows), 2)
        query = {"from": iso(NOON), "to": iso(NOON + DAY)}
        rows = self.client.get(f"{URL}busy/", query).json()["results"]
        self.assertEqual(rows, [first])
        self.assertEqual(self.client.get(f"{URL}busy/", {"from": "x"}).status_code, 400)
