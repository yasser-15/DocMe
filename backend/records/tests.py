import threading
from io import StringIO

from django.contrib import admin
from django.core.management import call_command
from django.db import connection
from django.test import TestCase, TransactionTestCase, override_settings

from care.management.commands.seed_demo import DEMO_EMAIL
from docme.testing import MONDAY, CleanCacheMixin, client_for, fast_passwords, freeze, iso, make_user

from .models import HistoryEntry, MedicalFile
from .views import MAX_HISTORY, MedicalFileThrottle

FILE = "/api/record/file/"
HISTORY = "/api/record/history/"

# The specimen card on cnie.ma, not a real person.
CARD = {
    "country": "MAR",
    "id_number": "U1234567",
    "surname": "EL ALAMI",
    "given_names": "ZAINEB",
    "birth_date": "1983-12-05",
    "sex": "F",
    "birth_place": "OUARZAZATE",
    "address": "NUM 370 LOT ESSALAM AV MOULAY YOUSSEF OUJDA",
    "father_name": "LARBI BEN MOHAMMED",
    "mother_name": "SARA BENT M'BAREK",
    "card_expires_on": "2029-07-22",
}


class RecordTestCase(CleanCacheMixin, TestCase):
    """The clock stands at Monday 4 January 2027, 06:00 UTC."""

    def setUp(self):
        super().setUp()
        patcher = freeze(MONDAY)
        patcher.start()
        self.addCleanup(patcher.stop)
        self.ann = make_user()
        self.client = client_for(self.ann)
        self.bob = make_user("bob@example.com", full_name="Bob")
        self.bob_client = client_for(self.bob)

    def save(self, client=None, **changes):
        return (client or self.client).put(FILE, {**CARD, **changes})

    def add(self, client=None, **changes):
        entry = {"kind": "allergy", "title": "Penicillin", **changes}
        return (client or self.client).post(HISTORY, entry)

    def record(self, client=None):
        response = (client or self.client).get("/api/record/")
        self.assertEqual(response.status_code, 200)
        return response.json()


