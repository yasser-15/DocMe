"""The doctors' side of care: /api/provider/."""

import base64
import threading
from datetime import UTC, datetime, time, timedelta
from io import BytesIO

from django.db import connection
from django.test import Client, TestCase, TransactionTestCase, override_settings
from django.utils import timezone
from PIL import Image
from rest_framework.test import APIClient

from accounts.models import User
from calendars.models import Calendar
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
    make_service,
    make_user,
)

from .models import Appointment, OpeningTime, Provider, ProviderPhoto, Service, Specialty
from .photos import MAX_PHOTOS, TooManyPhotos, add_photo, to_jpeg

Status = Appointment.Status
NOON = datetime(2027, 1, 4, 9, 0, tzinfo=UTC)  # Monday 12:00 in Kampala
WEEK = timedelta(days=7)
MINUTE = timedelta(minutes=1)


def picture(size=(40, 20), kind="JPEG", mode="RGB", color="red", **options):
    data = BytesIO()
    Image.new(mode, size, color).save(data, kind, **options)
    return data.getvalue()


def in_base64(data):
    return base64.b64encode(data).decode()


class DoctorTestCase(TestCase):
    """The clock stands at Monday 4 January 2027, 09:00 in Kampala."""

    def setUp(self):
        self.set_clock(MONDAY)
        self.provider = make_doctor()
        self.client = client_for(self.provider.user)
        self.other = make_doctor("other@example.com", full_name="Dr. Two")
        self.ann = make_user()

    def set_clock(self, moment):
        patcher = freeze(moment)
        patcher.start()
        self.addCleanup(patcher.stop)

    def visit(self, starts_at=NOON, service=None, patient=None, **fields):
        return add_appointment(
            service or self.service,
            patient or self.ann,
            starts_at,
            **{"patient_phone": "+256 700 000 000", "reason": "Headache", **fields},
        )

    def answer(self, response, status=200):
        self.assertEqual(response.status_code, status, response.content)
        return response.json()


@fast_passwords
class AccessTests(DoctorTestCase):
    def setUp(self):
        super().setUp()
        self.service = make_service(self.provider)
        self.photo = add_photo(self.provider, picture(), "upload")
        self.booked = self.visit()
        self.before = self.state()
        visit = f"appointments/{self.booked.pk}"
        later = {"starts_at": iso(NOON + timedelta(days=1))}
        # Method, path, body, and whether it names something of this doctor.
        self.endpoints = [
            ("get", "", None, False),
            ("patch", "", {"bio": "Changed"}, False),
            ("post", "photos/", {"image": in_base64(picture())}, False),
            ("delete", f"photos/{self.photo.pk}/", None, True),
            ("post", "photos/order/", {"ids": [str(self.photo.pk)]}, False),
            ("get", "services/", None, False),
            ("post", "services/", {"name": "New"}, False),
            ("patch", f"services/{self.service.pk}/", {"name": "Changed"}, True),
            ("delete", f"services/{self.service.pk}/", None, True),
            ("get", "reviews/", None, False),
            ("get", "appointments/", None, False),
            ("post", f"{visit}/confirm/", None, True),
            ("post", f"{visit}/cancel/", {"note": "Changed"}, True),
            ("post", f"{visit}/reschedule/", later, True),
            ("post", f"{visit}/complete/", None, True),
            ("post", f"{visit}/no-show/", None, True),
            ("get", f"{visit}/open-times/", None, True),
        ]

    def state(self):
        """Everything of this doctor that another account could have changed."""
        own = Provider.objects.filter(pk=self.provider.pk)
        return [
            list(own.values()),
            list(Service.objects.filter(provider=self.provider).values()),
            list(ProviderPhoto.objects.filter(provider=self.provider).values()),
            list(Appointment.objects.filter(provider=self.provider).values()),
        ]

    def send(self, client, method, path, body):
        return getattr(client, method)(f"/api/provider/{path}", body)

    def test_not_for_anonymous_callers_or_patients(self):
        for name, client, status in (
            ("anonymous", APIClient(), 401),
            ("patient", client_for(self.ann), 403),
        ):
            for method, path, body, _ in self.endpoints:
                with self.subTest(name=name, method=method, path=path):
                    self.assertEqual(self.send(client, method, path, body).status_code, status)
        self.assertEqual(self.state(), self.before)

    def test_another_doctor_finds_and_changes_nothing(self):
        client = client_for(self.other.user)
        for method, path, body, names_something in self.endpoints:
            with self.subTest(method=method, path=path):
                response = self.send(client, method, path, body)
                if names_something:
                    self.assertEqual(response.status_code, 404)
                for text in (str(self.booked.pk), "Ann Example", str(self.service.pk)):
                    self.assertNotIn(text, response.content.decode())
        self.assertEqual(self.state(), self.before)
        # The same answer as for something that does not exist.
        missing = self.send(client, "post", f"appointments/{self.ann.pk}/confirm/", None)
        theirs = self.send(client, "post", f"appointments/{self.booked.pk}/confirm/", None)
        self.assertEqual(missing.json(), theirs.json())

    def test_a_doctor_without_a_profile_is_asked_for_it(self):
        client = client_for(make_user("new@example.com", role=User.Role.PROVIDER))
        for method, path, body, _ in self.endpoints:
            if path:
                with self.subTest(method=method, path=path):
                    response = self.send(client, method, path, body)
                    self.assertEqual(
                        self.answer(response, 409), {"detail": "Fill in your profile first."}
                    )

    def test_nothing_from_the_medical_file_in_any_answer(self):
        add_medical_file(self.ann)
        for method, path, body, _ in self.endpoints:
            response = self.send(self.client, method, path, body)
            for secret in [*MEDICAL_FILE_SECRETS, "ann@example.com"]:
                self.assertNotIn(secret, response.content.decode())


