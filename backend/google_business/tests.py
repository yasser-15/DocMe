import json
from datetime import UTC, datetime, timedelta
from io import BytesIO
from unittest import mock

import requests
from django.db import IntegrityError
from django.test import TestCase
from PIL import Image
from rest_framework.test import APIClient

from care.models import ProviderPhoto, Review
from care.photos import to_jpeg
from connections.crypto import encrypt
from connections.models import Connection
from docme.testing import (
    CleanCacheMixin,
    add_appointment,
    client_for,
    fast_passwords,
    freeze,
    iso,
    make_doctor,
    make_service,
    make_user,
)
from google_business import google, importing
from google_business.listing import listing
from google_business.models import GoogleClinic

NOW = datetime(2027, 1, 4, 6, 0, tzinfo=UTC)
DAY = timedelta(days=1)
TOKEN = "test-token"
PLACE = "accounts/1/locations/2"
OTHER = "accounts/1/locations/3"
URL = "/api/provider/google-business/"


def answer(body=None, status=200, content=b""):
    response = requests.Response()
    response.status_code = status
    response.raw = BytesIO(content if body is None else json.dumps(body).encode())
    return response


def picture(color="red", kind="PNG"):
    data = BytesIO()
    Image.new("RGB", (40, 30), color).save(data, kind)
    return data.getvalue()


def review(key, stars="FIVE", comment="Kind and quick.", name="Bob", **fields):
    return {
        "reviewId": key,
        "reviewer": {"displayName": name},
        "starRating": stars,
        "comment": comment,
        "createTime": "2026-10-01T10:15:30.123456789Z",
        "updateTime": "2026-10-02T10:15:30Z",
        **fields,
    }


def photo(key, **fields):
    return {
        "name": f"{PLACE}/media/{key}",
        "mediaFormat": "PHOTO",
        "locationAssociation": {"category": "INTERIOR"},
        "googleUrl": f"https://lh3.googleusercontent.com/{key}",
        **fields,
    }


class FakeGoogle:
    """Answers instead of Google. Anything it does not know is a failed test."""

    def __init__(self):
        self.asked = []
        self.broken = None
        self.accounts = {"accounts/1": ["locations/2", "locations/3"]}
        self.places = {
            "locations/2": {
                "title": "Heart Clinic",
                "phoneNumbers": {"primaryPhone": "+256 700 000 001"},
                "storefrontAddress": {
                    "addressLines": ["1 Test Street", "Floor 2"],
                    "locality": "Kampala",
                    "administrativeArea": "Central",
                },
                "latlng": {"latitude": 0.31, "longitude": 32.58},
            },
            "locations/3": {"title": "Second Clinic"},
        }
        self.reviews = {"locations/2": [review(f"r{n}") for n in range(6)]}
        self.photos = {}
        self.files = {}
        self.pages = {}

    def get(self, url, params=None, headers=None, **options):
        self.asked.append(url)
        assert options["timeout"] and options["allow_redirects"] is False
        host, _, path = url.removeprefix("https://").partition("/")
        if host.endswith("googleusercontent.com"):
            assert "Authorization" not in (headers or {})
            found = self.files.get(path, picture())
            if isinstance(found, Exception):
                raise found
            return answer(content=found)
        assert headers == {"Authorization": f"Bearer {TOKEN}"}
        if self.broken:
            if isinstance(self.broken, Exception):
                raise self.broken
            return answer(self.broken[1], self.broken[0])
        version, _, name = path.partition("/")
        page = int(params.get("pageToken", 0))
        if host == "mybusinessaccountmanagement.googleapis.com" and name == "accounts":
            return self.page("accounts", [{"name": a} for a in self.accounts], page)
        if host == "mybusinessbusinessinformation.googleapis.com":
            assert params["readMask"]
            if name.endswith("/locations"):
                rows = self.accounts[name.removesuffix("/locations")]
                return self.page("locations", [{"name": r, **self.places[r]} for r in rows], page)
            if name in self.places:
                return answer(self.places[name])
            return answer({"error": {"code": 404}}, 404)
        if host == "mybusiness.googleapis.com":
            place = "locations/" + name.split("/")[3]
            if name.endswith("/reviews"):
                rows = self.reviews.get(place, [])
                return answer(
                    {"reviews": rows, "totalReviewCount": len(rows), "averageRating": 4.8}
                    if rows
                    else {}
                )
            if name.endswith("/media"):
                return answer({"mediaItems": self.photos.get(place, [])})
        raise AssertionError(f"Not expected: {url}")

    def page(self, key, rows, page):
        """One row a page, so that code which reads only the first page fails."""
        more = {"nextPageToken": str(page + 1)} if page + 1 < len(rows) else {}
        return answer({key: rows[page : page + 1], **more})


