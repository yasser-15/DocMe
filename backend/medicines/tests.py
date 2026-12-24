import threading
from datetime import UTC, date, datetime, timedelta
from io import StringIO

from django.contrib import admin
from django.core.management import call_command
from django.db import IntegrityError, connection, transaction
from django.test import TestCase, TransactionTestCase, override_settings
from django.utils import timezone

from accounts.models import User
from care.management.commands.seed_demo import DEMO_EMAIL
from docme.testing import MONDAY, client_for, fast_passwords, freeze, iso, make_user

from .models import DoseLog, Medicine

TODAY = MONDAY.date()
DAY = timedelta(days=1)


def add_medicine(patient, name="Metformin", times=("08:00", "20:00"), **fields):
    return patient.medicines.create(
        name=name, times=list(times), **{"started_at": MONDAY - 10 * DAY, **fields}
    )


def add_dose(medicine, day=TODAY, time="08:00", skipped=False):
    return medicine.doses.create(day=day, time=time, skipped=skipped, logged_at=MONDAY)


class FrozenTestCase(TestCase):
    """The clock stands at Monday 4 January 2027, 06:00 UTC."""

    def setUp(self):
        self.set_clock(MONDAY)
        self.ann = make_user()
        self.client = client_for(self.ann)
        self.bob = make_user("bob@example.com", full_name="Bob")
        self.bob_client = client_for(self.bob)

    def set_clock(self, moment):
        patcher = freeze(moment)
        patcher.start()
        self.addCleanup(patcher.stop)

    def rows(self, url, client=None, **query):
        response = (client or self.client).get(url, query)
        self.assertEqual(response.status_code, 200, response.content)
        return response.json()["results"]


