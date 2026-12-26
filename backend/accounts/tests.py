from datetime import timedelta
from unittest import mock

from django.contrib.auth.hashers import MD5PasswordHasher
from django.db import IntegrityError, transaction
from django.test import TestCase
from django.utils import timezone
from django.utils.dateparse import parse_datetime
from knox.models import AuthToken
from rest_framework.test import APIClient

from docme.testing import PASSWORD, CleanCacheMixin, client_for, fast_passwords, make_user

from .models import User

REGISTRATION = {
    "email": "New.Person@Example.com",
    "password": PASSWORD,
    "full_name": "New Person",
    "country_code": "ug",
}


@fast_passwords
class RegisterTests(CleanCacheMixin, TestCase):
    def register(self, **changes):
        return self.client.post(
            "/api/auth/register/", {**REGISTRATION, **changes}, content_type="application/json"
        )

    def test_registers_and_signs_in(self):
        response = self.register()
        self.assertEqual(response.status_code, 201)
        body = response.json()
        self.assertEqual(set(body), {"user_id", "email", "token", "expires_at"})
        self.assertEqual(body["email"], "new.person@example.com")
        self.assertTrue(body["expires_at"].endswith("Z"))
        self.assertGreater(parse_datetime(body["expires_at"]), timezone.now() + timedelta(days=29))

        client = APIClient()
        client.credentials(HTTP_AUTHORIZATION=f"Bearer {body['token']}")
        profile = client.get("/api/profile/").json()
        self.assertEqual(profile["id"], body["user_id"])
        self.assertEqual(profile["full_name"], "New Person")
        self.assertEqual(profile["country_code"], "UG")
        self.assertEqual(profile["role"], "patient")

    def test_token_and_password_are_not_stored_in_plain_text(self):
        token = self.register().json()["token"]
        stored = AuthToken.objects.get()
        self.assertNotIn(token, stored.digest)
        self.assertLess(len(stored.token_key), len(token) / 2)
        self.assertNotIn(PASSWORD, User.objects.get().password)

    def test_registered_email_is_a_409_in_any_case(self):
        make_user("new.person@example.com")
        response = self.register(email="NEW.PERSON@example.COM")
        self.assertEqual(response.status_code, 409)
        self.assertEqual(response.json(), {"detail": "This email is already registered."})
        self.assertEqual(User.objects.count(), 1)

    def test_staff_cannot_be_chosen(self):
        for role in ("patient", "provider"):
            with self.subTest(role=role):
                email = f"{role}@example.com"
                self.register(email=email, role=role, is_staff=True, is_superuser=True)
                user = User.objects.get(email=email)
                self.assertEqual((user.role, user.is_staff, user.is_superuser), (role, False, False))

    def test_only_patients_and_doctors_can_register(self):
        for role in ("admin", "staff", ""):
            with self.subTest(role=role):
                self.assertEqual(self.register(role=role).status_code, 400)
        self.assertEqual(User.objects.count(), 0)

    def test_password_rules(self):
        for password in ("short1", "password123", "8264019375", "new.person@example.com"):
            with self.subTest(password=password):
                response = self.register(password=password)
                self.assertEqual(response.status_code, 400)
                self.assertEqual(list(response.json()), ["password"])
        self.assertEqual(User.objects.count(), 0)

    def test_bad_input(self):
        for field, value in (
            ("email", "nope"),
            ("email", ""),
            ("email", None),
            ("email", {"a": 1}),
            ("email", "a\x00b@example.com"),
            ("password", ""),
            ("password", "x" * 129),
            ("full_name", "   "),
            ("full_name", "x" * 151),
            ("full_name", "\ud800"),
            ("country_code", "UGA"),
            ("country_code", "U1"),
        ):
            with self.subTest(field=field, value=value):
                response = self.register(**{field: value})
                self.assertEqual(response.status_code, 400)
                self.assertEqual(list(response.json()), [field])
        self.assertEqual(self.client.post("/api/auth/register/").status_code, 415)
        response = APIClient().post("/api/auth/register/", [], format="json")
        self.assertEqual(response.status_code, 400)

    def test_throttled_per_ip(self):
        for _ in range(20):
            self.assertEqual(self.register(email="nope").status_code, 400)
        # A made-up X-Forwarded-For does not get a fresh allowance.
        response = self.client.post(
            "/api/auth/register/",
            REGISTRATION,
            content_type="application/json",
            HTTP_X_FORWARDED_FOR="203.0.113.9",
        )
        self.assertEqual(response.status_code, 429)
        self.assertEqual(
            response.json(), {"detail": "Too many attempts. Please try again in 60 min."}
        )
        self.assertGreater(int(response["Retry-After"]), 3500)


