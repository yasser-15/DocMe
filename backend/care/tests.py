import threading
from datetime import UTC, datetime, time, timedelta
from io import StringIO
from unittest import mock

from django.contrib.auth.models import Permission
from django.core.exceptions import ValidationError
from django.core.management import CommandError, call_command
from django.db import IntegrityError, connection, transaction
from django.test import TestCase, TransactionTestCase, override_settings
from django.utils import timezone
from rest_framework.test import APIClient

from accounts.models import User
from docme.testing import (
    MEDICAL_FILE_SECRETS,
    MONDAY,
    CleanCacheMixin,
    add_appointment,
    add_google_clinic,
    add_medical_file,
    client_for,
    fast_passwords,
    freeze,
    iso,
    make_doctor,
    make_provider,
    make_service,
    make_user,
)

from .management.commands.seed_demo import DEMO_DOCTOR_EMAIL, DEMO_EMAIL, DEMO_PASSWORD
from .models import Appointment, OpeningTime, Provider, Review, Service, Specialty, VisitMode

Status = Appointment.Status
NOON = datetime(2027, 1, 4, 9, 0, tzinfo=UTC)  # Monday 12:00 in Kampala
WEEK = timedelta(days=7)


class FrozenTestCase(TestCase):
    """The clock stands at Monday 4 January 2027, 09:00 in Kampala."""

    def setUp(self):
        self.set_clock(MONDAY)
        self.ann = make_user()
        self.client = client_for(self.ann)

    def set_clock(self, moment):
        patcher = freeze(moment)
        patcher.start()
        self.addCleanup(patcher.stop)

    def slots(self, service, client=None, **query):
        response = (client or self.client).get(
            f"/api/providers/{service.provider_id}/slots/", {"service": service.pk, **query}
        )
        self.assertEqual(response.status_code, 200, response.content)
        return response.json()["results"]

    def book(self, service, starts_at, client=None, **fields):
        if isinstance(starts_at, datetime):
            starts_at = iso(starts_at)
        return (client or self.client).post(
            "/api/appointments/",
            {
                "service_id": service.pk,
                "starts_at": starts_at,
                "reason": "Headache",
                "phone": "+256 700 000 000",
                **fields,
            },
        )


@fast_passwords
class SpecialtyTests(FrozenTestCase):
    def test_listed_by_name(self):
        neurology = Specialty.objects.create(slug="neurology", name="Neurology")
        Specialty.objects.create(slug="dental", name="Dental")
        body = self.client.get("/api/specialties/").json()
        self.assertEqual([row["name"] for row in body["results"]], ["Dental", "Neurology"])
        self.assertEqual(
            body["results"][1], {"id": str(neurology.pk), "slug": "neurology", "name": "Neurology"}
        )