@fast_passwords
class MedicineTests(FrozenTestCase):
    good = {"name": "Metformin", "times": ["08:00"]}

    def add(self, **fields):
        return self.client.post("/api/medicines/", {**self.good, **fields})

    def test_adds_a_medicine_that_starts_now(self):
        response = self.add(
            strength="500 mg", dosage="1 tablet, with food", times=["20:00", "00:00", "08:00", "23:59"]
        )
        self.assertEqual(response.status_code, 201)
        medicine = Medicine.objects.get()
        self.assertEqual(medicine.patient, self.ann)
        self.assertEqual(
            response.json(),
            {
                "id": str(medicine.pk),
                "name": "Metformin",
                "strength": "500 mg",
                "dosage": "1 tablet, with food",
                "times": ["00:00", "08:00", "20:00", "23:59"],
                "started_at": "2027-01-04T06:00:00Z",
                "stopped_at": None,
                "created_at": iso(medicine.created_at),
            },
        )
        self.assertEqual(self.rows("/api/medicines/"), [response.json()])

    def test_strength_and_dosage_are_optional(self):
        body = self.add().json()
        self.assertEqual((body["strength"], body["dosage"]), ("", ""))
        self.assertEqual(self.add(strength="", dosage="").status_code, 201)

    def test_owner_and_dates_cannot_be_chosen(self):
        response = self.add(
            patient=str(self.bob.pk),
            patient_id=str(self.bob.pk),
            started_at="2020-01-01T00:00:00Z",
            stopped_at="2020-01-01T00:00:00Z",
        )
        self.assertEqual(response.status_code, 201)
        medicine = Medicine.objects.get()
        self.assertEqual(
            (medicine.patient, medicine.started_at, medicine.stopped_at), (self.ann, MONDAY, None)
        )

    def test_bad_input_is_a_400(self):
        for field, value in (
            ("name", ""),
            ("name", "  "),
            ("name", None),
            ("name", "x" * 101),
            ("name", "a\x00"),
            ("strength", "x" * 51),
            ("strength", None),
            ("dosage", "x" * 101),
            ("times", None),
            ("times", []),
            ("times", "08:00"),
            ("times", {"08:00": True}),
            ("times", ["8:00"]),
            ("times", ["24:00"]),
            ("times", ["08:60"]),
            ("times", ["08:00:00"]),
            ("times", [" 08:00"]),
            ("times", ["08:00\n"]),
            ("times", ["٠٨:٠٠"]),
            ("times", ["08:00", ""]),
            ("times", ["08:00", 800]),
            ("times", ["08:00", None]),
            ("times", [["08:00"]]),
            ("times", ["08:00", "20:00", "08:00"]),
            ("times", [f"{hour:02}:00" for hour in range(13)]),
        ):
            with self.subTest(field=field, value=value):
                response = self.add(**{field: value})
                self.assertEqual(response.status_code, 400)
                self.assertEqual(list(response.json()), [field])
                self.assertIsInstance(response.json()[field][0], str)
        self.assertEqual(self.client.post("/api/medicines/", []).status_code, 400)
        self.assertEqual(set(self.client.post("/api/medicines/", {}).json()), {"name", "times"})
        self.assertEqual(Medicine.objects.count(), 0)

    def test_longest_allowed_values(self):
        times = [f"{hour:02}:00" for hour in range(12)]
        response = self.add(name="x" * 100, strength="x" * 50, dosage="x" * 100, times=times)
        self.assertEqual(response.status_code, 201)
        self.assertEqual(response.json()["times"], times)

    def test_at_most_100_for_each_patient(self):
        for number in range(99):
            add_medicine(self.ann, f"Medicine {number}", stopped_at=MONDAY)
        add_medicine(self.bob)
        self.assertEqual(self.add().status_code, 201)
        response = self.add()
        self.assertEqual(response.status_code, 400)
        self.assertEqual(
            response.json(), {"non_field_errors": ["You can keep at most 100 medicines."]}
        )
        self.assertEqual(self.ann.medicines.count(), 100)
        self.assertEqual(self.bob_client.post("/api/medicines/", self.good).status_code, 201)

    def test_lists_only_your_own_by_name_with_stopped_ones(self):
        add_medicine(self.ann, "Metformin")
        add_medicine(self.ann, "aspirin", stopped_at=MONDAY)
        add_medicine(self.ann, "Bisoprolol")
        add_medicine(self.bob, "Codeine")
        rows = self.rows("/api/medicines/")
        self.assertEqual([row["name"] for row in rows], ["aspirin", "Bisoprolol", "Metformin"])
        self.assertEqual([row["stopped_at"] for row in rows], [iso(MONDAY), None, None])
        self.assertEqual(
            [row["name"] for row in self.rows("/api/medicines/", self.bob_client)], ["Codeine"]
        )

    def test_stop_once(self):
        medicine = add_medicine(self.ann)
        response = self.client.post(f"/api/medicines/{medicine.pk}/stop/")
        self.assertEqual(response.status_code, 200)
        self.assertEqual(
            (response.json()["id"], response.json()["stopped_at"]), (str(medicine.pk), iso(MONDAY))
        )
        self.set_clock(MONDAY + DAY)
        response = self.client.post(f"/api/medicines/{medicine.pk}/stop/")
        self.assertEqual(response.status_code, 409)
        self.assertEqual(response.json(), {"detail": "This medicine is already stopped."})
        medicine.refresh_from_db()
        self.assertEqual(medicine.stopped_at, MONDAY)

    def test_delete_takes_its_logs_and_nothing_else(self):
        medicine, other = add_medicine(self.ann), add_medicine(self.ann, "Other")
        add_dose(medicine)
        kept = add_dose(other)
        response = self.client.delete(f"/api/medicines/{medicine.pk}/")
        self.assertEqual((response.status_code, response.content), (204, b""))
        self.assertEqual(list(Medicine.objects.all()), [other])
        self.assertEqual(list(DoseLog.objects.all()), [kept])
        self.assertEqual(self.client.delete(f"/api/medicines/{medicine.pk}/").status_code, 404)