@fast_passwords
class MedicalFileTests(RecordTestCase):
    def test_there_is_no_file_until_the_patient_adds_their_card(self):
        self.assertEqual(self.record(), {"file": None, "history": []})

    def test_the_card_creates_the_file(self):
        response = self.save()
        self.assertEqual(response.status_code, 201)
        file = MedicalFile.objects.get()
        self.assertEqual(file.patient, self.ann)
        self.assertEqual(response.json(), {**CARD, "created_at": iso(file.created_at)})
        self.assertEqual(self.record()["file"], response.json())

    def test_saving_again_corrects_the_same_file(self):
        self.save()
        response = self.save(id_number="U7654321", address="")
        self.assertEqual(response.status_code, 200)
        file = MedicalFile.objects.get()
        self.assertEqual((file.id_number, file.address), ("U7654321", ""))

    def test_only_what_identifies_the_patient_is_required(self):
        required = ["country", "id_number", "surname", "given_names", "birth_date"]
        for name in required:
            with self.subTest(name):
                self.assertEqual(self.save(**{name: ""}).status_code, 400)
        response = self.client.put(FILE, {name: CARD[name] for name in required})
        self.assertEqual(response.status_code, 201)

    def test_the_number_is_the_same_however_it_is_typed(self):
        self.assertEqual(self.save(country="mar", id_number=" u 123-4567 ").json()["id_number"], "U1234567")
        self.assertEqual(self.save(self.bob_client).status_code, 409)

    def test_refuses_what_cannot_be_on_a_card(self):
        for changes in (
            {"country": "MOROCCO"},
            {"country": "M1"},
            {"id_number": "U12"},
            {"id_number": "U" * 21},
            {"id_number": "U123456é"},
            {"id_number": "U1234567\n<b>"},
            {"id_number": 5},
            {"id_number": None},
            {"birth_date": "05/12/1983"},
            {"birth_date": "1899-12-31"},
            {"birth_date": "2027-01-06"},
            {"sex": "female"},
            {"card_expires_on": "soon"},
        ):
            with self.subTest(changes):
                response = self.save(**changes)
                self.assertEqual(response.status_code, 400, response.content)
        for body in ([], "x", None):
            with self.subTest(body):
                self.assertEqual(self.client.put(FILE, body).status_code, 400)
        self.assertFalse(MedicalFile.objects.exists())

    def test_a_child_born_today_can_have_a_file(self):
        # It is already the 5th in some places.
        self.assertEqual(self.save(birth_date="2027-01-05").status_code, 201)

    def test_a_number_belongs_to_one_account(self):
        self.save()
        response = self.save(self.bob_client, surname="BOB")
        self.assertEqual(response.status_code, 409)
        # Nothing about the owner.
        self.assertNotIn("ALAMI", response.content.decode())
        self.assertIsNone(self.record(self.bob_client)["file"])
        self.assertEqual(MedicalFile.objects.get().surname, "EL ALAMI")

    def test_changing_to_a_number_in_use_keeps_the_old_file(self):
        self.save()
        self.save(self.bob_client, id_number="AB99999")
        self.assertEqual(self.save(self.bob_client).status_code, 409)
        self.assertEqual(self.record(self.bob_client)["file"]["id_number"], "AB99999")

    def test_the_same_number_in_another_country_is_someone_else(self):
        self.save()
        self.assertEqual(self.save(self.bob_client, country="FRA").status_code, 201)

    def test_nobody_can_try_many_numbers(self):
        limit = MedicalFileThrottle().num_requests
        for i in range(limit):
            self.assertNotEqual(self.save(id_number=f"U{i:07}").status_code, 429)
        self.assertEqual(self.save().status_code, 429)
        self.assertEqual(self.save(self.bob_client).status_code, 201)
        self.assertEqual(self.client.delete(FILE).status_code, 204)

    def test_removing_the_card_keeps_the_rest_and_frees_the_number(self):
        self.save()
        self.add()
        self.ann.medicines.create(name="Metformin", times=["08:00"], started_at=MONDAY)
        self.assertEqual(self.bob_client.delete(FILE).status_code, 204)
        self.assertIsNotNone(self.record()["file"])

        self.assertEqual(self.client.delete(FILE).status_code, 204)
        record = self.record()
        self.assertIsNone(record["file"])
        self.assertEqual(len(record["history"]), 1)
        self.assertEqual(self.ann.medicines.count(), 1)
        self.assertEqual(self.save(self.bob_client).status_code, 201)


