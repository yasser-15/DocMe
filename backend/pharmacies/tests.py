import json
import threading
import uuid
from base64 import b64encode
from datetime import timedelta
from http.client import IncompleteRead
from io import BytesIO, StringIO
from unittest import mock
from urllib.error import URLError
from urllib.parse import parse_qs

from django.contrib import admin
from django.contrib.auth.models import Permission
from django.core.exceptions import ValidationError
from django.core.management import CommandError, call_command
from django.db import IntegrityError, connection, transaction
from django.db.models import ProtectedError
from django.test import TestCase, TransactionTestCase, override_settings

from docme.testing import (
    MEDICAL_FILE_SECRETS,
    MONDAY,
    add_medical_file,
    client_for,
    fast_passwords,
    iso,
    make_user,
)

from .admin import MedicineOrderAdmin
from .models import MedicineOrder, Pharmacy, PrescriptionPhoto
from .serializers import MAX_PHOTO_BYTES

Status = MedicineOrder.Status
OVER = [Status.COMPLETED, Status.DECLINED, Status.CANCELLED]
JPEG = b"\xff\xd8\xff\xe0 header \xff\xda picture \xff\xd9"
PHOTO = b64encode(JPEG).decode()


def make_pharmacy(name="Acacia", **fields):
    return Pharmacy.objects.create(
        name=name,
        **{
            "latitude": 0.33,
            "longitude": 32.58,
            "accepts_orders": True,
            "delivers": True,
            **fields,
        },
    )


def add_order(patient, pharmacy, status=Status.REQUESTED, **fields):
    order = patient.medicine_orders.create(
        pharmacy=pharmacy,
        status=status,
        **{
            "request_id": uuid.uuid4(),
            "items": ["Metformin"],
            "delivery": False,
            "created_at": MONDAY,
            **fields,
        },
    )
    if status in MedicineOrder.OPEN:
        PrescriptionPhoto.objects.create(order=order, jpeg=JPEG)
    return order


class PharmacyTestCase(TestCase):
    def setUp(self):
        self.ann = make_user()
        self.client = client_for(self.ann)
        self.bob = make_user("bob@example.com", full_name="Bob")
        self.bob_client = client_for(self.bob)
        self.pharmacy = make_pharmacy()

    def rows(self, url, client=None, **query):
        response = (client or self.client).get(url, query)
        self.assertEqual(response.status_code, 200, response.content)
        return response.json()["results"]

    def order(self, client=None, **fields):
        body = {
            "request_id": str(uuid.uuid4()),
            "pharmacy_id": str(self.pharmacy.pk),
            "photo": PHOTO,
            "delivery": False,
            **fields,
        }
        return (client or self.client).post("/api/orders/", body)

    def cancel(self, order, client=None):
        return (client or self.client).post(f"/api/orders/{order.pk}/cancel/")


@fast_passwords
class PharmacyListTests(PharmacyTestCase):
    def test_active_ones_by_name(self):
        make_pharmacy("Closed", is_active=False)
        aloe = make_pharmacy(
            "Aloe",
            address="1 Road",
            city="Kampala",
            phone="+256 000",
            accepts_orders=False,
            delivers=False,
            osm_id="node/1",
        )
        make_pharmacy("Abe")
        rows = self.rows("/api/pharmacies/")
        self.assertEqual([row["name"] for row in rows], ["Abe", "Acacia", "Aloe"])
        self.assertEqual(
            rows[2],
            {
                "id": str(aloe.pk),
                "name": "Aloe",
                "address": "1 Road",
                "city": "Kampala",
                "phone": "+256 000",
                "latitude": 0.33,
                "longitude": 32.58,
                "delivers": False,
                "accepts_orders": False,
            },
        )

    def test_a_location_changes_nothing(self):
        make_pharmacy("Far away", latitude=-33.9, longitude=18.4)
        self.assertEqual(
            self.rows("/api/pharmacies/", latitude="-33.9", longitude="18.4"),
            self.rows("/api/pharmacies/"),
        )

    def test_at_most_2000_in_one_query(self):
        Pharmacy.objects.bulk_create(
            Pharmacy(name=f"P {number}", latitude=0, longitude=0) for number in range(2000)
        )
        # Two for the token, one for the rows.
        with self.assertNumQueries(3):
            self.assertEqual(len(self.rows("/api/pharmacies/")), 2000)