def refused(status, **detail):
    return status, {"error": {"code": status, "details": [detail]}}


@fast_passwords
class GoogleTestCase(CleanCacheMixin, TestCase):
    def setUp(self):
        super().setUp()
        self.google = FakeGoogle()
        for name, fake in (
            ("requests.get", self.google.get),
            ("requests.post", mock.Mock(side_effect=AssertionError("Not expected."))),
        ):
            patch = mock.patch(name, fake)
            patch.start()
            self.addCleanup(patch.stop)
        self.at(NOW)
        self.doctor = make_doctor(is_listed=False, clinic="Old name", phone="+256 1")
        self.connection = self.connect(self.doctor)
        self.client = client_for(self.doctor.user)

    def at(self, moment):
        clock = freeze(moment)
        clock.start()
        self.addCleanup(clock.stop)

    def connect(self, doctor):
        return Connection.objects.create(
            user=doctor.user,
            service="google_business",
            account="clinic@example.com",
            access_token=encrypt(TOKEN),
            expires_at=NOW + timedelta(days=365),
        )

    def bring(self, location=PLACE, details=False, status=200):
        response = self.client.post(
            URL + "import/", {"location": location, "details": details}
        )
        self.assertEqual(response.status_code, status, response.data)
        self.doctor.refresh_from_db()
        return response.data

    def from_google(self):
        return self.doctor.reviews.filter(source="google")


class LocationTests(GoogleTestCase):
    def test_every_page_of_every_account_and_no_clinic_twice(self):
        self.google.accounts["accounts/9"] = ["locations/3", "locations/4"]
        self.google.places["locations/4"] = {"title": "Third Clinic"}

        response = self.client.get(URL + "locations/")

        self.assertEqual(
            response.data["results"],
            [
                {"id": PLACE, "name": "Heart Clinic", "detail": "1 Test Street, Floor 2, Kampala"},
                {"id": OTHER, "name": "Second Clinic", "detail": ""},
                {"id": "accounts/9/locations/4", "name": "Third Clinic", "detail": ""},
            ],
        )

    def test_without_a_connection_or_a_profile(self):
        self.connection.delete()
        response = self.client.get(URL + "locations/")
        self.assertEqual(response.status_code, 409)
        self.assertEqual(response.data["detail"], "Connect Google Business first.")
        self.bring(status=409)

        new = client_for(make_user("new@example.com", role="provider"))
        for path in ("", "locations/"):
            self.assertEqual(new.get(URL + path).status_code, 409)
        self.assertEqual(new.post(URL + "import/", {"location": PLACE}).status_code, 409)
        self.assertEqual(self.google.asked, [])