@fast_passwords
class ProfileTests(DoctorTestCase):
    def test_from_nothing_to_a_profile(self):
        user = make_user("new@example.com", role=User.Role.PROVIDER)
        client = client_for(user)
        listing = {"is_listed": False, "google_reviews": 0, "reviews_needed": 6}
        self.assertEqual(
            self.answer(client.get("/api/provider/")), {"profile": None, "listing": listing}
        )
        self.assertEqual(
            set(self.answer(client.patch("/api/provider/", {}), 400)),
            {"full_name", "specialty_id", "clinic", "timezone"},
        )
        specialty = Specialty.objects.get()
        body = {
            "full_name": "Dr. New",
            "specialty_id": str(specialty.pk),
            "clinic": "New Clinic",
            "timezone": "Africa/Casablanca",
            "is_verified": True,
            "is_listed": True,
            "user": str(self.ann.pk),
        }
        answer = self.answer(client.patch("/api/provider/", body))
        provider = Provider.objects.get(user=user)
        self.assertEqual(
            answer,
            {
                "profile": {
                    "id": str(provider.pk),
                    "full_name": "Dr. New",
                    "specialty_id": str(specialty.pk),
                    "specialty_name": "Cardiology",
                    "specialty_slug": "cardiology",
                    "clinic": "New Clinic",
                    "bio": "",
                    "years_experience": 0,
                    "languages": [],
                    "phone": "",
                    "address": "",
                    "city": "",
                    "region": "",
                    "latitude": None,
                    "longitude": None,
                    "timezone": "Africa/Casablanca",
                    "is_verified": False,
                    "average_rating": None,
                    "review_count": 0,
                    "google_rating": None,
                    "google_review_count": 0,
                    "photos": [],
                },
                "listing": listing,
            },
        )
        self.assertEqual(self.answer(client.get("/api/provider/")), answer)

    def test_changes_only_what_was_sent(self):
        dental = Specialty.objects.create(slug="dental", name="Dental")
        changes = {
            "specialty_id": str(dental.pk),
            "bio": "Bio",
            "years_experience": 7,
            "languages": ["English", "Luganda"],
            "phone": "+256 (0) 414-000.000",
            "address": "1 Hill Road",
            "latitude": 0.5,
            "longitude": 32.5,
        }
        answer = self.answer(self.client.patch("/api/provider/", changes))
        self.assertEqual({key: answer["profile"][key] for key in changes}, changes)
        self.assertEqual(answer["profile"]["full_name"], "Dr. One")
        self.assertTrue(answer["listing"]["is_listed"])
        self.other.refresh_from_db()
        self.assertEqual(self.other.bio, "")

    def test_cannot_verify_or_list_themselves(self):
        Provider.objects.update(is_listed=False)
        self.answer(self.client.patch("/api/provider/", {"is_verified": True, "is_listed": True}))
        self.provider.refresh_from_db()
        self.assertEqual((self.provider.is_verified, self.provider.is_listed), (False, False))

    def test_the_verified_badge_does_not_follow_a_new_name_or_specialty(self):
        specialty, _ = Specialty.objects.get_or_create(slug="surgery", defaults={"name": "Surgery"})
        same = {"full_name": self.provider.full_name, "specialty_id": str(self.provider.specialty_id)}
        for changes, stays in (
            ({"bio": "New", **same}, True),
            ({"full_name": "Dr. Somebody Else"}, False),
            ({"specialty_id": str(specialty.pk)}, False),
        ):
            with self.subTest(changes=changes):
                Provider.objects.filter(pk=self.provider.pk).update(is_verified=True)
                answer = self.answer(self.client.patch("/api/provider/", changes))
                self.assertEqual(answer["profile"]["is_verified"], stays)

    def test_bad_input_is_a_400(self):
        for field, value in (
            ("full_name", ""),
            ("clinic", None),
            ("specialty_id", str(self.ann.pk)),
            ("specialty_id", "nope"),
            ("timezone", "Kampala"),
            ("languages", "English"),
            ("languages", [""]),
            ("years_experience", -1),
            ("years_experience", 81),
            ("phone", "call us"),
            ("latitude", 91),
            ("latitude", "nan"),
            ("longitude", -181),
            ("bio", "x" * 5001),
            ("address", "a\x00"),
        ):
            with self.subTest(field=field, value=value):
                response = self.client.patch("/api/provider/", {field: value})
                self.assertEqual(list(self.answer(response, 400)), [field])
        self.assertEqual(self.client.patch("/api/provider/", []).status_code, 400)

    def test_ratings_of_google_stay_apart_and_always_show(self):
        self.provider.reviews.create(stars=3)
        self.provider.reviews.create(stars=5, source="google", external_id="g1")
        add_google_clinic(self.provider, review_count=40, average_rating=4.9)
        for public in (False, True):
            with self.subTest(public=public), override_settings(GOOGLE_REVIEWS_PUBLIC=public):
                answer = self.answer(self.client.get("/api/provider/"))
                profile = answer["profile"]
                self.assertEqual((profile["average_rating"], profile["review_count"]), (3.0, 1))
                self.assertEqual(
                    (profile["google_rating"], profile["google_review_count"]), (4.9, 40)
                )
                self.assertEqual(answer["listing"]["google_reviews"], 40)

    def test_reviews_with_their_source(self):
        ours = self.provider.reviews.create(
            stars=4, review="Ours", author_name="Ann Example", created_at=MONDAY
        )
        theirs = self.provider.reviews.create(
            stars=5,
            source="google",
            external_id="g1",
            author_name="G. User",
            created_at=MONDAY + MINUTE,
        )
        self.other.reviews.create(stars=1, review="Other")
        rows = self.answer(self.client.get("/api/provider/reviews/"))["results"]
        common = {"provider_id": str(self.provider.pk)}
        self.assertEqual(
            rows,
            [
                {
                    **common, "id": str(theirs.pk), "stars": 5, "review": "",
                    "author_name": "G. User", "source": "google",
                    "created_at": iso(MONDAY + MINUTE),
                },
                {
                    **common, "id": str(ours.pk), "stars": 4, "review": "Ours",
                    "author_name": "", "source": "docme", "created_at": iso(MONDAY),
                },
            ],
        )