@fast_passwords
class NewOrderTests(PharmacyTestCase):
    def test_makes_a_requested_order(self):
        response = self.order(
            items=["  Metformin 500 mg ", "Aspirin"],
            reason=" Diabetes ",
            delivery=True,
            address=" 1 Road ",
        )
        self.assertEqual(response.status_code, 201)
        order = MedicineOrder.objects.get()
        self.assertEqual(order.patient, self.ann)
        self.assertEqual(bytes(order.photo.jpeg), JPEG)
        self.assertEqual(
            response.json(),
            {
                "id": str(order.pk),
                "status": "requested",
                "items": ["Metformin 500 mg", "Aspirin"],
                "reason": "Diabetes",
                "delivery": True,
                "address": "1 Road",
                "pharmacy_note": "",
                "created_at": iso(order.created_at),
                "pharmacy": self.rows("/api/pharmacies/")[0],
            },
        )
        self.assertEqual(self.rows("/api/orders/"), [response.json()])

    def test_items_are_optional(self):
        self.assertEqual(self.order().json()["items"], [])
        self.assertEqual(self.order(items=[]).json()["items"], [])
        longest = ["x" * 150] * 20
        self.assertEqual(self.order(items=longest).json()["items"], longest)

    def test_what_it_is_for_is_optional(self):
        self.assertEqual(self.order().json()["reason"], "")
        self.assertEqual(self.order(reason="  ").json()["reason"], "")
        self.assertEqual(self.order(reason="x" * 500).json()["reason"], "x" * 500)

    def test_owner_status_and_note_cannot_be_chosen(self):
        response = self.order(
            patient=str(self.bob.pk),
            patient_id=str(self.bob.pk),
            status="ready",
            pharmacy_note="Free",
            created_at="2020-01-01T00:00:00Z",
        )
        self.assertEqual(response.status_code, 201)
        order = MedicineOrder.objects.get()
        self.assertEqual(
            (order.patient, order.status, order.pharmacy_note), (self.ann, "requested", "")
        )
        self.assertGreater(order.created_at.year, 2020)

    def test_bad_input_is_a_400(self):
        for field, value in (
            ("request_id", None),
            ("request_id", "1"),
            ("pharmacy_id", None),
            ("pharmacy_id", "1"),
            ("items", None),
            ("items", "Metformin"),
            ("items", {"a": "b"}),
            ("items", [""]),
            ("items", ["  "]),
            ("items", [None]),
            ("items", [["x"]]),
            ("items", ["a\x00"]),
            ("items", ["x" * 151]),
            ("items", ["x"] * 21),
            ("reason", None),
            ("reason", ["Diabetes"]),
            ("reason", "a\x00"),
            ("reason", "x" * 501),
            ("delivery", None),
            ("delivery", "maybe"),
            ("address", None),
            ("address", "x" * 301),
            ("photo", None),
            ("photo", ""),
            ("photo", [PHOTO]),
        ):
            with self.subTest(field=field, value=value):
                response = self.order(**{field: value})
                self.assertEqual(response.status_code, 400)
                self.assertEqual(list(response.json()), [field])
        self.assertEqual(self.client.post("/api/orders/", []).status_code, 400)
        self.assertEqual(
            set(self.client.post("/api/orders/", {}).json()),
            {"request_id", "pharmacy_id", "photo", "delivery"},
        )
        self.assertEqual(MedicineOrder.objects.count(), 0)

    def test_only_json_is_read(self):
        for body, content_type, status in (
            ("{oops", "application/json", 400),
            ("photo=x", "application/x-www-form-urlencoded", 415),
        ):
            response = self.client.post("/api/orders/", body, content_type=content_type)
            self.assertEqual(response.status_code, status)
            self.assertIn("detail", response.json())

    def test_the_photo_must_be_strict_base64_of_a_whole_jpeg(self):
        def encoded(data):
            return b64encode(data).decode()

        unreadable = {"photo": ["This photo could not be read. Send it again."]}
        incomplete = {"photo": ["This is not a complete JPEG photo."]}
        for photo, answer in (
            ("data:image/jpeg;base64," + PHOTO, unreadable),
            (PHOTO + "\n", unreadable),
            (" " + PHOTO, unreadable),
            (PHOTO[:8] + "\n" + PHOTO[8:], unreadable),
            (PHOTO[:-1], unreadable),
            (PHOTO + "=", unreadable),
            (PHOTO.replace("/", "_"), unreadable),
            ("é" * 8, unreadable),
            (encoded(b"\x89PNG\r\n\x1a\n" + JPEG), incomplete),
            (encoded(b"<html>"), incomplete),
            (encoded(b"\xff\xd8\xff"), incomplete),
            (encoded(JPEG[:-2]), incomplete),
            (encoded(b"\xff\xd8\xff\xd9"), incomplete),
        ):
            with self.subTest(photo=photo):
                response = self.order(photo=photo)
                self.assertEqual((response.status_code, response.json()), (400, answer))
        self.assertEqual(MedicineOrder.objects.count(), 0)
        # Some phones add data of their own after the picture.
        self.assertEqual(self.order(photo=encoded(JPEG + b"SEFT")).status_code, 201)

    def test_a_photo_of_at_most_3_mb(self):
        def photo_of(size):
            return b64encode(JPEG[:-2] + b"x" * (size - len(JPEG)) + JPEG[-2:]).decode()

        # With the longest of everything else, so the body limit leaves room for it.
        response = self.order(
            photo=photo_of(MAX_PHOTO_BYTES),
            items=["😀" * 150] * 20,
            reason="😀" * 500,
            delivery=True,
            address="😀" * 300,
        )
        self.assertEqual(response.status_code, 201, response.content[:200])
        self.assertEqual(len(PrescriptionPhoto.objects.get().jpeg), MAX_PHOTO_BYTES)

        message = "This photo is too large. Send one of at most 3 MB."
        with mock.patch("pharmacies.serializers.base64.b64decode") as decode:
            response = self.order(photo=photo_of(MAX_PHOTO_BYTES + 1))
            self.assertEqual((response.status_code, response.json()), (400, {"photo": [message]}))
            with mock.patch("rest_framework.parsers.json.load") as parse:
                response = self.order(photo="x" * 4_500_000)
            self.assertEqual((response.status_code, response.json()), (413, {"detail": message}))
        decode.assert_not_called()
        parse.assert_not_called()
        self.assertEqual(MedicineOrder.objects.count(), 1)

    def test_delivery_needs_an_address_and_a_pharmacy_that_delivers(self):
        for address in ({}, {"address": ""}, {"address": "  "}):
            with self.subTest(address=address):
                response = self.order(delivery=True, **address)
                self.assertEqual(response.status_code, 400)
                self.assertEqual(
                    response.json(), {"address": ["Enter the address for the delivery."]}
                )
        self.assertEqual(self.order(address="1 Road").json()["address"], "")
        collect_only = make_pharmacy("Baobab", delivers=False)
        response = self.order(pharmacy_id=str(collect_only.pk), delivery=True, address="1 Road")
        self.assertEqual(response.status_code, 400)
        self.assertEqual(response.json(), {"delivery": ["This pharmacy does not deliver."]})
        self.assertEqual(self.order(pharmacy_id=str(collect_only.pk)).status_code, 201)

    def test_unknown_or_inactive_pharmacy_is_a_404(self):
        inactive = make_pharmacy("Closed", is_active=False)
        for pharmacy_id in (uuid.uuid4(), inactive.pk):
            response = self.order(pharmacy_id=str(pharmacy_id))
            self.assertEqual(response.status_code, 404)
            self.assertEqual(response.json(), {"detail": "This pharmacy could not be found."})

    def test_a_pharmacy_that_does_not_take_orders_is_a_409(self):
        imported = make_pharmacy("Imported", accepts_orders=False)
        response = self.order(pharmacy_id=str(imported.pk))
        self.assertEqual(response.status_code, 409)
        self.assertEqual(
            response.json(),
            {"detail": "This pharmacy does not take orders in DocMe. Please call it."},
        )
        self.assertEqual(MedicineOrder.objects.count(), 0)

    def test_the_same_request_again_returns_the_first_order(self):
        request_id = str(uuid.uuid4())
        first = self.order(request_id=request_id, items=["Metformin"])
        self.assertEqual(first.status_code, 201)
        again = self.order(request_id=request_id, items=["Other"])
        self.assertEqual((again.status_code, again.json()), (200, first.json()))
        # Also when a new order would now be refused.
        for _ in range(9):
            add_order(self.ann, self.pharmacy)
        Pharmacy.objects.update(accepts_orders=False, is_active=False)
        MedicineOrder.objects.filter(request_id=request_id).update(status=Status.CONFIRMED)
        again = self.order(request_id=request_id)
        self.assertEqual((again.status_code, again.json()["status"]), (200, "confirmed"))
        self.assertEqual(MedicineOrder.objects.count(), 10)
        self.assertEqual(PrescriptionPhoto.objects.count(), 10)

    def test_the_same_request_after_cancelling_does_not_order_again(self):
        request_id = str(uuid.uuid4())
        self.order(request_id=request_id)
        self.cancel(MedicineOrder.objects.get())
        again = self.order(request_id=request_id)
        self.assertEqual((again.status_code, again.json()["status"]), (200, "cancelled"))
        self.assertEqual(PrescriptionPhoto.objects.count(), 0)

    def test_at_most_10_open_orders_for_each_patient(self):
        for number in range(9):
            add_order(self.ann, self.pharmacy, MedicineOrder.OPEN[number % 3])
        for status in OVER:
            add_order(self.ann, self.pharmacy, status)
        add_order(self.bob, self.pharmacy)
        self.assertEqual(self.order().status_code, 201)
        response = self.order()
        self.assertEqual(response.status_code, 409)
        self.assertIn("10 open orders", response.json()["detail"])
        self.assertEqual(self.ann.medicine_orders.count(), 13)
        self.assertEqual(self.order(self.bob_client).status_code, 201)
        self.cancel(self.ann.medicine_orders.filter(status=Status.REQUESTED).first())
        self.assertEqual(self.order().status_code, 201)

    def test_an_order_is_not_kept_without_its_photo(self):
        self.client.raise_request_exception = False
        with mock.patch.object(PrescriptionPhoto.objects, "create", side_effect=RuntimeError):
            self.assertEqual(self.order().status_code, 500)
        self.assertEqual(MedicineOrder.objects.count(), 0)