@fast_passwords
class DoseTests(FrozenTestCase):
    def setUp(self):
        super().setUp()
        self.medicine = add_medicine(self.ann)

    def url(self, day=TODAY, time="08:00", medicine=None):
        return f"/api/medicines/{(medicine or self.medicine).pk}/doses/{day}/{time}/"

    def log(self, skipped=False, **where):
        return self.client.put(self.url(**where), {"skipped": skipped})

    def test_log_retry_and_correct(self):
        row = {
            "medicine_id": str(self.medicine.pk),
            "day": "2027-01-04",
            "time": "08:00",
            "skipped": False,
            "logged_at": "2027-01-04T06:00:00Z",
        }
        for _ in range(2):
            response = self.log()
            self.assertEqual(response.status_code, 200)
            self.assertEqual(response.json(), row)
        self.set_clock(MONDAY + timedelta(hours=1))
        corrected = {**row, "skipped": True, "logged_at": "2027-01-04T07:00:00Z"}
        self.assertEqual(self.log(skipped=True).json(), corrected)
        self.assertEqual(self.rows("/api/doses/"), [corrected])

    def test_skipped_is_required(self):
        for body in ({}, {"skipped": None}, {"skipped": "maybe"}, {"skipped": []}):
            with self.subTest(body=body):
                response = self.client.put(self.url(), body)
                self.assertEqual(response.status_code, 400)
                self.assertEqual(list(response.json()), ["skipped"])
        self.assertEqual(self.client.put(self.url(), []).status_code, 400)
        self.assertEqual(DoseLog.objects.count(), 0)

    def test_a_time_that_is_not_on_the_schedule_is_a_404(self):
        self.assertEqual(self.log(time="08:01").status_code, 404)
        self.assertEqual(self.log(time="20:00").status_code, 200)

    def test_malformed_day_or_time_is_a_json_404(self):
        for where in (
            {"day": "2027-02-30"},
            {"day": "0000-01-01"},
            {"day": "2027-1-4"},
            {"day": "20270104"},
            {"day": "today"},
            {"day": "٢٠٢٧-٠١-٠٤"},
            {"time": "8:00"},
            {"time": "24:00"},
            {"time": "08:00:00"},
            {"time": "08:00%0A"},
            {"time": "noon"},
        ):
            for method in ("put", "delete"):
                with self.subTest(where=where, method=method):
                    response = getattr(self.client, method)(self.url(**where), {"skipped": False})
                    self.assertEqual(response.status_code, 404)
                    self.assertIn("detail", response.json())

    def test_days_allowed(self):
        self.medicine.started_at = MONDAY - 10 * DAY
        self.medicine.save()
        stopped = add_medicine(self.ann, "Stopped", stopped_at=MONDAY - 5 * DAY)
        for medicine, day, expected in (
            (self.medicine, TODAY + DAY, 200),
            (self.medicine, TODAY + 2 * DAY, 400),
            (self.medicine, date.max, 400),
            (self.medicine, TODAY - 11 * DAY, 200),
            (self.medicine, TODAY - 12 * DAY, 400),
            (self.medicine, date.min, 400),
            (stopped, TODAY - 4 * DAY, 200),
            (stopped, TODAY - 3 * DAY, 400),
        ):
            with self.subTest(medicine=medicine.name, day=day):
                response = self.log(medicine=medicine, day=day)
                self.assertEqual(response.status_code, expected)
                if expected == 400:
                    self.assertEqual(list(response.json()), ["day"])

    def test_the_day_limits_use_the_utc_date(self):
        # 23:30 UTC on Monday is already Tuesday in Kampala.
        self.set_clock(datetime(2027, 1, 4, 23, 30, tzinfo=UTC))
        self.assertEqual(self.log(day="2027-01-05").status_code, 200)
        self.assertEqual(self.log(day="2027-01-06").status_code, 400)

    def test_delete_is_safe_to_repeat(self):
        add_dose(self.medicine)
        kept = add_dose(self.medicine, time="20:00")
        for _ in range(2):
            response = self.client.delete(self.url())
            self.assertEqual((response.status_code, response.content), (204, b""))
        self.assertEqual(list(DoseLog.objects.all()), [kept])

    def test_list_is_your_own_oldest_first(self):
        other = add_medicine(self.ann, "Other", times=["13:00"], stopped_at=MONDAY)
        add_dose(self.medicine, TODAY, "08:00")
        add_dose(self.medicine, TODAY - DAY, "20:00")
        add_dose(other, TODAY - DAY, "13:00", skipped=True)
        add_dose(add_medicine(self.bob))
        self.assertEqual(
            [
                (row["medicine_id"], row["day"], row["time"], row["skipped"])
                for row in self.rows("/api/doses/")
            ],
            [
                (str(other.pk), "2027-01-03", "13:00", True),
                (str(self.medicine.pk), "2027-01-03", "20:00", False),
                (str(self.medicine.pk), "2027-01-04", "08:00", False),
            ],
        )

    def test_since(self):
        for days in (0, 30, 31, 366, 367):
            add_dose(self.medicine, TODAY - days * DAY)
        self.assertEqual(len(self.rows("/api/doses/")), 2)
        self.assertEqual(len(self.rows("/api/doses/", since=TODAY - 31 * DAY)), 3)
        self.assertEqual(len(self.rows("/api/doses/", since=TODAY - 366 * DAY)), 4)
        # An empty value counts as not given.
        self.assertEqual(len(self.rows("/api/doses/", since="")), 2)
        self.assertEqual(self.rows("/api/doses/", since=TODAY + DAY), [])
        for since in (TODAY - 367 * DAY, "0001-01-01", "2027-02-30", "soon"):
            with self.subTest(since=since):
                response = self.client.get("/api/doses/", {"since": since})
                self.assertEqual(response.status_code, 400)
                self.assertEqual(list(response.json()), ["since"])

    def test_lists_use_the_same_number_of_queries_for_any_length(self):
        for number in range(3):
            add_dose(add_medicine(self.ann, f"Medicine {number}"))
        for url in ("/api/medicines/", "/api/doses/"):
            # Two for the token, one for the rows.
            with self.subTest(url=url), self.assertNumQueries(3):
                self.assertGreaterEqual(len(self.rows(url)), 3)

    def test_the_database_refuses_a_second_log_for_one_dose(self):
        add_dose(self.medicine)
        with self.assertRaises(IntegrityError), transaction.atomic():
            add_dose(self.medicine)