@fast_passwords
class ProviderListTests(FrozenTestCase):
    def names(self, **query):
        response = self.client.get("/api/providers/", query)
        self.assertEqual(response.status_code, 200, response.content)
        return [row["full_name"] for row in response.json()["results"]]

    def test_shape(self):
        provider = make_provider(
            bio="Bio",
            years_experience=3,
            languages=["English"],
            is_verified=True,
            city="Kampala",
            region="Central",
            latitude=0.33,
            longitude=32.57,
            phone="+256 414 000000",
            address="1 Hill Road",
        )
        photo = provider.photos.create(jpeg=b"x")
        openings = [(3, time(9)), (1, time(9)), (1, time(10))]
        dear = make_service(provider, openings, name="Dear", price="120", currency="EUR")
        cheap = make_service(provider, [], name="Cheap", price="60", visit_mode="video")
        make_service(provider, name="Hidden", price="1", is_published=False)
        for stars in (5, 5, 4):
            provider.reviews.create(stars=stars)

        body = self.client.get("/api/providers/").json()
        self.assertEqual(
            body,
            {
                "results": [
                    {
                        "id": str(provider.pk),
                        "full_name": "Dr. One",
                        "specialty_name": "Cardiology",
                        "specialty_slug": "cardiology",
                        "clinic": "Test Clinic",
                        "bio": "Bio",
                        "years_experience": 3,
                        "languages": ["English"],
                        "is_verified": True,
                        "phone": "+256 414 000000",
                        "address": "1 Hill Road",
                        "city": "Kampala",
                        "region": "Central",
                        "latitude": 0.33,
                        "longitude": 32.57,
                        "photos": [
                            {
                                "id": str(photo.pk),
                                "path": f"/api/photos/{photo.pk}/",
                                "source": "upload",
                            }
                        ],
                        "average_rating": 4.7,
                        "review_count": 3,
                        "google_rating": None,
                        "google_review_count": 0,
                        "from_price": "60.00",
                        "currency": "USD",
                        "services": [
                            {
                                "id": str(cheap.pk),
                                "provider_id": str(provider.pk),
                                "name": "Cheap",
                                "description": "",
                                "price": "60.00",
                                "currency": "USD",
                                "duration_min": 30,
                                "visit_mode": "video",
                                "weekdays": [],
                            },
                            {
                                "id": str(dear.pk),
                                "provider_id": str(provider.pk),
                                "name": "Dear",
                                "description": "",
                                "price": "120.00",
                                "currency": "EUR",
                                "duration_min": 30,
                                "visit_mode": "in_person",
                                "weekdays": [1, 3],
                            },
                        ],
                    }
                ]
            },
        )

    def test_best_rated_first_then_name_with_unrated_last(self):
        for name, stars in (("Zed", [5]), ("Bea", [4]), ("Abe", [4]), ("Ada", [])):
            provider = make_provider(name)
            make_service(provider)
            for star in stars:
                provider.reviews.create(stars=star)
        self.assertEqual(self.names(), ["Zed", "Abe", "Bea", "Ada"])
        unrated = self.client.get("/api/providers/").json()["results"][-1]
        self.assertIsNone(unrated["average_rating"])
        self.assertEqual(unrated["review_count"], 0)
        self.assertIsNone(unrated["latitude"])

    def test_left_out_without_a_published_service(self):
        make_provider("None")
        make_service(make_provider("Draft"), is_published=False)
        self.assertEqual(self.names(), [])

    def test_left_out_until_listed(self):
        provider = make_provider(is_listed=False)
        service = make_service(provider)
        provider.reviews.create(stars=5, review="Text")
        self.assertEqual(self.names(), [])
        for url in ("reviews/", f"slots/?service={service.pk}"):
            response = self.client.get(f"/api/providers/{provider.pk}/{url}")
            self.assertEqual(response.status_code, 404)
        self.assertEqual(self.book(service, NOON).status_code, 404)
        Provider.objects.update(is_listed=True)
        self.assertEqual(self.names(), ["Dr. One"])
        self.assertEqual(self.book(service, NOON).status_code, 201)

    def test_google_reviews_never_count_in_the_rating_or_the_order(self):
        google_star = make_provider("Google star")
        ours = make_provider("Ours")
        for provider in (google_star, ours):
            make_service(provider)
        ours.reviews.create(stars=4)
        google_star.reviews.create(stars=3)
        for number in range(3):
            google_star.reviews.create(stars=5, source="google", external_id=f"g{number}")
        add_google_clinic(google_star, review_count=40, average_rating=4.9)

        for public, google in ((False, (None, 0)), (True, (4.9, 40))):
            with self.subTest(public=public), override_settings(GOOGLE_REVIEWS_PUBLIC=public):
                first, second = self.client.get("/api/providers/").json()["results"]
                self.assertEqual(first["full_name"], "Ours")
                self.assertEqual((first["google_rating"], first["google_review_count"]), (None, 0))
                self.assertEqual((second["average_rating"], second["review_count"]), (3.0, 1))
                self.assertEqual((second["google_rating"], second["google_review_count"]), google)

    def test_search_and_category(self):
        make_service(make_provider("Dr. Osei", clinic="Hill Clinic"))
        make_service(make_provider("Dr. Menon", "Dermatology", clinic="Skin Centre"))
        self.assertEqual(self.names(q="oSEi"), ["Dr. Osei"])
        self.assertEqual(self.names(q="dermat"), ["Dr. Menon"])
        self.assertEqual(self.names(q="hill"), ["Dr. Osei"])
        self.assertEqual(self.names(q="100%"), [])
        self.assertEqual(self.names(q=""), ["Dr. Menon", "Dr. Osei"])
        self.assertEqual(self.names(category="dermatology"), ["Dr. Menon"])
        self.assertEqual(self.names(category="dermatology", q="osei"), [])
        self.assertEqual(self.names(category="unknown"), [])

    def test_bad_query_is_a_400(self):
        for query in ({"q": "a\x00"}, {"q": "x" * 101}, {"category": "\x00"}):
            with self.subTest(query=query):
                self.assertEqual(self.client.get("/api/providers/", query).status_code, 400)

    def test_at_most_50_and_the_same_number_of_queries_for_any_length(self):
        make_service(make_provider("First"))
        # Two for the token, then providers, photos, services and opening times.
        with self.assertNumQueries(6):
            self.assertEqual(len(self.names()), 1)
        for number in range(50):
            provider = make_provider(f"Dr. {number:02}")
            make_service(provider)
            make_service(provider)
            provider.reviews.create(stars=3)
            provider.photos.create(jpeg=b"x")
            add_google_clinic(provider)
        with override_settings(GOOGLE_REVIEWS_PUBLIC=True), self.assertNumQueries(6):
            self.assertEqual(len(self.names()), 50)


@fast_passwords
class ReviewListTests(FrozenTestCase):
    def test_newest_20_with_text_and_nothing_about_the_patient(self):
        provider = make_provider()
        service = make_service(provider)
        appointment = add_appointment(service, self.ann, NOON - WEEK, status=Status.COMPLETED)
        for number in range(22):
            provider.reviews.create(
                stars=5, review=f"Text {number}", created_at=MONDAY - timedelta(days=30 - number)
            )
        provider.reviews.create(stars=1, review="", created_at=MONDAY)
        newest = provider.reviews.create(
            stars=4, review="Newest", appointment=appointment, created_at=MONDAY
        )
        make_provider("Other").reviews.create(stars=1, review="Other")

        rows = self.client.get(f"/api/providers/{provider.pk}/reviews/").json()["results"]
        self.assertEqual(len(rows), 20)
        self.assertEqual(
            rows[0],
            {
                "id": str(newest.pk),
                "provider_id": str(provider.pk),
                "stars": 4,
                "review": "Newest",
                "author_name": "",
                "source": "docme",
                "created_at": iso(MONDAY),
            },
        )
        self.assertEqual(rows[1]["review"], "Text 21")

    def test_google_reviews_only_when_they_are_public(self):
        provider = make_provider()
        provider.reviews.create(stars=5, review="Ours", author_name="Ann Example")
        provider.reviews.create(
            stars=2, review="Theirs", source="google", author_name="G. User", external_id="g1"
        )
        for public, expected in (
            (False, {("Ours", "", "docme")}),
            (True, {("Ours", "", "docme"), ("Theirs", "G. User", "google")}),
        ):
            with self.subTest(public=public), override_settings(GOOGLE_REVIEWS_PUBLIC=public):
                rows = self.client.get(f"/api/providers/{provider.pk}/reviews/").json()["results"]
                self.assertEqual(
                    {(row["review"], row["author_name"], row["source"]) for row in rows}, expected
                )

    def test_unknown_provider_is_a_404(self):
        response = self.client.get(f"/api/providers/{self.ann.pk}/reviews/")
        self.assertEqual(response.status_code, 404)