@fast_passwords
class LoginTests(CleanCacheMixin, TestCase):
    def setUp(self):
        super().setUp()
        self.user = make_user("ann@example.com")

    def login(self, email="ann@example.com", password=PASSWORD, **extra):
        return self.client.post(
            "/api/auth/login/",
            {"email": email, "password": password},
            content_type="application/json",
            **extra,
        )

    def test_signs_in_with_any_case_of_the_email(self):
        response = self.login(" ANN@Example.com ")
        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json()["user_id"], str(self.user.pk))
        self.assertEqual(response.json()["email"], "ann@example.com")

    def test_unknown_email_wrong_password_and_inactive_user_look_the_same(self):
        make_user("gone@example.com", is_active=False)
        answers = [
            self.login(password="wrong"),
            self.login("nobody@example.com"),
            self.login("gone@example.com"),
        ]
        for response in answers:
            self.assertEqual(response.status_code, 401)
            self.assertEqual(response.json(), {"detail": "Wrong email or password."})
            self.assertEqual(response["WWW-Authenticate"], "Bearer")

    def test_unknown_email_costs_one_password_hash_like_a_wrong_password(self):
        for email in ("ann@example.com", "nobody@example.com"):
            with self.subTest(email=email), mock.patch.object(
                MD5PasswordHasher, "encode", autospec=True, side_effect=MD5PasswordHasher.encode
            ) as encode:
                self.login(email, "wrong")
                self.assertEqual(encode.call_count, 1)

    def test_an_old_token_does_not_block_signing_in(self):
        response = self.login(HTTP_AUTHORIZATION="Bearer expired")
        self.assertEqual(response.status_code, 200)

    def test_bad_input(self):
        for body in ({}, {"email": "ann@example.com"}, {"email": 5, "password": "x"}, [], "text"):
            with self.subTest(body=body):
                response = APIClient().post("/api/auth/login/", body, format="json")
                self.assertEqual(response.status_code, 400)

    def test_throttled_per_email_from_any_address(self):
        for number in range(10):
            response = self.login(password="wrong", REMOTE_ADDR=f"203.0.113.{number}")
            self.assertEqual(response.status_code, 401)
        response = self.login("ANN@example.com", REMOTE_ADDR="203.0.113.99")
        self.assertEqual(response.status_code, 429)
        self.assertIn("Too many attempts.", response.json()["detail"])
        self.assertEqual(self.login("other@example.com").status_code, 401)

    def test_throttled_per_ip_across_emails(self):
        for number in range(30):
            self.assertEqual(self.login(f"user{number}@example.com").status_code, 401)
        self.assertEqual(self.login("another@example.com").status_code, 429)
        self.assertEqual(self.login("another@example.com", REMOTE_ADDR="203.0.113.1").status_code, 401)