class ImportTests(GoogleTestCase):
    def test_nothing_was_chosen_yet(self):
        self.assertEqual(self.client.get(URL).data, {"clinic": None})
        self.assertEqual(
            listing(self.doctor), {"is_listed": False, "google_reviews": 0, "reviews_needed": 6}
        )
        self.assertEqual(
            listing(None), {"is_listed": False, "google_reviews": 0, "reviews_needed": 6}
        )

    def test_reviews_as_google_has_them(self):
        self.google.reviews["locations/2"] = [
            review("a", "TWO", "Long wait.\nGood care.", "Bob"),
            review("b", "FIVE", name="Hidden", reviewer={"isAnonymous": True}),
            {k: v for k, v in review("c", "ONE").items() if k != "comment"},
            review("d", "STAR_RATING_UNSPECIFIED"),
        ]

        data = self.bring()

        self.assertEqual(
            data,
            {
                "clinic": {
                    "id": PLACE,
                    "name": "Heart Clinic",
                    "review_count": 4,
                    "average_rating": 4.8,
                    "imported_at": iso(NOW),
                    "problem": "",
                }
            },
        )
        self.assertEqual(self.client.get(URL).data, data)
        rows = {r.external_id: r for r in self.from_google()}
        self.assertEqual(set(rows), {"a", "b", "c"})
        self.assertEqual((rows["a"].stars, rows["a"].author_name), (2, "Bob"))
        self.assertEqual(rows["a"].review, "Long wait.\nGood care.")
        self.assertEqual(rows["a"].created_at, datetime(2026, 10, 1, 10, 15, 30, 123456, UTC))
        self.assertEqual(rows["b"].author_name, "A Google user")
        self.assertEqual((rows["c"].stars, rows["c"].review), (1, ""))

    def test_only_what_the_reviewer_wrote(self):
        for comment, original in (
            ("Très bien.\n\n(Translated by Google)\nVery good.", "Très bien."),
            ("(Translated by Google) Very good.\n\n(Original)\nTrès bien.", "Très bien."),
            ("They said (Original) things.", "They said (Original) things."),
            ("Bad\x00 byte", "Bad byte"),
        ):
            self.assertEqual(importing.original_text(comment), original)

    def test_again_changes_and_deletes_but_leaves_docme_reviews(self):
        service = make_service(self.doctor)
        visit = add_appointment(service, make_user(), NOW - DAY, status="completed")
        own = Review.objects.create(provider=self.doctor, appointment=visit, stars=1, review="Mine")
        self.google.reviews["locations/2"] = [review("a"), review("b")]
        self.bring()
        kept = self.from_google().get(external_id="a")

        self.google.reviews["locations/2"] = [review("a", "ONE", "Changed."), review("c")]
        self.bring()

        self.assertEqual(set(self.from_google().values_list("external_id", flat=True)), {"a", "c"})
        kept.refresh_from_db()
        self.assertEqual((kept.stars, kept.review), (1, "Changed."))
        own.refresh_from_db()
        self.assertEqual((own.stars, own.review, own.source), (1, "Mine", "docme"))

    def test_another_clinic_replaces_the_first(self):
        self.google.photos["locations/2"] = [photo("p1")]
        self.bring(details=True)
        upload = self.doctor.photos.create(jpeg=b"x")

        self.google.reviews["locations/3"] = [review("z")]
        data = self.bring(OTHER)

        self.assertEqual(data["clinic"]["name"], "Second Clinic")
        self.assertEqual([r.external_id for r in self.from_google()], ["z"])
        self.assertEqual(list(self.doctor.photos.all()), [upload])

    def test_details_only_when_asked_and_never_the_doctors_name(self):
        self.google.photos["locations/2"] = [photo("p1")]
        self.bring()
        self.assertEqual((self.doctor.clinic, self.doctor.phone), ("Old name", "+256 1"))
        self.assertEqual(self.doctor.photos.count(), 0)

        self.bring(details=True)
        self.assertEqual(self.doctor.full_name, "Dr. One")
        self.assertEqual(self.doctor.clinic, "Heart Clinic")
        self.assertEqual(self.doctor.address, "1 Test Street, Floor 2")
        self.assertEqual((self.doctor.city, self.doctor.region), ("Kampala", "Central"))
        self.assertEqual(self.doctor.phone, "+256 700 000 001")
        self.assertEqual((self.doctor.latitude, self.doctor.longitude), (0.31, 32.58))
        self.assertEqual(self.doctor.photos.count(), 1)

    def test_what_google_does_not_have_stays(self):
        self.doctor.address, self.doctor.latitude, self.doctor.longitude = "My street", 1, 2
        self.doctor.save()
        self.bring(OTHER, details=True)
        self.assertEqual(self.doctor.clinic, "Second Clinic")
        self.assertEqual((self.doctor.address, self.doctor.phone), ("My street", "+256 1"))
        self.assertEqual((self.doctor.latitude, self.doctor.longitude), (1, 2))

    def test_a_clinic_of_someone_else(self):
        # It exists at Google, but not in this doctor's account.
        self.google.places["locations/8"] = {"title": "Not theirs"}
        self.google.reviews["locations/8"] = [review("x")]
        for location in ("accounts/5/locations/8", "accounts/1/locations/8", "../2", "x" * 201):
            self.bring(location, status=400)
        self.assertFalse(GoogleClinic.objects.exists())
        self.assertFalse(Review.objects.exists())

    def test_disconnected_while_google_answered(self):
        reviews = google.reviews

        def slow(token, location):
            self.connection.delete()
            return reviews(token, location)

        with mock.patch.object(google, "reviews", slow):
            self.bring(status=409)
        self.assertFalse(Review.objects.exists())
        self.assertFalse(GoogleClinic.objects.exists())