@fast_passwords
class OrderListAndCancelTests(PharmacyTestCase):
    def test_lists_only_your_own_newest_first(self):
        older = add_order(self.ann, self.pharmacy, created_at=MONDAY - timedelta(days=1))
        newer = add_order(self.ann, self.pharmacy, Status.DECLINED, pharmacy_note="Out of stock")
        theirs = add_order(self.bob, self.pharmacy)
        rows = self.rows("/api/orders/")
        self.assertEqual([row["id"] for row in rows], [str(newer.pk), str(older.pk)])
        self.assertEqual(rows[0]["pharmacy_note"], "Out of stock")
        self.assertEqual(
            [row["id"] for row in self.rows("/api/orders/", self.bob_client)], [str(theirs.pk)]
        )

    def test_list_takes_one_query_and_never_loads_a_photo(self):
        for number in range(3):
            add_order(self.ann, make_pharmacy(f"Pharmacy {number}"))
        # Two for the token, one for the rows.
        with self.assertNumQueries(3) as queries:
            self.assertEqual(len(self.rows("/api/orders/")), 3)
        self.assertNotIn("photo", str(queries.captured_queries))

    def test_cancel_deletes_only_its_own_photo(self):
        kept = add_order(self.ann, self.pharmacy)
        for status in (Status.REQUESTED, Status.CONFIRMED):
            with self.subTest(status=status):
                order = add_order(self.ann, self.pharmacy, status)
                response = self.cancel(order)
                self.assertEqual(response.status_code, 200)
                self.assertEqual(
                    (response.json()["id"], response.json()["status"]), (str(order.pk), "cancelled")
                )
                order.refresh_from_db()
                self.assertEqual(order.status, "cancelled")
                self.assertEqual(PrescriptionPhoto.objects.get().order, kept)

    def test_cannot_cancel_when_prepared_or_over(self):
        over = "This order is over, so it cannot be cancelled."
        for status, message in (
            (
                Status.READY,
                "The pharmacy has already prepared this order. Please call it to cancel.",
            ),
            (Status.CANCELLED, "This order is already cancelled."),
            (Status.COMPLETED, over),
            (Status.DECLINED, over),
        ):
            with self.subTest(status=status):
                order = add_order(self.ann, self.pharmacy, status)
                response = self.cancel(order)
                self.assertEqual((response.status_code, response.json()), (409, {"detail": message}))
                order.refresh_from_db()
                self.assertEqual(order.status, status)
        self.assertEqual(PrescriptionPhoto.objects.count(), 1)  # The one that is ready.