@fast_passwords
class TokenTests(TestCase):
    def setUp(self):
        self.user = make_user()

    def test_logout_ends_only_this_session(self):
        phone, tablet = client_for(self.user), client_for(self.user)
        response = phone.post("/api/auth/logout/")
        self.assertEqual(response.status_code, 204)
        self.assertEqual(response.content, b"")
        self.assertEqual(phone.get("/api/profile/").status_code, 401)
        self.assertEqual(tablet.get("/api/profile/").status_code, 200)

    def test_expired_token_is_rejected(self):
        client = client_for(self.user)
        AuthToken.objects.update(expiry=timezone.now() - timedelta(seconds=1))
        response = client.get("/api/profile/")
        self.assertEqual(response.status_code, 401)
        self.assertEqual(
            response.json(), {"detail": "Your session has ended. Please sign in again."}
        )

    def test_deactivated_user_is_rejected(self):
        client = client_for(self.user)
        User.objects.update(is_active=False)
        self.assertEqual(client.get("/api/profile/").status_code, 401)


@fast_passwords
class ProfileTests(TestCase):
    def setUp(self):
        self.user = make_user(city="Kampala")
        self.other = make_user("bob@example.com", full_name="Bob")
        self.client = client_for(self.user)

    def test_shape(self):
        body = self.client.get("/api/profile/").json()
        created_at = body.pop("created_at")
        self.assertTrue(created_at.endswith("Z"))
        self.assertEqual(
            body,
            {
                "id": str(self.user.pk),
                "role": "patient",
                "full_name": "Ann Example",
                "country_code": "UG",
                "locale": "en",
                "phone": "",
                "city": "Kampala",
                "region": "",
            },
        )

    def test_updates_only_the_writable_fields(self):
        response = self.client.patch(
            "/api/profile/",
            {
                "full_name": "Ann New",
                "phone": "+256 700 000000",
                "city": "",
                "region": "Central",
                "role": "provider",
                "country_code": "KE",
                "locale": "fr",
                "email": "evil@example.com",
                "is_staff": True,
                "id": str(self.other.pk),
            },
        )
        self.assertEqual(response.status_code, 200)
        body = response.json()
        self.assertEqual(body["full_name"], "Ann New")
        self.assertEqual((body["phone"], body["city"], body["region"]), ("+256 700 000000", "", "Central"))
        self.assertEqual((body["role"], body["country_code"], body["locale"]), ("patient", "UG", "en"))
        self.user.refresh_from_db()
        self.assertEqual(self.user.email, "ann@example.com")
        self.assertFalse(self.user.is_staff)
        self.other.refresh_from_db()
        self.assertEqual(self.other.full_name, "Bob")

    def test_bad_input(self):
        for field, value in (("full_name", ""), ("phone", "1" * 33), ("city", None)):
            with self.subTest(field=field):
                response = self.client.patch("/api/profile/", {field: value})
                self.assertEqual(response.status_code, 400)
                self.assertEqual(list(response.json()), [field])

    def test_put_is_not_offered(self):
        self.assertEqual(self.client.put("/api/profile/", {}).status_code, 405)


class UserModelTests(TestCase):
    def test_database_refuses_the_same_email_in_another_case(self):
        make_user("ann@example.com")
        bob = make_user("bob@example.com")
        with self.assertRaises(IntegrityError), transaction.atomic():
            User.objects.filter(pk=bob.pk).update(email="ANN@example.com")

    def test_admin_can_add_and_list_users(self):
        admin = User.objects.create_superuser("root@example.com", PASSWORD, full_name="Root")
        self.client.force_login(admin)
        response = self.client.post(
            "/admin/accounts/user/add/",
            {
                "email": "Staff@Example.com",
                "full_name": "Staff",
                "usable_password": "true",
                "password1": PASSWORD,
                "password2": PASSWORD,
            },
        )
        self.assertEqual(response.status_code, 302)
        staff = User.objects.get(email="staff@example.com")
        self.assertTrue(staff.check_password(PASSWORD))
        self.assertEqual(self.client.get("/admin/accounts/user/?q=staff").status_code, 200)
        self.assertEqual(self.client.get(f"/admin/accounts/user/{staff.pk}/change/").status_code, 200)