@fast_passwords
class SlotTests(FrozenTestCase):
    def test_soonest_first_in_utc_without_past_times(self):
        # 09:00 is this very moment, so it has already started.
        openings = [(2, time(8, 30)), (1, time(12)), (1, time(9)), (1, time(8))]
        service = make_service(make_provider(), openings)
        self.assertEqual(
            self.slots(service, days=7),
            [
                "2027-01-04T09:00:00Z",
                "2027-01-05T05:30:00Z",
                "2027-01-11T05:00:00Z",
                "2027-01-11T06:00:00Z",
            ],
        )

    def test_days_defaults_to_28_and_stops_at_60(self):
        service = make_service(make_provider())
        self.assertEqual(len(self.slots(service)), 4)
        self.assertEqual(len(self.slots(service, days=1)), 1)
        self.assertEqual(len(self.slots(service, days=60)), 9)

    def test_bad_query_is_a_400(self):
        service = make_service(make_provider())
        url = f"/api/providers/{service.provider_id}/slots/"
        for query, field in (
            ({}, "service"),
            ({"service": "nope"}, "service"),
            ({"service": service.pk, "days": 0}, "days"),
            ({"service": service.pk, "days": 61}, "days"),
            ({"service": service.pk, "days": "x"}, "days"),
        ):
            with self.subTest(query=query):
                response = self.client.get(url, query)
                self.assertEqual(response.status_code, 400)
                self.assertEqual(list(response.json()), [field])

    def test_unknown_unpublished_or_foreign_service_is_a_404(self):
        provider = make_provider()
        for service_id in (
            provider.pk,
            make_service(provider, is_published=False).pk,
            make_service(make_provider("Dr. Two")).pk,
        ):
            response = self.client.get(
                f"/api/providers/{provider.pk}/slots/", {"service": service_id}
            )
            self.assertEqual(response.status_code, 404)

    def test_leaves_out_times_that_overlap_the_provider(self):
        openings = [(1, time(11, 30)), (1, time(11, 45)), (1, time(12, 15)), (1, time(12, 30))]
        provider = make_provider()
        service = make_service(provider, openings)
        # 12:00 to 12:30, through another service of the same provider.
        taken = add_appointment(make_service(provider), make_user("bob@example.com"), NOON)
        free = ["2027-01-04T08:30:00Z", "2027-01-04T09:30:00Z"]
        self.assertEqual(self.slots(service, days=1), free)
        for status, count in (
            (Status.CONFIRMED, 2),
            (Status.CANCELLED, 4),
            (Status.COMPLETED, 4),
            (Status.NO_SHOW, 4),
        ):
            with self.subTest(status=status):
                Appointment.objects.filter(pk=taken.pk).update(status=status)
                self.assertEqual(len(self.slots(service, days=1)), count)

    def test_leaves_out_times_that_overlap_the_caller_only(self):
        service = make_service(make_provider(), [(1, time(12, 15)), (1, time(13))])
        add_appointment(make_service(make_provider("Dr. Two")), self.ann, NOON)
        self.assertEqual(self.slots(service, days=1), ["2027-01-04T10:00:00Z"])
        bob = client_for(make_user("bob@example.com"))
        self.assertEqual(len(self.slots(service, bob, days=1)), 2)

    def test_weekday_is_the_providers_local_weekday(self):
        # Monday 09:00 in Auckland is still Sunday in UTC.
        service = make_service(make_provider(timezone="Pacific/Auckland"), [(1, time(9))])
        self.assertEqual(self.slots(service, days=7), ["2027-01-10T20:00:00Z"])

    def test_clock_changes(self):
        # New York clocks skip 02:00-03:00 on Sunday 14 March 2027.
        self.set_clock(datetime(2027, 3, 7, 12, 0, tzinfo=UTC))
        provider = make_provider(timezone="America/New_York")
        service = make_service(provider, [(7, time(2, 30)), (6, time(9)), (7, time(9))])
        token_client = client_for(self.ann)
        self.assertEqual(
            self.slots(service, token_client, days=14),
            [
                "2027-03-07T14:00:00Z",  # 09:00, UTC-5
                "2027-03-13T14:00:00Z",
                "2027-03-14T13:00:00Z",  # 09:00, UTC-4; 02:30 does not exist
                "2027-03-20T13:00:00Z",
                "2027-03-21T06:30:00Z",
            ],
        )
        response = self.book(service, "2027-03-14T07:30:00Z", token_client)
        self.assertEqual(response.status_code, 409)

    def test_a_local_time_that_happens_twice_is_offered_once(self):
        # New York repeats 01:00-02:00 on Sunday 7 November 2027.
        self.set_clock(datetime(2027, 11, 6, 12, 0, tzinfo=UTC))
        service = make_service(make_provider(timezone="America/New_York"), [(7, time(1, 30))])
        self.assertEqual(
            self.slots(service, client_for(self.ann), days=2), ["2027-11-07T05:30:00Z"]
        )