class ListingTests(GoogleTestCase):
    def test_from_the_sixth_review_on(self):
        self.google.reviews["locations/2"] = [review(f"r{n}") for n in range(5)]
        self.bring()
        self.assertFalse(self.doctor.is_listed)

        self.google.reviews["locations/2"].append(review("r5"))
        self.bring()
        self.assertEqual(
            listing(self.doctor), {"is_listed": True, "google_reviews": 6, "reviews_needed": 6}
        )

    def test_it_does_not_go_back(self):
        self.bring()
        self.google.reviews["locations/2"] = []
        self.bring()
        self.assertEqual(
            listing(self.doctor), {"is_listed": True, "google_reviews": 0, "reviews_needed": 6}
        )

    def test_a_doctor_taken_off_the_list_stays_off(self):
        self.bring()
        type(self.doctor).objects.update(is_listed=False)
        self.bring()
        self.at(NOW + 2 * DAY)
        importing.refresh_due()
        self.doctor.refresh_from_db()
        self.assertFalse(self.doctor.is_listed)


class PhotoTests(GoogleTestCase):
    def keys(self):
        return list(self.doctor.photos.values_list("external_id", flat=True))

    def test_the_cover_first_and_only_photos_that_may_be_shown(self):
        self.google.photos["locations/2"] = [
            photo("a"),
            photo("film", mediaFormat="VIDEO"),
            photo("guest", attribution={"profileName": "Bob"}),
            photo("cover", locationAssociation={"category": "COVER"}),
        ]
        self.bring(details=True)
        self.assertEqual(self.keys(), ["cover", "a"])
        stored = self.doctor.photos.first()
        self.assertEqual(stored.source, "google")
        self.assertEqual(bytes(stored.jpeg)[:2], b"\xff\xd8")

    def test_no_more_than_eight_and_none_twice(self):
        for _ in range(6):
            self.doctor.photos.create(jpeg=b"x")
        self.google.photos["locations/2"] = [photo(f"p{n}") for n in range(5)]
        self.bring(details=True)
        self.bring(details=True)
        self.assertEqual(self.keys(), [""] * 6 + ["p0", "p1"])

    def test_one_bad_photo_does_not_stop_the_rest(self):
        self.google.photos["locations/2"] = [photo("bad"), photo("down"), photo("good")]
        self.google.files = {"bad": b"not a photo", "down": requests.ConnectionError()}
        self.bring(details=True)
        self.assertEqual(self.keys(), ["good"])

    def test_only_from_google(self):
        for url in (
            "http://lh3.googleusercontent.com/a",
            "https://example.com/a",
            "https://lh3.googleusercontent.com.example.com/a",
            "https://1.2.3.4.bc.googleusercontent.com/a",
            "https://lh3.googleusercontent.com@example.com/a",
            "https://lh3.googleusercontent.com:8443/a",
            "https://127.0.0.1/a",
            "file:///etc/passwd",
        ):
            self.assertIsNone(google.download(url, float("inf")), url)
        self.assertEqual(self.google.asked, [])

    def test_size_and_time_limits(self):
        url = "https://lh3.googleusercontent.com/a"
        self.assertEqual(google.download(url, float("inf")), picture())
        self.assertIsNone(google.download(url, 0))
        with mock.patch.object(google, "MAX_PHOTO_BYTES", 10):
            self.assertIsNone(google.download(url, float("inf")))


class ProblemTests(GoogleTestCase):
    def test_in_plain_words(self):
        for broken, status, words in (
            (refused(403, reason="SERVICE_DISABLED"), 409, "has not given DocMe access"),
            (refused(429, metadata={"quota_limit_value": "0"}), 409, "has not given DocMe access"),
            (
                (403, {"error": {"errors": [{"reason": "accessNotConfigured"}]}}),
                409,
                "has not given DocMe access",
            ),
            (refused(429, metadata={"quota_limit_value": "300"}), 409, "Google is busy"),
            (refused(403), 409, "may not open this clinic"),
            ((500, {}), 502, "did not answer"),
            ((302, {}), 502, "did not answer"),
            (requests.Timeout("secret"), 502, "did not answer"),
        ):
            with self.subTest(words=words, status=status):
                self.google.broken = broken
                response = self.client.get(URL + "locations/")
                self.assertEqual(response.status_code, status)
                self.assertIn(words, response.data["detail"])
                self.bring(status=status)
        self.connection.refresh_from_db()
        self.assertFalse(self.connection.needs_sign_in)

    def test_an_answer_that_is_not_json(self):
        with mock.patch("requests.get", return_value=answer(content=b"<html>")):
            self.assertEqual(self.client.get(URL + "locations/").status_code, 502)

    def test_permission_taken_back_or_not_enough(self):
        for broken in ((401, {}), refused(403, reason="ACCESS_TOKEN_SCOPE_INSUFFICIENT")):
            Connection.objects.update(needs_sign_in=False)
            self.google.broken = broken
            response = self.client.get(URL + "locations/")
            self.assertEqual(response.status_code, 409)
            self.assertIn("Sign in to Google Business again", response.data["detail"])
            self.connection.refresh_from_db()
            self.assertTrue(self.connection.needs_sign_in)


