import os
import subprocess
import sys

from django.conf import settings
from django.test import SimpleTestCase, TestCase
from rest_framework.test import APIClient

from .testing import client_for, make_user


class SettingsTests(SimpleTestCase):
    def run_manage(self, *args, **env):
        clean = {
            name: value
            for name, value in os.environ.items()
            if name not in ("DEBUG", "SECRET_KEY", "ALLOWED_HOSTS", "TRUST_PROXY_SSL_HEADER")
        }
        return subprocess.run(
            [sys.executable, "manage.py", *args],
            cwd=settings.BASE_DIR,
            env={**clean, **env},
            capture_output=True,
            text=True,
            timeout=60,
        )

    def test_production_refuses_to_start_without_a_secret_key(self):
        for env in ({}, {"SECRET_KEY": ""}, {"DEBUG": "0"}, {"DEBUG": "false"}):
            with self.subTest(env=env):
                result = self.run_manage("check", **env)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("Set SECRET_KEY", result.stderr)

    def test_production_settings_require_https(self):
        result = self.run_manage(
            "diffsettings", SECRET_KEY="test-only", ALLOWED_HOSTS="api.example.com"
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        for line in (
            "SECURE_SSL_REDIRECT = True",
            "SESSION_COOKIE_SECURE = True",
            "CSRF_COOKIE_SECURE = True",
            "SECURE_HSTS_SECONDS = 31536000",
            "ALLOWED_HOSTS = ['api.example.com']",
        ):
            self.assertIn(line, result.stdout)
        self.assertNotIn("DEBUG = True", result.stdout)
        self.assertNotIn("SECURE_PROXY_SSL_HEADER", result.stdout)

    def test_proxy_header_is_trusted_only_when_asked(self):
        result = self.run_manage(
            "diffsettings", SECRET_KEY="test-only", TRUST_PROXY_SSL_HEADER="1"
        )
        self.assertIn(
            "SECURE_PROXY_SSL_HEADER = ('HTTP_X_FORWARDED_PROTO', 'https')", result.stdout
        )

    def test_debug_starts_without_a_key_and_allows_the_emulator(self):
        result = self.run_manage("diffsettings", DEBUG="1")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("10.0.2.2", result.stdout)
        self.assertNotIn("SECURE_SSL_REDIRECT", result.stdout)


class ApiShapeTests(TestCase):
    ENDPOINTS = [
        ("post", "/api/auth/logout/"),
        ("get", "/api/profile/"),
        ("patch", "/api/profile/"),
        ("get", "/api/specialties/"),
        ("get", "/api/providers/"),
        ("get", "/api/providers/00000000-0000-0000-0000-000000000000/reviews/"),
        ("get", "/api/providers/00000000-0000-0000-0000-000000000000/slots/"),
        ("get", "/api/appointments/"),
        ("post", "/api/appointments/"),
        ("post", "/api/appointments/00000000-0000-0000-0000-000000000000/cancel/"),
        ("get", "/api/medicines/"),
        ("post", "/api/medicines/"),
        ("delete", "/api/medicines/00000000-0000-0000-0000-000000000000/"),
        ("post", "/api/medicines/00000000-0000-0000-0000-000000000000/stop/"),
        ("put", "/api/medicines/00000000-0000-0000-0000-000000000000/doses/2027-01-04/08:00/"),
        ("delete", "/api/medicines/00000000-0000-0000-0000-000000000000/doses/2027-01-04/08:00/"),
        ("get", "/api/doses/"),
        ("get", "/api/pharmacies/"),
        ("get", "/api/orders/"),
        ("post", "/api/orders/"),
        ("post", "/api/orders/00000000-0000-0000-0000-000000000000/cancel/"),
        ("get", "/api/record/"),
        ("put", "/api/record/file/"),
        ("delete", "/api/record/file/"),
        ("post", "/api/record/history/"),
        ("delete", "/api/record/history/00000000-0000-0000-0000-000000000000/"),
    ]

    def test_every_endpoint_needs_a_token(self):
        for method, url in self.ENDPOINTS:
            for header in (None, "Bearer", "Bearer nonsense", "Bearer a b", "Bearer \xe9\xff", "Token x"):
                with self.subTest(url=url, method=method, header=header):
                    extra = {"HTTP_AUTHORIZATION": header} if header else {}
                    response = getattr(APIClient(), method)(url, **extra)
                    self.assertEqual(response.status_code, 401)
                    self.assertIn("detail", response.json())
                    self.assertTrue(response["WWW-Authenticate"].startswith("Bearer"))

    def test_unknown_urls_and_malformed_ids_are_json_404s(self):
        client = client_for(make_user())
        for method, url in (
            ("get", "/api/nothing/"),
            ("get", "/api/providers/not-a-uuid/reviews/"),
            ("get", "/api/providers/not-a-uuid/slots/"),
            ("post", "/api/appointments/not-a-uuid/cancel/"),
            ("delete", "/api/medicines/not-a-uuid/"),
            ("post", "/api/medicines/not-a-uuid/stop/"),
            ("post", "/api/orders/not-a-uuid/cancel/"),
            ("delete", "/api/record/history/not-a-uuid/"),
        ):
            with self.subTest(url=url):
                response = getattr(client, method)(url)
                self.assertEqual(response.status_code, 404)
                self.assertIn("detail", response.json())

    def test_api_answers_json_only(self):
        client = client_for(make_user())
        response = client.get("/api/profile/", HTTP_ACCEPT="*/*")
        self.assertEqual(response["Content-Type"], "application/json")
        response = client.patch("/api/profile/", "full_name=X", content_type="application/x-www-form-urlencoded")
        self.assertEqual(response.status_code, 415)

    def test_malformed_json_is_a_400(self):
        response = client_for(make_user()).patch(
            "/api/profile/", "{oops", content_type="application/json"
        )
        self.assertEqual(response.status_code, 400)