@fast_passwords
class BookingTests(FrozenTestCase):
    def setUp(self):
        super().setUp()
        self.provider = make_provider()
        self.service = make_service(self.provider)
        self.bob = make_user("bob@example.com", full_name="Bob")
        self.bob_client = client_for(self.bob)

    def test_books_a_requested_appointment(self):
        response = self.book(self.service, NOON, reason="Headache", address="Ignored")
        self.assertEqual(response.status_code, 201)
        body = response.json()
        appointment = Appointment.objects.get()
        self.assertEqual(
            body,
            {
                "id": str(appointment.pk),
                "patient_id": str(self.ann.pk),
                "provider_id": str(self.provider.pk),
                "service_id": str(self.service.pk),
                "status": "requested",
                "visit_mode": "in_person",
                "reason": "Headache",
                "address": "",
                "provider_name": "Dr. One",
                "specialty_name": "Cardiology",
                "clinic": "Test Clinic",
                "service_name": "Visit",
                "starts_at": "2027-01-04T09:00:00Z",
                "ends_at": "2027-01-04T09:30:00Z",
                "price": "60.00",
                "currency": "USD",
                "created_at": iso(appointment.created_at),
                "cancelled_by": "",
                "clinic_note": "",
            },
        )

    def test_the_clinic_gets_a_phone_number(self):
        for mode in (VisitMode.IN_PERSON, VisitMode.VIDEO):
            Service.objects.update(visit_mode=mode)
            for phone in ("", None, "  ", "12345", "call me", "+256 700 000 000 ext 12", "1" * 33):
                with self.subTest(mode=mode, phone=phone):
                    response = self.book(self.service, NOON, phone=phone)
                    self.assertEqual(response.status_code, 400)
                    self.assertEqual(
                        response.json(), {"phone": ["Enter a phone number the clinic can call."]}
                    )
        response = self.client.post(
            "/api/appointments/",
            {"service_id": self.service.pk, "starts_at": iso(NOON), "reason": "Headache"},
        )
        self.assertEqual((response.status_code, list(response.json())), (400, ["phone"]))
        self.ann.refresh_from_db()
        self.assertEqual(self.ann.phone, "")

        response = self.book(self.service, NOON, phone=" (0700) 123-456.7 ")
        self.assertEqual(response.status_code, 201)
        self.ann.refresh_from_db()
        self.assertEqual(Appointment.objects.get().patient_phone, "(0700) 123-456.7")
        self.assertEqual(self.ann.phone, "(0700) 123-456.7")

    def test_a_home_visit_takes_no_phone_number(self):
        User.objects.filter(pk=self.ann.pk).update(phone="+256 700 111 111")
        home = make_service(self.provider, visit_mode=VisitMode.HOME_VISIT)
        for weeks, phone in enumerate(("+256 700 222 222", "", None, "nonsense")):
            with self.subTest(phone=phone):
                response = self.book(
                    home, NOON + weeks * WEEK, address="12 Hill Road", phone=phone
                )
                self.assertEqual(response.status_code, 201)
        self.assertEqual(set(Appointment.objects.values_list("patient_phone", flat=True)), {""})
        self.ann.refresh_from_db()
        self.assertEqual(self.ann.phone, "+256 700 111 111")

    def test_a_refused_booking_changes_no_phone_number(self):
        self.assertEqual(self.book(self.service, NOON + timedelta(minutes=1)).status_code, 409)
        self.ann.refresh_from_db()
        self.assertEqual(self.ann.phone, "")

    def test_a_doctor_can_book_as_a_patient(self):
        doctor = make_doctor("other@example.com")
        response = self.book(self.service, NOON, client_for(doctor.user))
        self.assertEqual(response.status_code, 201)

    def test_every_offered_time_can_be_booked(self):
        starts = self.slots(self.service, days=60)
        self.assertEqual(len(starts), 9)
        for start in starts:
            self.assertEqual(self.book(self.service, start).status_code, 201)
        self.assertEqual(self.slots(self.service, days=60), [])

    def test_same_moment_in_another_zone_is_accepted(self):
        response = self.book(self.service, "2027-01-04T12:00:00+03:00")
        self.assertEqual(response.status_code, 201)
        self.assertEqual(response.json()["starts_at"], "2027-01-04T09:00:00Z")

    def test_later_changes_to_the_service_do_not_change_the_appointment(self):
        self.book(self.service, NOON)
        Service.objects.update(price="999", duration_min=5, visit_mode="video", currency="EUR")
        row = self.client.get("/api/appointments/").json()["results"][0]
        self.assertEqual(
            (row["price"], row["currency"], row["visit_mode"], row["ends_at"]),
            ("60.00", "USD", "in_person", "2027-01-04T09:30:00Z"),
        )

    def test_times_that_are_not_offered_are_a_409(self):
        for start in (
            NOON + timedelta(minutes=1),
            NOON + timedelta(days=1),
            NOON - WEEK,
            NOON + 9 * WEEK,  # 63 days ahead
        ):
            with self.subTest(start=start):
                response = self.book(self.service, start)
                self.assertEqual(response.status_code, 409)
                self.assertIn("no longer available", response.json()["detail"])

    def test_a_time_taken_between_listing_and_booking_is_a_409(self):
        start = self.slots(self.service, days=1)[0]
        self.assertEqual(self.book(self.service, start, self.bob_client).status_code, 201)
        self.assertEqual(self.book(self.service, start).status_code, 409)
        self.assertEqual(Appointment.objects.count(), 1)

    def test_a_time_that_has_started_since_listing_is_a_409(self):
        start = self.slots(self.service, days=1)[0]
        self.set_clock(NOON)
        self.assertEqual(self.book(self.service, start).status_code, 409)

    def test_partial_overlap_with_the_provider_is_a_409(self):
        other = make_service(self.provider, [(1, time(12, 15))], duration_min=60)
        self.assertEqual(self.book(self.service, NOON, self.bob_client).status_code, 201)
        response = self.book(other, NOON + timedelta(minutes=15))
        self.assertEqual(response.status_code, 409)

    def test_partial_overlap_with_the_patient_is_a_409(self):
        other = make_service(make_provider("Dr. Two"), [(1, time(12, 15))])
        self.assertEqual(self.book(self.service, NOON).status_code, 201)
        overlap = NOON + timedelta(minutes=15)
        self.assertEqual(self.book(other, overlap).status_code, 409)
        self.assertEqual(self.book(other, overlap, self.bob_client).status_code, 201)

    def test_back_to_back_is_allowed(self):
        next_one = make_service(self.provider, [(1, time(12, 30))])
        self.assertEqual(self.book(self.service, NOON).status_code, 201)
        self.assertEqual(self.book(next_one, NOON + timedelta(minutes=30)).status_code, 201)

    def test_home_visit_needs_an_address(self):
        home = make_service(self.provider, visit_mode=VisitMode.HOME_VISIT)
        for fields in ({}, {"address": ""}, {"address": "  "}):
            response = self.book(home, NOON, **fields)
            self.assertEqual(response.status_code, 400)
            self.assertEqual(list(response.json()), ["address"])
        response = self.book(home, NOON, address="12 Hill Road")
        self.assertEqual(response.status_code, 201)
        self.assertEqual(response.json()["address"], "12 Hill Road")

    def test_bad_input_is_a_400(self):
        good = {
            "service_id": str(self.service.pk),
            "starts_at": iso(NOON),
            "reason": "Headache",
            "phone": "+256 700 000 000",
        }
        for field, value in (
            ("starts_at", "2027-01-04T09:00:00"),
            ("starts_at", "2027-01-04"),
            ("starts_at", "soon"),
            ("starts_at", None),
            ("starts_at", 1799053200),
            ("starts_at", ["x"]),
            ("starts_at", "0001-01-01T00:00:00+14:00"),
            ("service_id", "nope"),
            ("service_id", {"a": 1}),
            ("reason", None),
            ("reason", ["Headache"]),
            ("reason", "x" * 1001),
            ("reason", "a\x00"),
            ("address", "x" * 501),
            ("phone", "a\x00"),
            ("phone", ["+256 700 000 000"]),
        ):
            with self.subTest(field=field, value=value):
                response = self.client.post("/api/appointments/", {**good, field: value})
                self.assertEqual(response.status_code, 400)
                self.assertEqual(list(response.json()), [field])
        self.assertEqual(self.client.post("/api/appointments/", []).status_code, 400)
        self.assertEqual(
            set(self.client.post("/api/appointments/", {}).json()),
            {"service_id", "starts_at", "reason"},
        )

    def test_the_problem_has_to_be_given(self):
        for reason in ("", "  \n"):
            response = self.book(self.service, NOON, reason=reason)
            self.assertEqual(response.status_code, 400)
            self.assertEqual(response.json(), {"reason": ["Say what the problem is."]})
        response = self.client.post(
            "/api/appointments/", {"service_id": str(self.service.pk), "starts_at": iso(NOON)}
        )
        self.assertEqual(
            (response.status_code, response.json()), (400, {"reason": ["Say what the problem is."]})
        )
        self.assertEqual(Appointment.objects.count(), 0)
        reason = "Chest pain\nHow long: a few days\n" + "x" * 960
        self.assertEqual(self.book(self.service, NOON, reason=reason).json()["reason"], reason)

    def test_unknown_or_unpublished_service_is_a_404(self):
        hidden = make_service(self.provider, is_published=False)
        for service_id in (hidden.pk, self.ann.pk):
            response = self.client.post(
                "/api/appointments/",
                {"service_id": service_id, "starts_at": iso(NOON), "reason": "Headache"},
            )
            self.assertEqual(response.status_code, 404)

    def test_patient_status_and_price_cannot_be_chosen(self):
        response = self.book(
            self.service, NOON, patient_id=str(self.bob.pk), status="confirmed", price="0"
        )
        body = response.json()
        self.assertEqual(
            (body["patient_id"], body["status"], body["price"]),
            (str(self.ann.pk), "requested", "60.00"),
        )

    def test_the_database_constraint_becomes_a_409(self):
        add_appointment(self.service, self.bob, NOON)
        with mock.patch("care.booking.open_starts", return_value=[NOON]):
            self.assertEqual(self.book(self.service, NOON).status_code, 409)
        self.assertEqual(Appointment.objects.count(), 1)