@fast_passwords
class PrivacyTests(PharmacyTestCase):
    def test_someone_elses_order_looks_missing(self):
        order = add_order(self.ann, self.pharmacy, reason="Diabetes")
        self.assertEqual(self.rows("/api/orders/", self.bob_client), [])
        theirs = self.cancel(order, self.bob_client)
        missing = self.bob_client.post(f"/api/orders/{uuid.uuid4()}/cancel/")
        self.assertEqual((theirs.status_code, missing.status_code), (404, 404))
        self.assertEqual(theirs.json(), missing.json())
        order.refresh_from_db()
        self.assertEqual(order.status, "requested")
        self.assertTrue(PrescriptionPhoto.objects.filter(order=order).exists())

    def test_someone_elses_request_id_makes_an_ordinary_new_order(self):
        first = add_order(self.ann, self.pharmacy, address="1 Secret Road")
        response = self.order(self.bob_client, request_id=str(first.request_id), items=["Aspirin"])
        self.assertEqual(response.status_code, 201)
        body = response.json()
        self.assertNotEqual(body["id"], str(first.pk))
        self.assertEqual((body["items"], body["address"]), (["Aspirin"], ""))
        self.assertEqual(self.bob.medicine_orders.count(), 1)
        self.assertEqual([row["id"] for row in self.rows("/api/orders/")], [str(first.pk)])

    def test_no_answer_contains_the_photo(self):
        request_id = str(uuid.uuid4())
        created = self.order(request_id=request_id)
        repeated = self.order(request_id=request_id)
        listed = self.client.get("/api/orders/")
        cancelled = self.cancel(MedicineOrder.objects.get())
        for response, status in ((created, 201), (repeated, 200), (listed, 200), (cancelled, 200)):
            self.assertEqual(response.status_code, status)
            self.assertNotIn(b"photo", response.content)
            self.assertNotIn(b"jpeg", response.content)
            self.assertNotIn(PHOTO.encode(), response.content)

    def test_there_is_no_photo_url_in_the_api(self):
        order = add_order(self.ann, self.pharmacy)
        for path in ("", "photo/"):
            self.assertEqual(self.client.get(f"/api/orders/{order.pk}/{path}").status_code, 404)

    def test_deleting_a_user_takes_orders_and_photos_without_naming_medicines(self):
        add_order(self.ann, self.pharmacy)
        kept = add_order(self.bob, self.pharmacy)
        self.client.force_login(make_user("root@example.com", is_staff=True, is_superuser=True))
        response = self.client.get(f"/admin/accounts/user/{self.ann.pk}/delete/")
        self.assertContains(response, "Acacia, 2027-01-04 06:00 UTC")
        self.assertNotContains(response, "Metformin")
        self.ann.delete()
        self.assertEqual(MedicineOrder.objects.get(), kept)
        self.assertEqual(PrescriptionPhoto.objects.get().order, kept)

    def test_text_of_an_order_names_no_patient_or_medicine(self):
        text = str(add_order(self.ann, self.pharmacy, reason="Diabetes"))
        for secret in ("Metformin", "Diabetes", self.ann.email, self.ann.full_name):
            self.assertNotIn(secret, text)