class ToJpegTests(TestCase):
    def open(self, data):
        image = Image.open(BytesIO(data))
        image.load()
        self.assertEqual((image.format, image.mode), ("JPEG", "RGB"))
        return image

    def test_shrinks_to_1600_and_never_enlarges(self):
        self.assertEqual(self.open(to_jpeg(picture((4000, 2000)))).size, (1600, 800))
        self.assertEqual(self.open(to_jpeg(picture((300, 3200), "PNG"))).size, (150, 1600))
        self.assertEqual(self.open(to_jpeg(picture((40, 20), "WEBP"))).size, (40, 20))

    def test_turns_the_photo_and_drops_all_metadata(self):
        exif = Image.Exif()
        exif[0x0112] = 6  # Turned a quarter.
        exif[0x010F] = "SecretCamera"
        exif.get_ifd(0x8825)[1] = "N"  # Where it was taken.
        data = picture((40, 20), exif=exif, comment=b"SecretComment", xmp=b"SecretXmp")
        self.assertIn(b"SecretCamera", data)
        self.assertIn(b"SecretComment", data)
        jpeg = to_jpeg(data)
        image = self.open(jpeg)
        self.assertEqual(image.size, (20, 40))
        self.assertEqual(dict(image.getexif()), {})
        self.assertNotIn(b"Secret", jpeg)
        self.assertNotIn(b"Exif", jpeg)

    def test_transparent_parts_become_white(self):
        for mode, color in (("RGBA", (0, 0, 0, 0)), ("LA", (0, 0))):
            with self.subTest(mode=mode):
                image = self.open(to_jpeg(picture(kind="PNG", mode=mode, color=color)))
                self.assertEqual(image.getpixel((5, 5)), (255, 255, 255))

    def test_other_kinds_of_pictures(self):
        for mode, kind, color in (("L", "JPEG", 9), ("CMYK", "JPEG", 0), ("P", "PNG", 0)):
            with self.subTest(mode=mode):
                self.open(to_jpeg(picture(kind=kind, mode=mode, color=color)))

    def test_refuses_what_is_no_photo(self):
        whole = picture((400, 400))
        svg = b'<svg xmlns="http://www.w3.org/2000/svg"/>'
        for data in (b"", b"hello", svg, picture(kind="GIF"), whole[: len(whole) // 2]):
            with self.subTest(data=data[:10]), self.assertRaises(ValueError):
                to_jpeg(data)

    def test_refuses_too_many_pixels(self):
        # A few kilobytes that would take 180 MB.
        with self.assertRaises(ValueError):
            to_jpeg(picture((60_000, 1000), "PNG", mode="1", color=0))


@fast_passwords
class PhotoTests(DoctorTestCase):
    def add(self, data=None, client=None):
        return (client or self.client).post(
            "/api/provider/photos/", {"image": in_base64(data or picture())}
        )

    def ids(self):
        profile = self.answer(self.client.get("/api/provider/"))["profile"]
        return [photo["id"] for photo in profile["photos"]]

    def test_anyone_can_load_an_added_photo(self):
        photo = self.answer(self.add(picture((40, 20))), 201)
        path = f"/api/photos/{photo['id']}/"
        self.assertEqual(photo, {"id": photo["id"], "path": path, "source": "upload"})
        # Browsers say this for an <img>.
        response = Client().get(path, headers={"accept": "image/avif,image/webp"})
        self.assertEqual(response.status_code, 200)
        self.assertEqual(response["Content-Type"], "image/jpeg")
        self.assertEqual(response["X-Content-Type-Options"], "nosniff")
        self.assertIn("public, max-age=31536000", response["Cache-Control"])
        self.assertEqual(Image.open(BytesIO(response.content)).size, (40, 20))

        self.assertEqual(Client().get(f"/api/photos/{self.ann.pk}/").status_code, 404)
        self.assertEqual(Client().post(path).status_code, 405)
        response = self.client.delete(f"/api/provider/photos/{photo['id']}/")
        self.assertEqual(response.status_code, 204)
        self.assertEqual(Client().get(path).status_code, 404)

    def test_browsers_keep_a_photo_from_google_for_a_day_only(self):
        photo = add_photo(self.provider, picture(), "google", external_id="1")
        response = Client().get(f"/api/photos/{photo.pk}/")
        self.assertEqual(response["Cache-Control"], "public, max-age=86400")

    def test_at_most_8(self):
        for _ in range(MAX_PHOTOS):
            self.answer(self.add(), 201)
        self.answer(self.add(), 409)
        with self.assertRaises(TooManyPhotos):
            add_photo(self.provider, picture(), "google", "g1")
        self.assertEqual(self.provider.photos.count(), MAX_PHOTOS)
        self.answer(self.add(client=client_for(self.other.user)), 201)

    def test_not_a_photo_is_a_400(self):
        for image in ("", "%%%", in_base64(b"hello"), in_base64(picture(kind="GIF")), None, 5):
            with self.subTest(image=image):
                response = self.client.post("/api/provider/photos/", {"image": image})
                self.assertEqual(list(self.answer(response, 400)), ["image"])
        self.assertEqual(ProviderPhoto.objects.count(), 0)

    def test_a_large_phone_photo_gets_through_here_only(self):
        # Data after the end of a JPEG is allowed, as some phones add it.
        ten_mb = picture().ljust(10 * 1024 * 1024, b"\0")
        self.answer(self.add(ten_mb), 201)
        self.answer(self.add(ten_mb + b"\0\0\0"), 400)
        self.answer(self.add(ten_mb + bytes(10_000)), 413)
        elsewhere = self.client.patch("/api/provider/", {"bio": in_base64(ten_mb)})
        self.assertIn(elsewhere.status_code, (400, 413))

    def test_order(self):
        ids = [self.answer(self.add(), 201)["id"] for _ in range(3)]
        self.assertEqual(self.ids(), ids)
        turned = ids[::-1]
        answer = self.answer(self.client.post("/api/provider/photos/order/", {"ids": turned}))
        self.assertEqual([photo["id"] for photo in answer["results"]], turned)
        self.assertEqual(self.ids(), turned)
        self.assertEqual(self.client.delete(f"/api/provider/photos/{turned[0]}/").status_code, 204)
        new = self.answer(self.add(), 201)["id"]
        self.assertEqual(self.ids(), [*turned[1:], new])

        theirs = str(add_photo(self.other, picture(), "upload").pk)
        for bad in ([], turned[1:], [*turned[1:], theirs], [new, new, new], ["x"], None):
            with self.subTest(ids=bad):
                response = self.client.post("/api/provider/photos/order/", {"ids": bad})
                self.assertEqual(list(self.answer(response, 400)), ["ids"])
        self.assertEqual(self.ids(), [*turned[1:], new])

    def test_the_same_photo_from_google_is_added_once(self):
        first = add_photo(self.provider, picture(), "google", "g1")
        self.assertEqual(add_photo(self.provider, picture(), "google", "g1").pk, first.pk)
        self.assertNotEqual(add_photo(self.other, picture(), "google", "g1").pk, first.pk)


@fast_passwords
class ServiceTests(DoctorTestCase):
    good = {
        "name": "Visit",
        "description": "Bring your letters",
        "price": "60.50",
        "currency": "MAD",
        "duration_min": 30,
        "visit_mode": "in_person",
        "is_published": True,
        "opening_times": [
            {"weekday": 3, "time": "09:00"},
            {"weekday": 1, "time": "14:15"},
            {"weekday": 1, "time": "08:30"},
        ],
    }

    def create(self, **fields):
        return self.client.post("/api/provider/services/", {**self.good, **fields})

    def change(self, service_id, **fields):
        return self.client.patch(f"/api/provider/services/{service_id}/", fields)

    def test_create_and_list(self):
        answer = self.answer(self.create(), 201)
        self.assertEqual(
            answer,
            {
                **self.good,
                "id": str(Service.objects.get().pk),
                "provider_id": str(self.provider.pk),
                "weekdays": [1, 3],
                "opening_times": [
                    {"weekday": 1, "time": "08:30"},
                    {"weekday": 1, "time": "14:15"},
                    {"weekday": 3, "time": "09:00"},
                ],
            },
        )
        make_service(self.other)
        listed = self.answer(self.client.get("/api/provider/services/"))
        self.assertEqual(listed, {"results": [answer]})

    def test_hidden_without_times_unless_asked(self):
        fields = {k: v for k, v in self.good.items() if k not in ("is_published", "opening_times")}
        answer = self.answer(self.client.post("/api/provider/services/", fields), 201)
        self.assertEqual((answer["is_published"], answer["opening_times"]), (False, []))

    def test_a_change_replaces_the_times_or_leaves_them(self):
        service_id = self.answer(self.create(), 201)["id"]
        answer = self.answer(self.change(service_id, price="75"))
        self.assertEqual((answer["price"], len(answer["opening_times"])), ("75.00", 3))
        times = [{"weekday": 1, "time": "08:30"}, {"weekday": 7, "time": "10:00"}]
        answer = self.answer(self.change(service_id, opening_times=times))
        self.assertEqual((answer["opening_times"], answer["weekdays"]), (times, [1, 7]))
        self.assertEqual(self.answer(self.change(service_id, opening_times=[]))["weekdays"], [])
        self.assertEqual(OpeningTime.objects.count(), 0)

    def test_bad_input_changes_nothing(self):
        service_id = self.answer(self.create(), 201)["id"]
        slot = {"weekday": 1, "time": "09:00"}
        for field, value in (
            ("name", ""),
            ("price", "-1"),
            ("price", "NaN"),
            ("price", "1.234"),
            ("currency", "usd"),
            ("currency", "DOLLAR"),
            ("duration_min", 4),
            ("duration_min", 481),
            ("visit_mode", "phone"),
            ("description", "x" * 2001),
            ("opening_times", None),
            ("opening_times", [slot, slot]),
            ("opening_times", [slot, {"weekday": 0, "time": "09:00"}]),
            ("opening_times", [slot, {"weekday": 8, "time": "09:00"}]),
            ("opening_times", [slot, {"weekday": 1, "time": "25:00"}]),
            ("opening_times", [slot, {"weekday": 1, "time": "09:00:30"}]),
            ("opening_times", [slot, {"weekday": 1}]),
        ):
            with self.subTest(field=field, value=value):
                self.assertEqual(list(self.answer(self.create(**{field: value}), 400)), [field])
                response = self.change(service_id, **{"name": "Changed", field: value})
                self.assertEqual(list(self.answer(response, 400)), [field])
        self.assertEqual(Service.objects.get().name, "Visit")
        self.assertEqual(OpeningTime.objects.count(), 3)

    def test_changes_never_touch_a_booked_visit(self):
        self.service = make_service(self.provider)
        visit = self.visit(status=Status.CONFIRMED)
        before = Appointment.objects.filter(pk=visit.pk).values().get()
        self.answer(
            self.change(
                self.service.pk, opening_times=[], price="999", duration_min=60,
                visit_mode="video", is_published=False,
            )
        )
        self.assertEqual(Appointment.objects.filter(pk=visit.pk).values().get(), before)

    def test_delete_until_somebody_booked_it(self):
        self.service = make_service(self.provider)
        self.visit(status=Status.CANCELLED)
        url = f"/api/provider/services/{self.service.pk}/"
        self.answer(self.client.delete(url), 409)
        self.assertEqual(self.service.opening_times.count(), 1)
        free = make_service(self.provider)
        response = self.client.delete(f"/api/provider/services/{free.pk}/")
        self.assertEqual(response.status_code, 204)
        self.assertEqual(Service.objects.get(), self.service)


class VisitTestCase(DoctorTestCase):
    def setUp(self):
        super().setUp()
        self.service = make_service(self.provider)
        self.bob = make_user("bob@example.com", full_name="Bob")

    def act(self, visit, action, **body):
        return self.client.post(f"/api/provider/appointments/{visit.pk}/{action}/", body)

    def list(self, **query):
        response = self.client.get("/api/provider/appointments/", query)
        return self.answer(response)["results"]

    def ids(self, **query):
        return [row["id"] for row in self.list(**query)]

    def busy(self, start, end, provider=None):
        calendar = Calendar.objects.create(
            provider=provider or self.provider, kind="link", name="C"
        )
        calendar.busy_times.create(starts_at=start, ends_at=end)


@fast_passwords
class VisitListTests(VisitTestCase):
    def test_shape(self):
        visit = self.visit()
        self.assertEqual(
            self.list(),
            [
                {
                    "id": str(visit.pk),
                    "status": "requested",
                    "visit_mode": "in_person",
                    "patient_name": "Ann Example",
                    "patient_phone": "+256 700 000 000",
                    "reason": "Headache",
                    "address": "",
                    "service_id": str(self.service.pk),
                    "service_name": "Visit",
                    "starts_at": iso(NOON),
                    "ends_at": iso(NOON + 30 * MINUTE),
                    "price": "60.00",
                    "currency": "USD",
                    "created_at": iso(visit.created_at),
                    "cancelled_by": "",
                    "clinic_note": "",
                    "overlaps_calendar": False,
                }
            ],
        )

    def test_filters(self):
        past = self.visit(NOON - WEEK)
        done = self.visit(NOON - 2 * WEEK, status=Status.COMPLETED)
        soon = self.visit(NOON)
        later = self.visit(NOON + WEEK, status=Status.CONFIRMED)
        last = self.visit(NOON + 2 * WEEK)
        add_appointment(make_service(self.other), self.ann, NOON + 3 * WEEK)

        def pks(*visits):
            return [str(visit.pk) for visit in visits]

        self.assertEqual(self.ids(), pks(done, past, soon, later, last))
        self.assertEqual(self.ids(status="requested"), pks(soon, last))
        self.assertEqual(
            self.ids(**{"status": "requested", "from": iso(NOON - WEEK)}), pks(past, soon, last)
        )
        # `from` is included and `to` is not.
        span = {"from": iso(NOON), "to": iso(NOON + 2 * WEEK)}
        self.assertEqual(self.ids(**span), pks(soon, later))
        self.assertEqual(self.ids(status="confirmed"), pks(later))
        for query in ({"status": "maybe"}, {"from": "soon"}, {"to": "2027-01-04T09:00:00"}):
            with self.subTest(query=query):
                response = self.client.get("/api/provider/appointments/", query)
                self.assertEqual(list(self.answer(response, 400)), list(query))

    def test_the_phone_number_goes_when_the_visit_is_over(self):
        visit = self.visit()
        for status in Status.values:
            with self.subTest(status=status):
                Appointment.objects.filter(pk=visit.pk).update(status=status)
                [row] = self.list()
                expected = "+256 700 000 000" if status in ("requested", "confirmed") else ""
                self.assertEqual(row["patient_phone"], expected)

    def test_overlaps_calendar_with_the_same_queries_for_any_length(self):
        self.visit()
        # Two for the token, then the profile and the visits.
        with self.assertNumQueries(4):
            self.assertEqual(len(self.list()), 1)
        for week in range(1, 5):
            self.visit(NOON + week * WEEK, patient=self.bob)
        end = NOON + 30 * MINUTE
        self.busy(end - MINUTE, end + MINUTE)
        self.busy(NOON + WEEK - 60 * MINUTE, NOON + WEEK)  # Ends as the visit starts.
        self.busy(end + 2 * WEEK, end + 2 * WEEK + MINUTE)  # Starts as it ends.
        self.busy(NOON + 3 * WEEK, end + 3 * WEEK, self.other)
        self.busy(NOON + 4 * WEEK - MINUTE, end + 4 * WEEK + MINUTE)
        with self.assertNumQueries(4):
            rows = self.list()
        self.assertEqual(
            [row["overlaps_calendar"] for row in rows], [True, False, False, False, True]
        )


@fast_passwords
class VisitActionTests(VisitTestCase):
    def test_which_changes_are_allowed(self):
        future, past = NOON, MONDAY - 10 * MINUTE
        allowed = {
            ("confirm", "requested", future): "confirmed",
            ("cancel", "requested", future): "cancelled",
            ("cancel", "confirmed", future): "cancelled",
            ("reschedule", "requested", future): "confirmed",
            ("reschedule", "confirmed", future): "confirmed",
            ("complete", "confirmed", past): "completed",
            ("no-show", "confirmed", past): "no_show",
        }
        for action in ("confirm", "cancel", "reschedule", "complete", "no-show"):
            for status in Status.values:
                for start in (future, past, MONDAY):
                    # A visit that starts this very moment has started.
                    expected = allowed.get((action, status, past if start == MONDAY else start))
                    with self.subTest(action=action, status=status, start=start):
                        Appointment.objects.all().delete()
                        visit = self.visit(start, status=status)
                        body = {"starts_at": iso(NOON + WEEK)} if action == "reschedule" else {}
                        response = self.act(visit, action, **body)
                        visit.refresh_from_db()
                        if expected:
                            self.assertEqual(self.answer(response)["status"], expected)
                            self.assertEqual(visit.status, expected)
                        else:
                            self.assertTrue(self.answer(response, 409)["detail"])
                            self.assertEqual((visit.status, visit.starts_at), (status, start))

    def test_cancelling_tells_the_patient_and_frees_the_time(self):
        visit = self.visit()
        self.answer(self.act(visit, "cancel", note="x" * 301), 400)
        answer = self.answer(self.act(visit, "cancel", note=" The doctor is ill. "))
        self.assertEqual(
            (answer["cancelled_by"], answer["clinic_note"], answer["patient_phone"]),
            ("clinic", "The doctor is ill.", ""),
        )
        ann = client_for(self.ann)
        [row] = ann.get("/api/appointments/").json()["results"]
        self.assertEqual(
            (row["status"], row["cancelled_by"], row["clinic_note"]),
            ("cancelled", "clinic", "The doctor is ill."),
        )
        slots = ann.get(
            f"/api/providers/{self.provider.pk}/slots/", {"service": self.service.pk}
        ).json()["results"]
        self.assertIn(iso(NOON), slots)

    def test_a_visit_the_patient_cancelled_stays_cancelled(self):
        visit = self.visit()
        client_for(self.ann).post(f"/api/appointments/{visit.pk}/cancel/")
        for action, body in (
            ("confirm", {}),
            ("cancel", {"note": "Changed"}),
            ("reschedule", {"starts_at": iso(NOON + WEEK)}),
        ):
            answer = self.answer(self.act(visit, action, **body), 409)
            self.assertEqual(answer, {"detail": "The patient cancelled this visit."})
        visit.refresh_from_db()
        self.assertEqual((visit.cancelled_by, visit.clinic_note), ("patient", ""))

    def test_moves_to_any_free_time_and_keeps_its_length(self):
        visit = self.visit()
        Service.objects.update(duration_min=90, price="999")
        # Outside the opening times, and while the doctor's calendar is busy.
        start = NOON + timedelta(days=1, minutes=7)
        self.busy(start, start + 60 * MINUTE)
        answer = self.answer(self.act(visit, "reschedule", starts_at=iso(start), note="As agreed"))
        self.assertEqual(
            {key: answer[key] for key in (
                "id", "status", "starts_at", "ends_at", "price", "clinic_note", "overlaps_calendar"
            )},
            {
                "id": str(visit.pk),
                "status": "confirmed",
                "starts_at": iso(start),
                "ends_at": iso(start + 30 * MINUTE),
                "price": "60.00",
                "clinic_note": "As agreed",
                "overlaps_calendar": True,
            },
        )
        [row] = client_for(self.ann).get("/api/appointments/?upcoming=true").json()["results"]
        self.assertEqual((row["starts_at"], row["clinic_note"]), (iso(start), "As agreed"))

    def test_a_little_later_overlaps_only_itself(self):
        response = self.act(self.visit(), "reschedule", starts_at=iso(NOON + 10 * MINUTE))
        self.assertEqual(self.answer(response)["starts_at"], iso(NOON + 10 * MINUTE))

    def test_does_not_move_onto_another_visit_of_the_doctor_or_the_patient(self):
        visit = self.visit()
        elsewhere = make_service(self.other)
        taken = self.visit(NOON + WEEK, patient=self.bob)
        self.visit(NOON + 2 * WEEK, elsewhere, status=Status.CONFIRMED)
        self.visit(NOON + 3 * WEEK, elsewhere, self.bob)
        self.visit(NOON + 4 * WEEK, patient=self.bob, status=Status.CANCELLED)
        for week, status in ((1, 409), (2, 409), (3, 200), (4, 200)):
            for minutes in (-29, 0, 29):
                with self.subTest(week=week, minutes=minutes):
                    start = NOON + week * WEEK + minutes * MINUTE
                    response = self.act(visit, "reschedule", starts_at=iso(start))
                    self.assertEqual(response.status_code, status, response.content)
        start = taken.ends_at
        self.assertEqual(self.act(visit, "reschedule", starts_at=iso(start)).status_code, 200)

    def test_only_to_a_time_still_to_come(self):
        visit = self.visit()
        end_of_time = datetime(9999, 12, 31, 23, 59, tzinfo=UTC)
        for start in (MONDAY, NOON - WEEK, NOON + 60 * WEEK, end_of_time):
            with self.subTest(start=start):
                self.answer(self.act(visit, "reschedule", starts_at=iso(start)), 409)
        for start in ("2027-01-05T09:00:00", "soon", None):
            with self.subTest(start=start):
                response = self.act(visit, "reschedule", starts_at=start)
                self.assertEqual(list(self.answer(response, 400)), ["starts_at"])

    def open_times(self, visit, **query):
        return self.client.get(f"/api/provider/appointments/{visit.pk}/open-times/", query)

    def test_open_times_leave_out_others_and_not_the_visit_itself(self):
        # A quarter of an hour later would overlap the visit itself.
        starts = [time(12), time(12, 15), time(15), time(16), time(17)]
        service = make_service(self.provider, [(1, start) for start in starts])
        visit = self.visit(service=service)
        Service.objects.update(duration_min=90, is_published=False)
        self.visit(NOON + 180 * MINUTE, patient=self.bob)
        self.visit(NOON + 240 * MINUTE, make_service(self.other))
        self.busy(NOON + 300 * MINUTE, NOON + 301 * MINUTE)
        self.assertEqual(
            self.answer(self.open_times(visit, days=1)),
            {"results": [iso(NOON), iso(NOON + 15 * MINUTE)]},
        )
        self.assertEqual(len(self.answer(self.open_times(visit))["results"]), 17)
        for days in (0, 61, "x"):
            self.assertEqual(list(self.answer(self.open_times(visit, days=days), 400)), ["days"])
        Appointment.objects.filter(pk=visit.pk).update(status=Status.CANCELLED)
        self.answer(self.open_times(visit), 409)


@fast_passwords
class SimultaneousTests(CleanCacheMixin, TransactionTestCase):
    """Real threads with their own database connections."""

    def setUp(self):
        super().setUp()
        tomorrow = (timezone.now() + timedelta(days=1)).date()
        self.start = datetime.combine(tomorrow, time(12), tzinfo=UTC)
        self.provider = make_doctor(timezone="UTC")
        self.service = make_service(self.provider, [(tomorrow.isoweekday(), time(12))])
        self.ann, self.bob = make_user(), make_user("bob@example.com")
        self.doctor = client_for(self.provider.user)

    def race(self, *requests):
        barrier = threading.Barrier(len(requests), timeout=30)
        answers = [None] * len(requests)

        def send(number, client, url, body):
            try:
                barrier.wait()
                answers[number] = client.post(url, body).status_code
            except Exception as error:
                answers[number] = repr(error)
            finally:
                connection.close()

        threads = [
            threading.Thread(target=send, args=(number, *request))
            for number, request in enumerate(requests)
        ]
        for thread in threads:
            thread.start()
        for thread in threads:
            thread.join(timeout=60)
        return answers

    def visit_at(self, start, patient):
        return add_appointment(self.service, patient, start)

    def url(self, visit, action):
        return f"/api/provider/appointments/{visit.pk}/{action}/"

    def test_moving_a_visit_and_booking_the_same_time(self):
        bob = client_for(self.bob)
        booking = {
            "service_id": self.service.pk,
            "starts_at": iso(self.start),
            "reason": "Headache",
            "phone": "+256 700 000 000",
        }
        for _ in range(5):
            Appointment.objects.all().delete()
            visit = self.visit_at(self.start + timedelta(days=1), self.ann)
            quarter_past = {"starts_at": iso(self.start + 15 * MINUTE)}
            answers = self.race(
                (self.doctor, self.url(visit, "reschedule"), quarter_past),
                (bob, "/api/appointments/", booking),
            )
            self.assertIn(answers, ([200, 409], [409, 201]))

    def test_moving_two_visits_to_the_same_time(self):
        body = {"starts_at": iso(self.start)}
        for _ in range(5):
            Appointment.objects.all().delete()
            first = self.visit_at(self.start + timedelta(days=1), self.ann)
            second = self.visit_at(self.start + timedelta(days=2), self.bob)
            answers = self.race(
                (self.doctor, self.url(first, "reschedule"), body),
                (self.doctor, self.url(second, "reschedule"), body),
            )
            self.assertEqual(sorted(answers), [200, 409])

    def test_only_one_side_cancels(self):
        ann = client_for(self.ann)
        for _ in range(5):
            Appointment.objects.all().delete()
            visit = self.visit_at(self.start, self.ann)
            clinic, patient = self.race(
                (self.doctor, self.url(visit, "cancel"), {}),
                (ann, f"/api/appointments/{visit.pk}/cancel/", {}),
            )
            visit.refresh_from_db()
            self.assertEqual(sorted((clinic, patient)), [200, 409])
            self.assertEqual(visit.cancelled_by, "clinic" if clinic == 200 else "patient")

    def test_confirming_never_brings_back_a_cancelled_visit(self):
        ann = client_for(self.ann)
        for _ in range(5):
            Appointment.objects.all().delete()
            visit = self.visit_at(self.start, self.ann)
            clinic, patient = self.race(
                (self.doctor, self.url(visit, "confirm"), {}),
                (ann, f"/api/appointments/{visit.pk}/cancel/", {}),
            )
            visit.refresh_from_db()
            # Confirmed first and cancelled then is fine too.
            self.assertIn(clinic, (200, 409))
            self.assertEqual((patient, visit.status), (200, "cancelled"))