@fast_passwords
class AppointmentListAndCancelTests(FrozenTestCase):
    def setUp(self):
        super().setUp()
        self.service = make_service(make_provider())
        self.bob = make_user("bob@example.com", full_name="Bob")
        self.bob_client = client_for(self.bob)

    def ids(self, client=None, **query):
        response = (client or self.client).get("/api/appointments/", query)
        self.assertEqual(response.status_code, 200)
        return [row["id"] for row in response.json()["results"]]

    def cancel(self, appointment, client=None):
        return (client or self.client).post(f"/api/appointments/{appointment.pk}/cancel/")

    def test_lists_and_upcoming(self):
        past = add_appointment(self.service, self.ann, NOON - WEEK, status=Status.COMPLETED)
        missed = add_appointment(self.service, self.ann, NOON - 2 * WEEK)
        running = add_appointment(self.service, self.ann, MONDAY - timedelta(minutes=10))
        soon = add_appointment(self.service, self.ann, NOON, status=Status.CONFIRMED)
        cancelled = add_appointment(self.service, self.ann, NOON + WEEK, status=Status.CANCELLED)
        later = add_appointment(self.service, self.ann, NOON + 2 * WEEK)
        theirs = add_appointment(self.service, self.bob, NOON + 3 * WEEK)

        newest_first = [later, cancelled, soon, running, past, missed]
        self.assertEqual(self.ids(), [str(row.pk) for row in newest_first])
        upcoming = [str(row.pk) for row in (running, soon, later)]
        self.assertEqual(self.ids(upcoming="true"), upcoming)
        self.assertEqual(len(self.ids(upcoming="false")), 6)
        self.assertEqual(self.ids(self.bob_client), [str(theirs.pk)])
        response = self.client.get("/api/appointments/", {"upcoming": "maybe"})
        self.assertEqual(response.status_code, 400)

    def test_a_doctor_who_is_no_longer_listed_stays_with_the_appointment(self):
        appointment = add_appointment(self.service, self.ann, NOON, clinic_note="Come early")
        Provider.objects.update(is_listed=False)
        [row] = self.client.get("/api/appointments/?upcoming=true").json()["results"]
        self.assertEqual((row["provider_name"], row["clinic_note"]), ("Dr. One", "Come early"))
        self.assertEqual(self.cancel(appointment).status_code, 200)

    def test_list_uses_the_same_number_of_queries_for_any_length(self):
        for number in range(3):
            add_appointment(self.service, self.ann, NOON + number * WEEK)
        with self.assertNumQueries(3):
            self.assertEqual(len(self.ids()), 3)

    def test_cancelling_frees_the_time(self):
        appointment_id = self.book(self.service, NOON).json()["id"]
        appointment = Appointment.objects.get(pk=appointment_id)
        self.assertEqual(self.book(self.service, NOON, self.bob_client).status_code, 409)
        response = self.cancel(appointment)
        self.assertEqual(response.status_code, 200)
        self.assertEqual((response.json()["id"], response.json()["status"]), (appointment_id, "cancelled"))
        self.assertEqual(response.json()["cancelled_by"], "patient")
        self.assertIn(iso(NOON), self.slots(self.service, self.bob_client))
        self.assertEqual(self.book(self.service, NOON, self.bob_client).status_code, 201)

    def test_confirmed_can_be_cancelled_but_finished_cannot(self):
        appointment = add_appointment(self.service, self.ann, NOON)
        for status, expected in (
            (Status.CONFIRMED, 200),
            (Status.CANCELLED, 409),
            (Status.COMPLETED, 409),
            (Status.NO_SHOW, 409),
        ):
            with self.subTest(status=status):
                Appointment.objects.filter(pk=appointment.pk).update(status=status)
                response = self.cancel(appointment)
                self.assertEqual(response.status_code, expected)
                if status == Status.CANCELLED:
                    self.assertEqual(
                        response.json(), {"detail": "This appointment is already cancelled."}
                    )

    def test_started_appointment_cannot_be_cancelled(self):
        appointment = add_appointment(self.service, self.ann, MONDAY)
        self.assertEqual(self.cancel(appointment).status_code, 409)
        appointment.refresh_from_db()
        self.assertEqual(appointment.status, Status.REQUESTED)

    def test_someone_elses_appointment_looks_missing(self):
        appointment = add_appointment(self.service, self.ann, NOON)
        theirs = self.cancel(appointment, self.bob_client)
        missing = self.client.post(f"/api/appointments/{self.ann.pk}/cancel/")
        self.assertEqual((theirs.status_code, missing.status_code), (404, 404))
        self.assertEqual(theirs.json(), missing.json())
        appointment.refresh_from_db()
        self.assertEqual(appointment.status, Status.REQUESTED)