@fast_passwords
class SimultaneousTests(TransactionTestCase):
    """Real threads with their own database connections."""

    def race(self, *requests):
        barrier = threading.Barrier(len(requests), timeout=30)
        answers = []

        def send(client, request_id):
            try:
                barrier.wait()
                response = client.post(
                    "/api/orders/",
                    {
                        "request_id": str(request_id),
                        "pharmacy_id": str(self.pharmacy.pk),
                        "photo": PHOTO,
                        "delivery": False,
                    },
                )
                answers.append((response.status_code, response.json().get("id")))
            except Exception as error:
                answers.append((repr(error), None))
            finally:
                connection.close()

        threads = [threading.Thread(target=send, args=request) for request in requests]
        for thread in threads:
            thread.start()
        for thread in threads:
            thread.join(timeout=60)
        return sorted(answers, key=str)

    def setUp(self):
        self.user = make_user()
        self.phone, self.tablet = client_for(self.user), client_for(self.user)
        self.pharmacy = make_pharmacy()

    def test_the_same_request_twice_at_once(self):
        for _ in range(5):
            MedicineOrder.objects.all().delete()
            request_id = uuid.uuid4()
            answers = self.race((self.phone, request_id), (self.tablet, request_id))
            order_id = str(MedicineOrder.objects.get().pk)
            self.assertEqual(answers, [(200, order_id), (201, order_id)])
            self.assertEqual(PrescriptionPhoto.objects.count(), 1)

    def test_the_last_free_place_goes_to_one_request(self):
        for _ in range(5):
            MedicineOrder.objects.all().delete()
            for _ in range(9):
                add_order(self.user, self.pharmacy)
            answers = self.race((self.phone, uuid.uuid4()), (self.tablet, uuid.uuid4()))
            self.assertEqual([status for status, _ in answers], [201, 409])
            self.assertEqual(self.user.medicine_orders.count(), 10)


@fast_passwords
class ModelRuleTests(TestCase):
    def setUp(self):
        self.user, self.pharmacy = make_user(), make_pharmacy(osm_id="node/1")

    def test_database_constraints(self):
        order = add_order(self.user, self.pharmacy)
        for create in (
            lambda: add_order(self.user, self.pharmacy, "maybe"),
            lambda: add_order(self.user, self.pharmacy, request_id=order.request_id),
            lambda: PrescriptionPhoto.objects.create(order=order, jpeg=JPEG),
            lambda: make_pharmacy(osm_id="node/1"),
        ):
            with self.assertRaises(IntegrityError), transaction.atomic():
                create()
        make_pharmacy()
        make_pharmacy()  # Two without an osm_id are fine.

    def test_a_pharmacy_with_orders_cannot_be_deleted(self):
        add_order(self.user, self.pharmacy)
        with self.assertRaises(ProtectedError):
            self.pharmacy.delete()

    def test_coordinates_are_validated(self):
        for field, value in (
            ("latitude", 90.1),
            ("latitude", -90.1),
            ("latitude", None),
            ("longitude", 180.1),
            ("longitude", -180.1),
            ("longitude", None),
        ):
            with self.subTest(field=field, value=value):
                self.pharmacy.refresh_from_db()
                setattr(self.pharmacy, field, value)
                with self.assertRaises(ValidationError) as caught:
                    self.pharmacy.full_clean()
                self.assertEqual(list(caught.exception.message_dict), [field])