@fast_passwords
class PrivacyTests(FrozenTestCase):
    def setUp(self):
        super().setUp()
        self.medicine = add_medicine(self.ann)
        self.dose = add_dose(self.medicine)

    def test_someone_elses_medicine_looks_missing(self):
        self.assertEqual(self.rows("/api/medicines/", self.bob_client), [])
        self.assertEqual(self.rows("/api/doses/", self.bob_client), [])
        for method, path in (
            ("delete", ""),
            ("post", "stop/"),
            ("put", "doses/2027-01-04/08:00/"),
            ("put", "doses/2027-01-04/20:00/"),
            ("delete", "doses/2027-01-04/08:00/"),
        ):
            with self.subTest(method=method, path=path):
                send = getattr(self.bob_client, method)
                theirs = send(f"/api/medicines/{self.medicine.pk}/{path}", {"skipped": True})
                missing = send(f"/api/medicines/{self.ann.pk}/{path}", {"skipped": True})
                self.assertEqual((theirs.status_code, missing.status_code), (404, 404))
                self.assertEqual(theirs.json(), missing.json())
        self.medicine.refresh_from_db()
        self.assertIsNone(self.medicine.stopped_at)
        self.assertEqual(list(DoseLog.objects.values_list("pk", "skipped")), [(self.dose.pk, False)])

    def test_the_admin_site_does_not_show_medicines(self):
        self.assertFalse(admin.site.is_registered(Medicine))
        self.assertFalse(admin.site.is_registered(DoseLog))
        self.client.force_login(make_user("root@example.com", is_staff=True, is_superuser=True))
        # This page lists everything that would be deleted with the user.
        response = self.client.get(f"/admin/accounts/user/{self.ann.pk}/delete/")
        self.assertContains(response, "ann@example.com")
        self.assertNotContains(response, "Metformin")