@fast_passwords
class SimultaneousBookingTests(CleanCacheMixin, TransactionTestCase):
    """Real threads with their own database connections."""

    def race(self, *requests):
        barrier = threading.Barrier(len(requests), timeout=30)
        answers = []

        def send(client, service, starts_at):
            try:
                barrier.wait()
                response = client.post(
                    "/api/appointments/",
                    {
                        "service_id": service.pk,
                        "starts_at": iso(starts_at),
                        "reason": "Headache",
                        "phone": "+256 700 000 000",
                    },
                )
                answers.append(response.status_code)
            except Exception as error:
                answers.append(repr(error))
            finally:
                connection.close()

        threads = [threading.Thread(target=send, args=request) for request in requests]
        for thread in threads:
            thread.start()
        for thread in threads:
            thread.join(timeout=60)
        return sorted(answers, key=str)

    def setUp(self):
        super().setUp()
        tomorrow = (timezone.now() + timedelta(days=1)).date()
        self.start = datetime.combine(tomorrow, time(12), tzinfo=UTC)
        self.openings = [(tomorrow.isoweekday(), time(12)), (tomorrow.isoweekday(), time(12, 15))]

    def provider_service(self, name):
        return make_service(make_provider(name, timezone="UTC"), self.openings)

    def test_two_patients_one_slot(self):
        ann, bob = client_for(make_user()), client_for(make_user("bob@example.com"))
        for round_number in range(5):
            service = self.provider_service(f"Dr. {round_number}")
            Appointment.objects.all().delete()
            answers = self.race((ann, service, self.start), (bob, service, self.start))
            self.assertEqual(answers, [201, 409])
            self.assertEqual(Appointment.objects.count(), 1)

    def test_two_patients_overlapping_slots(self):
        ann, bob = client_for(make_user()), client_for(make_user("bob@example.com"))
        for round_number in range(5):
            service = self.provider_service(f"Dr. {round_number}")
            Appointment.objects.all().delete()
            quarter_past = self.start + timedelta(minutes=15)
            answers = self.race((ann, service, self.start), (bob, service, quarter_past))
            self.assertEqual(answers, [201, 409])

    def test_one_patient_two_providers(self):
        user = make_user()
        phone, tablet = client_for(user), client_for(user)
        for round_number in range(5):
            first = self.provider_service(f"Dr. A{round_number}")
            second = self.provider_service(f"Dr. B{round_number}")
            Appointment.objects.all().delete()
            answers = self.race((phone, first, self.start), (tablet, second, self.start))
            self.assertEqual(answers, [201, 409])