@fast_passwords
class AdminTests(TestCase):
    def setUp(self):
        self.patient, self.pharmacy = make_user(), make_pharmacy()
        self.staff = make_user("staff@example.com", is_staff=True)
        self.allow("view_medicineorder", "change_medicineorder")
        self.client.force_login(self.staff)

    def allow(self, *codenames):
        self.staff.user_permissions.set(Permission.objects.filter(codename__in=codenames))

    def photo_url(self, order):
        return f"/admin/pharmacies/medicineorder/{order.pk}/photo/"

    def act(self, action, *orders, query=""):
        response = self.client.post(
            f"/admin/pharmacies/medicineorder/{query}",
            {"action": action, "_selected_action": [str(order.pk) for order in orders]},
        )
        self.assertEqual(response.status_code, 302)
        for order in orders:
            order.refresh_from_db()
        return [order.status for order in orders]

    def test_actions_only_make_allowed_changes_and_delete_the_photos_of_closed_orders(self):
        before = ["requested", "confirmed", "ready", "completed", "declined", "cancelled"]
        for action, after in (
            ("confirm", ["confirmed", "confirmed", "ready", "completed", "declined", "cancelled"]),
            ("mark_ready", ["requested", "ready", "ready", "completed", "declined", "cancelled"]),
            (
                "complete",
                ["requested", "confirmed", "completed", "completed", "declined", "cancelled"],
            ),
            ("decline", ["declined", "declined", "ready", "completed", "declined", "cancelled"]),
        ):
            with self.subTest(action=action):
                MedicineOrder.objects.all().delete()
                orders = [add_order(self.patient, self.pharmacy, status) for status in before]
                not_selected = add_order(self.patient, self.pharmacy, Status.READY)
                self.assertEqual(self.act(action, *orders), after)
                self.assertEqual(
                    set(PrescriptionPhoto.objects.values_list("order", flat=True)),
                    {order.pk for order in orders if order.status in MedicineOrder.OPEN}
                    | {not_selected.pk},
                )

    def test_photos_are_deleted_when_the_list_is_filtered_by_status(self):
        for action, status in (("complete", "ready"), ("decline", "requested")):
            with self.subTest(action=action):
                order = add_order(self.patient, self.pharmacy, status)
                self.act(action, order, query=f"?status__exact={status}")
                self.assertIn(order.status, OVER)
                self.assertEqual(PrescriptionPhoto.objects.count(), 0)

    def test_status_and_photo_change_together(self):
        order = add_order(self.patient, self.pharmacy, Status.READY)
        with (
            mock.patch("django.db.models.query.QuerySet.delete", side_effect=RuntimeError),
            self.assertRaises(RuntimeError),
        ):
            self.act("complete", order)
        order.refresh_from_db()
        self.assertEqual(order.status, "ready")
        self.assertTrue(PrescriptionPhoto.objects.filter(order=order).exists())

    def test_view_permission_alone_cannot_change_anything(self):
        self.allow("view_medicineorder")
        order = add_order(self.patient, self.pharmacy)
        for action in ("confirm", "mark_ready", "complete", "decline"):
            self.client.post(
                "/admin/pharmacies/medicineorder/",
                {"action": action, "_selected_action": [str(order.pk)]},
            )
        response = self.client.post(
            f"/admin/pharmacies/medicineorder/{order.pk}/change/", {"pharmacy_note": "x"}
        )
        self.assertEqual(response.status_code, 403)
        order.refresh_from_db()
        self.assertEqual((order.status, order.pharmacy_note), ("requested", ""))

    def test_only_the_note_can_be_edited(self):
        order = add_order(self.patient, self.pharmacy)
        url = f"/admin/pharmacies/medicineorder/{order.pk}/change/"
        response = self.client.post(
            url, {"pharmacy_note": "20,000 UGX", "status": "completed", "items": "[]"}
        )
        self.assertEqual(response.status_code, 302)
        order.refresh_from_db()
        self.assertEqual(
            (order.pharmacy_note, order.status, order.items),
            ("20,000 UGX", "requested", ["Metformin"]),
        )
        self.assertEqual(self.client.post(url, {"pharmacy_note": "x" * 301}).status_code, 200)
        order.refresh_from_db()
        self.assertEqual(order.pharmacy_note, "20,000 UGX")
        self.assertEqual(self.client.get("/admin/pharmacies/medicineorder/add/").status_code, 403)

    def test_saving_the_note_does_not_undo_a_cancellation(self):
        order = add_order(self.patient, self.pharmacy)
        MedicineOrder.objects.update(status=Status.CANCELLED)
        order.pharmacy_note = "Ready soon"
        MedicineOrderAdmin(MedicineOrder, admin.site).save_model(
            None, order, mock.Mock(changed_data=["pharmacy_note"]), True
        )
        order.refresh_from_db()
        self.assertEqual((order.status, order.pharmacy_note), ("cancelled", "Ready soon"))

    def test_photo(self):
        order = add_order(self.patient, self.pharmacy)
        page = f"/admin/pharmacies/medicineorder/{order.pk}/change/"
        self.assertContains(self.client.get(page), f'src="{self.photo_url(order)}"')
        response = self.client.get(self.photo_url(order))
        self.assertEqual((response.status_code, response.content), (200, JPEG))
        self.assertEqual(response["Content-Type"], "image/jpeg")
        self.assertEqual(response["X-Content-Type-Options"], "nosniff")
        self.assertIn("private", response["Cache-Control"])
        self.assertIn("no-store", response["Cache-Control"])

        self.act("decline", order)
        self.assertEqual(self.client.get(self.photo_url(order)).status_code, 404)
        page = self.client.get(page)
        self.assertContains(page, "Deleted, because the order is over.")
        self.assertNotContains(page, "/photo/")

    def test_the_pharmacy_sees_what_it_is_for_and_nothing_from_the_medical_file(self):
        order = add_order(self.patient, self.pharmacy, items=[], reason="Diabetes")
        add_medical_file(self.patient)
        page = f"/admin/pharmacies/medicineorder/{order.pk}/change/"
        self.assertContains(self.client.get(page), "Diabetes")
        for url in (page, "/admin/pharmacies/medicineorder/"):
            for secret in MEDICAL_FILE_SECRETS:
                self.assertNotContains(self.client.get(url), secret)

    def test_photo_needs_the_permission(self):
        order = add_order(self.patient, self.pharmacy)
        self.allow("view_pharmacy", "change_pharmacy")
        self.assertEqual(self.client.get(self.photo_url(order)).status_code, 403)
        self.allow("view_medicineorder")
        self.assertEqual(self.client.get(self.photo_url(order)).status_code, 200)
        # A patient's own token or sign-in does not open it, and neither does no sign-in.
        self.client.force_login(self.patient)
        for client in (self.client, client_for(self.patient), self.client_class()):
            response = client.get(self.photo_url(order))
            self.assertEqual(response.status_code, 302)
            self.assertIn("/admin/login/", response["Location"])

    def test_pages_open(self):
        self.allow("view_medicineorder", "add_pharmacy", "change_pharmacy")
        add_order(self.patient, self.pharmacy)
        for url in (
            "medicineorder/",
            "medicineorder/?status__exact=requested",
            "medicineorder/?q=ann",
            "pharmacy/",
            "pharmacy/?accepts_orders__exact=1&q=acacia",
            f"pharmacy/{self.pharmacy.pk}/change/",
            "pharmacy/add/",
        ):
            with self.subTest(url=url):
                self.assertEqual(self.client.get(f"/admin/pharmacies/{url}").status_code, 200)
        self.assertFalse(admin.site.is_registered(PrescriptionPhoto))

    def test_a_pharmacy_is_edited_but_not_its_osm_id(self):
        self.allow("change_pharmacy")
        imported = make_pharmacy("Imported", accepts_orders=False, osm_id="node/1")
        response = self.client.post(
            f"/admin/pharmacies/pharmacy/{imported.pk}/change/",
            {
                "name": "Imported",
                "latitude": "0.33",
                "longitude": "32.58",
                "accepts_orders": "on",
                "is_active": "on",
                "osm_id": "node/2",
            },
        )
        self.assertEqual(response.status_code, 302)
        imported.refresh_from_db()
        self.assertEqual((imported.accepts_orders, imported.osm_id), (True, "node/1"))