class RefreshTests(GoogleTestCase):
    def setUp(self):
        super().setUp()
        self.google.photos["locations/2"] = [photo("p1"), photo("p2")]
        self.bring(details=True)
        # The default of this field is not frozen.
        self.doctor.photos.update(created_at=NOW)
        self.google.asked.clear()

    def clinic(self):
        return GoogleClinic.objects.get(provider=self.doctor)

    def test_once_a_day(self):
        self.at(NOW + timedelta(hours=23))
        importing.refresh_due()
        self.assertEqual(self.google.asked, [])

        self.google.reviews["locations/2"] = [review("new")]
        self.google.places["locations/2"]["title"] = "New name"
        self.at(NOW + DAY)
        importing.refresh_due()

        self.assertEqual([r.external_id for r in self.from_google()], ["new"])
        self.assertEqual(self.clinic().name, "New name")
        self.assertEqual(self.clinic().imported_at, NOW + DAY)
        # The profile is the doctor's, and may have been changed since.
        self.doctor.refresh_from_db()
        self.assertEqual(self.doctor.clinic, "Heart Clinic")

        self.google.asked.clear()
        importing.refresh_due()
        self.assertEqual(self.google.asked, [])

    def test_photos_follow_google_but_a_deleted_one_stays_away(self):
        self.google.photos["locations/2"] = [photo("p1"), photo("p2"), photo("p3")]
        self.doctor.photos.get(external_id="p1").delete()
        self.at(NOW + DAY)
        importing.refresh_due()
        self.assertEqual([p.external_id for p in self.doctor.photos.all()], ["p2"])

        self.google.photos["locations/2"] = [photo("p1")]
        self.at(NOW + 2 * DAY)
        importing.refresh_due()
        self.assertEqual(self.doctor.photos.count(), 0)

    def test_photos_are_loaded_again_in_time(self):
        self.google.files = {"p1": picture("blue"), "p2": b"broken"}
        self.at(NOW + 20 * DAY)
        importing.refresh_due()
        first, second = self.doctor.photos.all()
        self.assertEqual(bytes(first.jpeg), to_jpeg(picture("blue")))
        self.assertEqual(first.created_at, NOW + 20 * DAY)
        self.assertEqual(second.created_at, NOW)

        self.at(NOW + 29 * DAY)
        importing.refresh_due()
        self.assertEqual([p.external_id for p in self.doctor.photos.all()], ["p1"])

    def test_one_that_fails_does_not_stop_the_others(self):
        second = make_doctor("second@example.com")
        GoogleClinic.objects.create(
            provider=second,
            connection=self.connect(second),
            location=OTHER,
            name="Second Clinic",
            imported_at=NOW,
            checked_at=NOW,
        )
        self.google.reviews["locations/3"] = [review("z")]
        del self.google.places["locations/2"]
        self.at(NOW + DAY)
        importing.refresh_due()
        self.assertIn("not in your Google account", self.clinic().problem)
        self.assertEqual(self.from_google().count(), 6)
        self.assertEqual(second.reviews.count(), 1)

    def test_a_surprise_is_logged_and_noted(self):
        self.google.reviews["locations/2"] = [review("a"), {**review("b"), "comment": 5}]
        self.at(NOW + DAY)
        with self.assertLogs("google_business.importing", "ERROR"):
            importing.refresh_due()
        self.assertEqual(self.clinic().problem, "Something went wrong. DocMe will try again.")
        self.assertEqual(self.from_google().count(), 6)

    def test_a_problem_is_tried_again_after_an_hour_and_goes_away(self):
        for broken, words in (
            (requests.Timeout(), "Google did not answer"),
            (refused(429, metadata={"quota_limit_value": "0"}), "has not given DocMe access"),
            ((401, {}), "Sign in to Google Business again"),
        ):
            GoogleClinic.objects.update(checked_at=NOW, problem="")
            self.google.broken = broken
            self.at(NOW + DAY)
            importing.refresh_due()
            self.assertIn(words, self.client.get(URL).data["clinic"]["problem"])

        self.google.broken = None
        Connection.objects.update(needs_sign_in=False)
        self.at(NOW + DAY + timedelta(minutes=59))
        importing.refresh_due()
        self.assertTrue(self.clinic().problem)
        self.at(NOW + DAY + timedelta(hours=1))
        importing.refresh_due()
        self.assertEqual(self.clinic().problem, "")

    def test_nothing_of_google_is_kept_for_30_days_without_an_answer(self):
        upload = self.doctor.photos.create(jpeg=b"x")
        self.google.broken = requests.ConnectionError()
        self.at(NOW + 28 * DAY)
        importing.refresh_due()
        self.assertEqual(self.from_google().count(), 6)

        self.at(NOW + 29 * DAY)
        importing.refresh_due()
        self.assertEqual(self.from_google().count(), 0)
        self.assertEqual(list(self.doctor.photos.all()), [upload])
        clinic = self.client.get(URL).data["clinic"]
        self.assertEqual(clinic["name"], "Your clinic on Google")
        self.assertEqual((clinic["review_count"], clinic["average_rating"]), (0, None))
        self.assertIn("Google did not answer", clinic["problem"])
        self.doctor.refresh_from_db()
        self.assertTrue(self.doctor.is_listed)

        self.google.broken = None
        self.at(NOW + 30 * DAY)
        importing.refresh_due()
        self.assertEqual(self.from_google().count(), 6)
        self.assertEqual(self.clinic().name, "Heart Clinic")

    def test_disconnected_while_google_answered(self):
        reviews = google.reviews

        def slow(token, location):
            self.client.delete("/api/provider/connections/google_business/")
            return reviews(token, location)

        self.at(NOW + DAY)
        with mock.patch.object(google, "reviews", slow):
            importing.refresh_due()
        self.assertEqual(self.from_google().count(), 0)
        self.assertEqual(self.doctor.photos.count(), 0)