@fast_passwords
class ModelRuleTests(TestCase):
    def setUp(self):
        self.service = make_service(make_provider())
        self.user = make_user()

    def refuses(self, create, **fields):
        with self.assertRaises(IntegrityError), transaction.atomic():
            create(**fields)

    def test_database_constraints(self):
        def appointment(**fields):
            add_appointment(self.service, self.user, NOON, **fields)

        self.refuses(appointment, ends_at=NOON)
        self.refuses(appointment, status="maybe")
        self.refuses(appointment, price=-1)
        self.refuses(self.service.provider.reviews.create, stars=0)
        self.refuses(self.service.provider.reviews.create, stars=6)
        self.refuses(OpeningTime.objects.create, service=self.service, weekday=1, start_time=time(12))
        self.refuses(OpeningTime.objects.create, service=self.service, weekday=8, start_time=time(12))
        self.refuses(OpeningTime.objects.create, service=self.service, weekday=0, start_time=time(12))
        appointment()
        self.refuses(appointment, status="confirmed")
        appointment(status="cancelled")

    def test_provider_fields_are_validated(self):
        for field, value in (
            ("timezone", "Kampala"),
            ("timezone", "../etc"),
            ("languages", "English"),
            ("languages", [1]),
            ("latitude", 91),
        ):
            with self.subTest(field=field, value=value):
                provider = self.service.provider
                provider.refresh_from_db()
                setattr(provider, field, value)
                with self.assertRaises(ValidationError) as caught:
                    provider.full_clean()
                self.assertEqual(list(caught.exception.message_dict), [field])