@fast_passwords
@override_settings(DEBUG=True)
class SeedDemoTests(TestCase):
    def test_demo_pharmacies_and_no_order(self):
        def everything():
            return list(Pharmacy.objects.values())

        call_command("seed_demo", stdout=StringIO())
        first = everything()
        self.assertEqual(len(first), 6)
        for row in first:
            self.assertTrue(row["name"].startswith("Demo Pharmacy "))
            self.assertTrue(row["phone"].startswith("+256 000 "))
            self.assertTrue(row["accepts_orders"] and row["is_active"])
            self.assertTrue(0.31 <= row["latitude"] <= 0.36 and 32.56 <= row["longitude"] <= 32.62)
        self.assertEqual({row["delivers"] for row in first}, {True, False})
        call_command("seed_demo", stdout=StringIO())
        self.assertEqual(everything(), first)
        self.assertEqual(MedicineOrder.objects.count(), 0)


def node(number=1, lat=0.33, lon=32.58, **tags):
    return {"type": "node", "id": number, "lat": lat, "lon": lon, "tags": {"name": "Real", **tags}}


class ImportTests(TestCase):
    def run_import(self, answer, *args):
        """Runs the command against a pretend OpenStreetMap; returns what it printed."""
        if not isinstance(answer, bytes | Exception):
            answer = json.dumps({"elements": answer}).encode()
        sent = {"side_effect": answer} if isinstance(answer, Exception) else {
            "return_value": BytesIO(answer)
        }
        out = StringIO()
        with mock.patch(
            "pharmacies.management.commands.import_pharmacies.urlopen", **sent
        ) as self.urlopen:
            call_command("import_pharmacies", *(args or ("0.33", "32.58")), stdout=out)
        return out.getvalue()

    def test_request(self):
        self.run_import([], "33.5731", "-7.5898", "--km", "2.5")
        request = self.urlopen.call_args.args[0]
        self.assertGreater(self.urlopen.call_args.kwargs["timeout"], 0)
        self.assertEqual(request.full_url, "https://overpass-api.de/api/interpreter")
        self.assertEqual(request.header_items(), [("User-agent", "pharmacy-import/1.0")])
        self.assertEqual(
            parse_qs(request.data.decode()),
            {
                "data": [
                    '[out:json][timeout:60];nwr["amenity"="pharmacy"]'
                    "(around:2500,33.573100,-7.589800);out center tags;"
                ]
            },
        )
        self.run_import([])
        self.assertIn("around%3A10000%2C", self.urlopen.call_args.args[0].data.decode())

    def test_adds_pharmacies_that_do_not_take_orders(self):
        way = {
            "type": "way",
            "id": 2,
            "center": {"lat": 0.34, "lon": 32.59},
            "tags": {
                "name:en": "English",
                "name:fr": "Français",
                "addr:full": "Whole address",
                "addr:street": "Road",
                "contact:phone": "+256 2",
            },
        }
        details = {
            "addr:housenumber": "7",
            "addr:street": "Road",
            "addr:city": "Kampala",
            "phone": "+256 1; +256 3",
        }
        out = self.run_import([node(**details), way])
        self.assertEqual(
            out, "Pharmacies added: 2, updated: 0\nData © OpenStreetMap contributors (ODbL)\n"
        )
        fields = ("name", "address", "city", "phone", "latitude", "longitude")
        flags = ("accepts_orders", "delivers", "is_active")
        self.assertEqual(
            list(Pharmacy.objects.order_by("osm_id").values_list("osm_id", *fields, *flags)),
            [
                ("node/1", "Real", "7 Road", "Kampala", "+256 1", 0.33, 32.58, False, False, True),
                (
                    "way/2", "Français", "Whole address", "", "+256 2", 0.34, 32.59,
                    False, False, True,
                ),
            ],
        )

    def test_again_updates_the_details_and_keeps_your_choices(self):
        make_pharmacy("By hand")
        chosen = {"accepts_orders": True, "delivers": True, "is_active": False}
        known = make_pharmacy("Old name", osm_id="node/1", phone="1", **chosen)
        out = self.run_import([node(name="New name", lat=0.35), node(2)])
        self.assertIn("added: 1, updated: 1", out)
        self.assertEqual(Pharmacy.objects.count(), 3)
        known.refresh_from_db()
        self.assertEqual((known.name, known.phone, known.latitude), ("New name", "", 0.35))
        self.assertEqual({name: getattr(known, name) for name in chosen}, chosen)

    def test_skips_what_it_cannot_use(self):
        self.run_import(
            [
                None,
                "node",
                {"type": "node", "id": 1, "lat": 0, "lon": 0},
                {"type": "node", "id": 1, "tags": {"name": "No place"}},
                {"type": "way", "id": 1, "tags": {"name": "No centre"}},
                {**node(), "type": "area"},
                {**node(), "id": "1"},
                {**node(), "id": None},
                node(name=""),
                node(name=" \x00\n"),
                node(lat=90.1),
                node(lon=-180.1),
                node(lat="0.33"),
                node(lat=float("nan")),
                node(lat=float("inf")),
                node(7),
            ]
        )
        self.assertEqual(list(Pharmacy.objects.values_list("osm_id", flat=True)), ["node/7"])

    def test_cleans_and_shortens_the_text(self):
        tags = {"addr:full": "y" * 500, "addr:city": "z" * 500, "phone": "1" * 33}
        self.run_import([node(name=" A\x00\n\ud800 B " + "x" * 500, **tags)])
        pharmacy = Pharmacy.objects.get()
        self.assertEqual(pharmacy.name, "A B " + "x" * 146)
        self.assertEqual((pharmacy.address, pharmacy.city), ("y" * 200, "z" * 100))
        self.assertEqual(pharmacy.phone, "")

    def test_a_failure_is_a_clear_error_and_changes_nothing(self):
        for answer in (
            URLError("no route"),
            TimeoutError("timed out"),
            IncompleteRead(b""),
            b"<html>Busy</html>",
            b"\xff\xfe\xfa",
            b"[]",
            b"{}",
            b'{"elements": null}',
            b'{"elements": [], "remark": "runtime error: Query timed out in \\"query\\""}',
        ):
            with self.subTest(answer=answer), self.assertRaisesMessage(CommandError, "OpenStreetMap"):
                self.run_import(answer)
        self.assertEqual(Pharmacy.objects.count(), 0)

    def test_bad_arguments_send_nothing(self):
        for args in (
            ("91", "0"),
            ("0", "-181"),
            ("nan", "0"),
            ("north", "0"),
            ("0",),
            ("0", "0", "--km", "0"),
            ("0", "0", "--km", "-1"),
            ("0", "0", "--km", "51"),
            ("0", "0", "--km", "nan"),
        ):
            with self.subTest(args=args), self.assertRaises(CommandError):
                self.run_import([], *args)
            self.urlopen.assert_not_called()