class DisconnectTests(GoogleTestCase):
    def setUp(self):
        super().setUp()
        self.google.photos["locations/2"] = [photo("p1")]
        self.bring(details=True)
        self.upload = self.doctor.photos.create(jpeg=b"x")
        self.own = Review.objects.create(provider=self.doctor, stars=4)

    def assert_only_docme_left(self):
        self.assertEqual(list(self.doctor.reviews.all()), [self.own])
        self.assertEqual(list(self.doctor.photos.all()), [self.upload])
        self.assertFalse(GoogleClinic.objects.exists())
        self.doctor.refresh_from_db()
        self.assertEqual(self.doctor.phone, "+256 700 000 001")
        self.assertTrue(self.doctor.is_listed)

    def test_what_came_from_google_goes(self):
        response = self.client.delete("/api/provider/connections/google_business/")
        self.assertEqual(response.status_code, 204)
        self.assert_only_docme_left()
        self.assertEqual(self.client.get(URL).data, {"clinic": None})

    def test_also_when_the_account_is_deleted(self):
        self.doctor.user.delete()
        self.assert_only_docme_left()


class AccessTests(GoogleTestCase):
    def test_not_for_patients_or_without_signing_in(self):
        self.bring()
        for client, status in ((client_for(make_user()), 403), (APIClient(), 401)):
            for path in ("", "locations/"):
                self.assertEqual(client.get(URL + path).status_code, status)
            response = client.post(URL + "import/", {"location": PLACE})
            self.assertEqual(response.status_code, status)

    def test_a_second_doctor_sees_and_imports_only_their_own(self):
        self.bring()
        second = make_doctor("second@example.com", is_listed=False)
        client = client_for(second.user)
        self.assertEqual(client.get(URL).data, {"clinic": None})
        # The connection of the first doctor is never used for them.
        self.google.asked.clear()
        self.assertEqual(client.get(URL + "locations/").status_code, 409)
        self.assertEqual(client.post(URL + "import/", {"location": PLACE}).status_code, 409)
        self.assertEqual(self.google.asked, [])

        self.connect(second)
        self.google.accounts = {"accounts/7": ["locations/3"]}
        response = client.post(URL + "import/", {"location": PLACE})
        self.assertEqual(response.status_code, 400)
        self.assertEqual(second.reviews.count(), 0)
        self.assertEqual(self.from_google().count(), 6)
        second.refresh_from_db()
        self.assertFalse(second.is_listed)

    def test_one_clinic_for_each_doctor(self):
        self.bring()
        clinic = GoogleClinic.objects.get()
        clinic.pk = None
        with self.assertRaises(IntegrityError):
            clinic.save()