@fast_passwords
class AdminTests(TestCase):
    def setUp(self):
        self.service = make_service(make_provider())
        self.patient = make_user()
        self.staff = make_user("staff@example.com", is_staff=True)
        self.staff.user_permissions.set(
            Permission.objects.filter(content_type__app_label="care").exclude(
                codename="delete_appointment"
            )
        )
        self.client.force_login(self.staff)

    def act(self, action, *appointments):
        response = self.client.post(
            "/admin/care/appointment/",
            {"action": action, "_selected_action": [str(a.pk) for a in appointments]},
        )
        self.assertEqual(response.status_code, 302)
        for appointment in appointments:
            appointment.refresh_from_db()
        return [appointment.status for appointment in appointments]

    def test_actions_only_make_allowed_changes(self):
        now = timezone.now()
        future = add_appointment(self.service, self.patient, now + WEEK)
        past = add_appointment(self.service, self.patient, now - WEEK)
        cancelled = add_appointment(self.service, self.patient, now, status=Status.CANCELLED)
        three = (future, past, cancelled)
        self.assertEqual(self.act("confirm", *three), ["confirmed", "confirmed", "cancelled"])
        self.assertEqual(self.act("complete", *three), ["confirmed", "completed", "cancelled"])
        self.assertEqual(self.act("mark_no_show", *three), ["confirmed", "completed", "cancelled"])
        self.assertEqual(self.act("cancel", *three), ["cancelled", "completed", "cancelled"])
        # `cancelled` was not changed by the clinic, so it says nothing about who did it.
        self.assertEqual([row.cancelled_by for row in three], ["clinic", "", ""])

    def test_view_permission_alone_cannot_confirm(self):
        appointment = add_appointment(self.service, self.patient, timezone.now() + WEEK)
        self.staff.user_permissions.set(Permission.objects.filter(codename="view_appointment"))
        self.client.post(
            "/admin/care/appointment/",
            {"action": "confirm", "_selected_action": [str(appointment.pk)]},
        )
        appointment.refresh_from_db()
        self.assertEqual(appointment.status, "requested")

    def test_pages_open(self):
        appointment = add_appointment(
            self.service, self.patient, NOON, patient_phone="+256 700 123 456"
        )
        self.service.provider.reviews.create(stars=5)
        for url in (
            "appointment/",
            "appointment/?status__exact=requested",
            f"appointment/{appointment.pk}/change/",
            "provider/",
            f"provider/{self.service.provider_id}/change/",
            "service/",
            f"service/{self.service.pk}/change/",
            "specialty/",
            "review/",
        ):
            with self.subTest(url=url):
                self.assertEqual(self.client.get(f"/admin/care/{url}").status_code, 200)
        self.assertContains(self.client.get("/admin/care/appointment/"), "Mon 04 Jan 2027, 12:00")
        self.assertContains(self.client.get("/admin/care/appointment/"), "+256 700 123 456")
        self.assertEqual(self.client.get("/admin/care/appointment/add/").status_code, 403)

    def test_the_clinic_sees_the_problem_and_nothing_from_the_medical_file(self):
        appointment = add_appointment(self.service, self.patient, NOON, reason="Chest pain")
        add_medical_file(self.patient)
        page = f"/admin/care/appointment/{appointment.pk}/change/"
        self.assertContains(self.client.get(page), "Chest pain")
        for url in (page, "/admin/care/appointment/"):
            for secret in MEDICAL_FILE_SECRETS:
                self.assertNotContains(self.client.get(url), secret)

    def test_weekly_times_are_edited_with_the_service(self):
        opening = self.service.opening_times.get()
        response = self.client.post(
            f"/admin/care/service/{self.service.pk}/change/",
            {
                "provider": self.service.provider_id,
                "name": "Visit",
                "price": "60.00",
                "currency": "USD",
                "duration_min": "30",
                "visit_mode": "in_person",
                "is_published": "on",
                "opening_times-TOTAL_FORMS": "2",
                "opening_times-INITIAL_FORMS": "1",
                "opening_times-0-id": opening.pk,
                "opening_times-0-service": self.service.pk,
                "opening_times-0-weekday": "2",
                "opening_times-0-start_time": "12:00",
                "opening_times-1-service": self.service.pk,
                "opening_times-1-weekday": "5",
                "opening_times-1-start_time": "08:15",
            },
        )
        self.assertEqual(response.status_code, 302)
        self.assertEqual(
            list(self.service.opening_times.values_list("weekday", "start_time")),
            [(2, time(12)), (5, time(8, 15))],
        )


class SeedDemoTests(CleanCacheMixin, TestCase):
    def test_refuses_without_debug(self):
        with self.assertRaises(CommandError):
            call_command("seed_demo", stdout=StringIO())
        self.assertEqual(Provider.objects.count(), 0)

    @override_settings(DEBUG=True)
    def test_running_twice_changes_nothing(self):
        def counts():
            models = (Specialty, Provider, Service, OpeningTime, Review, User, Appointment)
            return [model.objects.count() for model in models]

        call_command("seed_demo", stdout=StringIO())
        first = counts()
        # 25 + 12 + 6 for Osei, 12 + 12 for Menon, 12 + 2 for Fischer. A patient and a doctor.
        self.assertEqual(first, [6, 3, 7, 81, 7, 2, 1])
        call_command("seed_demo", stdout=StringIO())
        self.assertEqual(counts(), first)
        self.assertFalse(User.objects.filter(is_staff=True).exists())
        for provider in Provider.objects.all():
            provider.full_clean()

        login = self.client.post(
            "/api/auth/login/", {"email": DEMO_EMAIL, "password": DEMO_PASSWORD},
            content_type="application/json",
        )
        client = APIClient()
        client.credentials(HTTP_AUTHORIZATION=f"Bearer {login.json()['token']}")
        [upcoming] = client.get("/api/appointments/?upcoming=true").json()["results"]
        self.assertEqual(
            (upcoming["status"], upcoming["provider_name"]), ("confirmed", "Dr. Amara Osei")
        )
        providers = client.get("/api/providers/").json()["results"]
        self.assertEqual(
            {row["full_name"]: row["from_price"] for row in providers},
            {"Dr. Amara Osei": "90.00", "Dr. Ravi Menon": "60.00", "Dr. Lena Fischer": "150.00"},
        )

    @override_settings(DEBUG=True)
    def test_the_demo_doctor_manages_the_first_one(self):
        out = StringIO()
        call_command("seed_demo", stdout=out)
        for text in (DEMO_EMAIL, DEMO_DOCTOR_EMAIL, DEMO_PASSWORD):
            self.assertIn(text, out.getvalue())
        doctor = User.objects.get(email=DEMO_DOCTOR_EMAIL)
        self.assertTrue(doctor.check_password(DEMO_PASSWORD))
        client = client_for(doctor)
        profile = client.get("/api/provider/").json()["profile"]
        self.assertEqual(profile["full_name"], "Dr. Amara Osei")
        [visit] = client.get("/api/provider/appointments/").json()["results"]
        self.assertEqual(visit["patient_phone"], "+256 000 000 201")