@fast_passwords
class HistoryTests(RecordTestCase):
    def test_adds_an_entry(self):
        response = self.add(notes="Hives", year=2019)
        self.assertEqual(response.status_code, 201)
        entry = HistoryEntry.objects.get()
        self.assertEqual(entry.patient, self.ann)
        self.assertEqual(
            response.json(),
            {
                "id": str(entry.pk),
                "kind": "allergy",
                "title": "Penicillin",
                "notes": "Hives",
                "year": 2019,
                "created_at": iso(entry.created_at),
            },
        )
        self.assertEqual(self.record()["history"], [response.json()])

    def test_every_kind_is_accepted_and_the_newest_comes_first(self):
        for kind, year in (
            ("condition", None),
            ("allergy", 1900),
            ("operation", 2027),
            ("vaccination", 2020),
        ):
            self.assertEqual(self.add(kind=kind, year=year).status_code, 201)
        years = [entry["year"] for entry in self.record()["history"]]
        self.assertEqual(years, [2027, 2020, 1900, None])

    def test_refuses_a_bad_entry(self):
        for changes in (
            {"kind": "mood"},
            {"kind": ""},
            {"title": " "},
            {"title": "x" * 101},
            {"notes": "x" * 501},
            {"year": 1899},
            {"year": 2028},
            {"year": "long ago"},
        ):
            with self.subTest(changes):
                self.assertEqual(self.add(**changes).status_code, 400)
        self.assertFalse(HistoryEntry.objects.exists())

    def test_next_year_counts_once_it_has_begun_somewhere(self):
        with freeze(MONDAY.replace(year=2026, month=12, day=31)):
            self.assertEqual(self.add(year=2027).status_code, 201)
        with freeze(MONDAY.replace(year=2026, month=12, day=30)):
            self.assertEqual(self.add(year=2027).status_code, 400)

    def test_another_patient_cannot_see_or_delete_it(self):
        entry_id = self.add().json()["id"]
        self.assertEqual(self.record(self.bob_client)["history"], [])
        self.assertEqual(self.bob_client.delete(f"{HISTORY}{entry_id}/").status_code, 404)
        self.assertEqual(self.client.delete(f"{HISTORY}{entry_id}/").status_code, 204)
        self.assertEqual(self.client.delete(f"{HISTORY}{entry_id}/").status_code, 404)

    def test_cannot_be_added_for_someone_else(self):
        self.add(patient=str(self.bob.pk), patient_id=str(self.bob.pk))
        self.assertEqual(HistoryEntry.objects.get().patient, self.ann)

    def test_has_a_limit(self):
        HistoryEntry.objects.bulk_create(
            HistoryEntry(patient=self.ann, kind="allergy", title="x") for _ in range(MAX_HISTORY)
        )
        self.assertEqual(self.add().status_code, 400)
        self.assertEqual(self.add(self.bob_client).status_code, 201)


@fast_passwords
class StaffTests(RecordTestCase):
    def test_the_admin_site_does_not_show_records(self):
        self.save()
        self.add()
        self.assertFalse(admin.site.is_registered(MedicalFile))
        self.assertFalse(admin.site.is_registered(HistoryEntry))
        staff = make_user("staff@example.com", is_staff=True, is_superuser=True)
        self.client.logout()
        self.client.force_login(staff)
        response = self.client.get(f"/admin/accounts/user/{self.ann.pk}/delete/")
        self.assertEqual(response.status_code, 200)
        for private in ("U1234567", "ALAMI", "Penicillin"):
            self.assertNotContains(response, private)

    def test_deleting_the_account_deletes_the_record(self):
        self.save()
        self.add()
        self.ann.delete()
        self.assertFalse(MedicalFile.objects.exists())
        self.assertFalse(HistoryEntry.objects.exists())

    @override_settings(DEBUG=True)
    def test_the_demo_patient_has_a_history_and_no_card(self):
        for _ in range(2):
            call_command("seed_demo", stdout=StringIO())
        entries = HistoryEntry.objects.filter(patient__email=DEMO_EMAIL)
        self.assertEqual(entries.count(), 3)
        for entry in entries:
            entry.full_clean()
        self.assertFalse(MedicalFile.objects.exists())


@fast_passwords
class SameTimeTests(CleanCacheMixin, TransactionTestCase):
    def put_together(self, *clients):
        barrier = threading.Barrier(len(clients), timeout=30)
        answers = []

        def send(client):
            try:
                barrier.wait()
                answers.append(client.put(FILE, CARD).status_code)
            except Exception as error:
                answers.append(repr(error))
            finally:
                connection.close()

        threads = [threading.Thread(target=send, args=[client]) for client in clients]
        for thread in threads:
            thread.start()
        for thread in threads:
            thread.join(timeout=60)
        return sorted(answers, key=str)

    def test_two_people_cannot_both_get_a_number(self):
        ann, bob = make_user(), make_user("bob@example.com")
        self.assertEqual(self.put_together(client_for(ann), client_for(bob)), [201, 409])
        self.assertEqual(MedicalFile.objects.count(), 1)

    def test_a_double_tap_makes_one_file(self):
        ann = make_user()
        self.assertEqual(self.put_together(client_for(ann), client_for(ann)), [200, 201])
        self.assertEqual(MedicalFile.objects.count(), 1)