@fast_passwords
class SimultaneousTests(TransactionTestCase):
    """Real threads with their own database connections."""

    def race(self, *requests):
        barrier = threading.Barrier(len(requests), timeout=30)
        answers = []

        def send(client, method, url, body):
            try:
                barrier.wait()
                answers.append(getattr(client, method)(url, body).status_code)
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
        self.user = make_user()
        self.phone, self.tablet = client_for(self.user), client_for(self.user)

    def test_the_same_dose_twice_at_once(self):
        medicine = add_medicine(self.user, started_at=timezone.now())
        url = f"/api/medicines/{medicine.pk}/doses/{timezone.now().date()}/08:00/"
        for _ in range(5):
            DoseLog.objects.all().delete()
            request = ("put", url, {"skipped": False})
            answers = self.race((self.phone, *request), (self.tablet, *request))
            self.assertEqual(answers, [200, 200])
            self.assertEqual(DoseLog.objects.count(), 1)

    def test_the_last_free_place_goes_to_one_request(self):
        for number in range(99):
            add_medicine(self.user, f"Medicine {number}")
        request = ("post", "/api/medicines/", {"name": "Last", "times": ["08:00"]})
        for _ in range(3):
            self.user.medicines.filter(name="Last").delete()
            answers = self.race((self.phone, *request), (self.tablet, *request))
            self.assertEqual(answers, [201, 400])
            self.assertEqual(self.user.medicines.count(), 100)


@fast_passwords
@override_settings(DEBUG=True)
class SeedDemoTests(FrozenTestCase):
    def seed(self):
        call_command("seed_demo", stdout=StringIO())
        return User.objects.get(email=DEMO_EMAIL)

    def test_demo_medicines(self):
        demo = self.seed()
        client = client_for(demo)
        medicines = self.rows("/api/medicines/", client)
        self.assertEqual(
            [(row["name"], row["strength"], row["dosage"], row["times"]) for row in medicines],
            [
                ("Amlodipine", "5 mg", "1 tablet", ["13:00"]),
                ("Atorvastatin", "20 mg", "1 tablet", ["21:00"]),
                ("Metformin", "500 mg", "1 tablet, with food", ["08:00", "20:00"]),
            ],
        )
        doses = self.rows("/api/doses/", client)
        self.assertEqual((doses[0]["day"], doses[-1]["day"]), ("2026-12-05", "2027-01-03"))
        counts = {}
        for row in medicines:
            self.assertEqual(row["started_at"], "2026-12-05T04:00:00Z")
            mine = [dose for dose in doses if dose["medicine_id"] == row["id"]]
            self.assertLessEqual({dose["time"] for dose in mine}, set(row["times"]))
            skipped = sum(dose["skipped"] for dose in mine)
            due = 30 * len(row["times"])
            counts[row["name"]] = (len(mine) - skipped, skipped, due - len(mine))
        # Taken, skipped, not logged: 95%, 80% and 67% taken.
        self.assertEqual(
            counts,
            {"Metformin": (57, 2, 1), "Amlodipine": (24, 3, 3), "Atorvastatin": (20, 4, 6)},
        )

    def test_running_twice_changes_nothing(self):
        def everything():
            return list(Medicine.objects.values()), list(DoseLog.objects.values())

        self.seed()
        first = everything()
        self.set_clock(MONDAY + 3 * DAY)
        self.seed()
        self.assertEqual(everything(), first)

    def test_leaves_a_patient_with_medicines_alone(self):
        demo = make_user(DEMO_EMAIL)
        own = add_medicine(demo, "Own", stopped_at=MONDAY)
        self.seed()
        self.assertEqual(list(demo.medicines.all()), [own])
        self.assertEqual(DoseLog.objects.count(), 0)
