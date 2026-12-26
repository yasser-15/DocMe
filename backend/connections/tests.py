import base64
import hashlib
import json
from datetime import timedelta
from urllib.parse import parse_qs, urlsplit

import requests
from django.test import TestCase, override_settings
from django.utils import timezone

from accounts.models import User
from calendars.testing import FakeGoogle, Outside, answer, connect, oauth_clients
from care.models import Appointment
from docme.testing import (
    MONDAY,
    add_appointment,
    client_for,
    fast_passwords,
    freeze,
    make_doctor,
    make_service,
    make_user,
)

from . import oauth
from .crypto import decrypt
from .models import Connection, SignInAttempt

URL = "/api/provider/connections/"
CALENDAR_SCOPES = " ".join(oauth.PROVIDERS["google_calendar"]["scopes"])


def id_token(**claims):
    payload = base64.urlsafe_b64encode(json.dumps(claims).encode()).decode().rstrip("=")
    return f"header.{payload}.signature"


def tokens(**fields):
    return answer(
        200,
        {
            "access_token": "access-1",
            "refresh_token": "refresh-1",
            "expires_in": 3600,
            "scope": CALENDAR_SCOPES,
            "id_token": id_token(email="doctor@example.com"),
            **fields,
        },
    )


class ConnectionTestCase(TestCase):
    def setUp(self):
        self.now = timezone.now()
        self.outside = Outside(self)
        self.doctor = make_user("doctor@example.com", role=User.Role.PROVIDER)
        self.client = client_for(self.doctor)

    def set_clock(self, moment):
        patcher = freeze(moment)
        patcher.start()
        self.addCleanup(patcher.stop)

    def start(self, service="google_calendar", client=None):
        response = (client or self.client).post(URL, {"service": service})
        self.assertEqual(response.status_code, 200, response.content)
        parts = urlsplit(response.json()["url"])
        return parts, {name: values[0] for name, values in parse_qs(parts.query).items()}

    def finish(self, state, client=None):
        return (client or self.client).post(f"{URL}finish/", {"state": state, "code": "code-1"})

    def assertError(self, response, status, text):
        self.assertEqual(response.status_code, status, response.content)
        self.assertIn(text, str(response.json()["detail"]))


@fast_passwords
@oauth_clients
class SignInTests(ConnectionTestCase):
    def test_the_browser_goes_to_google(self):
        parts, query = self.start()
        self.assertEqual(parts.netloc, "accounts.google.com")
        self.assertEqual(query["client_id"], "google-id")
        self.assertEqual(query["response_type"], "code")
        self.assertEqual(query["access_type"], "offline")
        self.assertEqual(query["scope"], CALENDAR_SCOPES)
        self.assertNotIn("google-secret", parts.query)

    def test_the_browser_goes_to_microsoft(self):
        parts, query = self.start("microsoft_calendar")
        self.assertEqual(parts.netloc, "login.microsoftonline.com")
        self.assertIn("offline_access", query["scope"])

    def test_finishing_connects_the_account(self):
        _, query = self.start()
        sent = {}
        self.outside.token_answers = [lambda form: sent.update(form) or tokens()]
        response = self.finish(query["state"])
        self.assertEqual(response.status_code, 200, response.content)
        self.assertEqual(
            response.json(), {"service": "google_calendar", "account": "doctor@example.com"}
        )
        self.assertEqual(sent["code"], "code-1")
        self.assertEqual(sent["redirect_uri"], query["redirect_uri"])
        # PKCE: only who started has the text that the challenge was made of.
        digest = hashlib.sha256(sent["code_verifier"].encode()).digest()
        self.assertEqual(query["code_challenge_method"], "S256")
        self.assertEqual(
            base64.urlsafe_b64encode(digest).decode().rstrip("="), query["code_challenge"]
        )
        row = self.client.get(URL).json()["results"][0]
        self.assertEqual(
            row,
            {
                "service": "google_calendar",
                "is_configured": True,
                "is_connected": True,
                "needs_sign_in": False,
                "account": "doctor@example.com",
            },
        )

    def test_tokens_are_not_readable_in_the_database(self):
        _, query = self.start()
        self.outside.token_answers = [tokens()]
        self.finish(query["state"])
        row = str(Connection.objects.values().get())
        self.assertNotIn("access-1", row)
        self.assertNotIn("refresh-1", row)
        self.assertEqual(decrypt(Connection.objects.get().refresh_token), "refresh-1")

    def test_an_answer_works_once(self):
        _, query = self.start()
        self.outside.token_answers = [tokens()]
        self.assertEqual(self.finish(query["state"]).status_code, 200)
        self.assertError(self.finish(query["state"]), 400, "expired")

    def test_an_answer_that_was_not_accepted_cannot_be_tried_again(self):
        _, query = self.start()
        self.outside.token_answers = [answer(400, {"error": "invalid_grant"})]
        self.assertError(self.finish(query["state"]), 400, "not accepted")
        self.assertError(self.finish(query["state"]), 400, "expired")
        self.assertFalse(Connection.objects.exists())

    def test_only_the_doctor_who_started_can_finish(self):
        _, query = self.start()
        other = client_for(make_user("other@example.com", role=User.Role.PROVIDER))
        self.assertError(self.finish(query["state"], other), 400, "expired")
        self.assertFalse(Connection.objects.exists())
        # And that did not spoil it for them.
        self.outside.token_answers = [tokens()]
        self.assertEqual(self.finish(query["state"]).status_code, 200)

    def test_an_answer_expires(self):
        _, query = self.start()
        self.set_clock(self.now + timedelta(minutes=16))
        self.assertError(self.finish(query["state"]), 400, "expired")

    def test_old_attempts_are_deleted(self):
        self.start()
        self.set_clock(self.now + timedelta(minutes=16))
        self.start()
        self.assertEqual(SignInAttempt.objects.count(), 1)

    def test_a_box_left_unticked_at_google(self):
        _, query = self.start()
        self.outside.token_answers = [tokens(scope="openid email")]
        self.assertError(self.finish(query["state"]), 400, "tick every box")
        self.assertFalse(Connection.objects.exists())

    def test_google_does_not_answer(self):
        for failure in (requests.ConnectTimeout(), answer(503), answer(401)):
            _, query = self.start()
            self.outside.token_answers = [failure]
            self.assertError(self.finish(query["state"]), 502, "did not answer")

    def test_connecting_again_replaces_the_account(self):
        connect(self.doctor, account="old@example.com", needs_sign_in=True)
        _, query = self.start()
        self.outside.token_answers = [tokens()]
        self.finish(query["state"])
        connection = Connection.objects.get()
        self.assertEqual(connection.account, "doctor@example.com")
        self.assertFalse(connection.needs_sign_in)

    def test_an_unknown_service(self):
        self.assertEqual(self.client.post(URL, {"service": "other"}).status_code, 400)


@fast_passwords
class AccessTests(ConnectionTestCase):
    def test_not_configured(self):
        clients = {"google": ("google-id", ""), "microsoft": ("", "")}
        with override_settings(OAUTH_CLIENTS=clients):
            for service in ("google_calendar", "microsoft_calendar", "google_business"):
                response = self.client.post(URL, {"service": service})
                self.assertError(response, 409, "not set up yet")
            rows = self.client.get(URL).json()["results"]
        self.assertEqual([row["is_configured"] for row in rows], [False] * 3)

    def test_a_patient_may_not_use_any_of_it(self):
        patient = client_for(make_user())
        self.assertEqual(patient.get(URL).status_code, 403)
        self.assertEqual(patient.post(URL, {"service": "google_calendar"}).status_code, 403)
        self.assertEqual(self.finish("state", patient).status_code, 403)
        self.assertEqual(patient.delete(f"{URL}google_calendar/").status_code, 403)

    def test_another_doctor_does_not_see_or_remove_it(self):
        connect(self.doctor)
        other = client_for(make_user("other@example.com", role=User.Role.PROVIDER))
        rows = other.get(URL).json()["results"]
        self.assertEqual([(r["is_connected"], r["account"]) for r in rows], [(False, "")] * 3)
        self.assertEqual(other.delete(f"{URL}google_calendar/").status_code, 404)
        self.assertTrue(Connection.objects.exists())

    def test_disconnecting(self):
        connect(self.doctor)
        self.assertEqual(self.client.delete(f"{URL}google_calendar/").status_code, 204)
        self.assertFalse(Connection.objects.exists())
        self.assertEqual(self.client.delete(f"{URL}google_calendar/").status_code, 404)


@fast_passwords
@oauth_clients
class DisconnectTests(TestCase):
    def test_visits_in_its_calendars_are_removed(self):
        patcher = freeze(MONDAY)
        patcher.start()
        self.addCleanup(patcher.stop)
        google = FakeGoogle(self)
        provider = make_doctor()
        connect(provider.user)
        add_appointment(
            make_service(provider),
            make_user(),
            MONDAY + timedelta(days=1),
            status=Appointment.Status.CONFIRMED,
        )
        client = client_for(provider.user)
        response = client.post(
            "/api/provider/calendars/",
            {
                "service": "google_calendar",
                "external_id": "doctor@example.com",
                "adds_visits": True,
            },
        )
        self.assertEqual(response.status_code, 201, response.content)
        self.assertEqual(len(google.visits()), 1)
        self.assertEqual(client.delete(f"{URL}google_calendar/").status_code, 204)
        self.assertEqual(google.visits(), [])
        self.assertFalse(provider.calendars.exists())


@fast_passwords
@oauth_clients
class AccessTokenTests(ConnectionTestCase):
    def soon(self, **fields):
        return connect(self.doctor, expires_at=timezone.now() + timedelta(seconds=30), **fields)

    def test_a_token_that_still_works_is_used(self):
        self.assertEqual(oauth.access_token(connect(self.doctor)), "access-1")
        self.assertEqual(self.outside.requests, [])

    def test_one_that_runs_out_is_replaced(self):
        connection = self.soon()
        sent = {}
        body = {"access_token": "access-2", "expires_in": 3600}
        self.outside.token_answers = [lambda form: sent.update(form) or answer(200, body)]
        self.assertEqual(oauth.access_token(connection), "access-2")
        self.assertEqual(sent["grant_type"], "refresh_token")
        self.assertEqual(sent["refresh_token"], "refresh-1")
        # Google leaves the refresh token out, and then the old one stays good.
        connection = Connection.objects.get()
        self.assertEqual(decrypt(connection.refresh_token), "refresh-1")
        self.assertEqual(oauth.access_token(connection), "access-2")

    def test_a_new_refresh_token_is_kept(self):
        body = {"access_token": "access-2", "refresh_token": "refresh-2", "expires_in": 3600}
        self.outside.token_answers = [answer(200, body)]
        oauth.access_token(self.soon(service="microsoft_calendar"))
        self.assertEqual(decrypt(Connection.objects.get().refresh_token), "refresh-2")

    def test_the_permission_was_taken_back(self):
        self.outside.token_answers = [answer(400, {"error": "invalid_grant"})]
        with self.assertRaises(oauth.NeedsSignIn):
            oauth.access_token(self.soon())
        self.assertTrue(self.client.get(URL).json()["results"][0]["needs_sign_in"])
        # It does not ask again and again.
        with self.assertRaises(oauth.NeedsSignIn):
            oauth.access_token(Connection.objects.get())
        self.assertEqual(len(self.outside.requests), 1)

    def test_a_fault_that_is_not_the_doctors(self):
        connection = self.soon()
        mistakes = answer(400, {"error": "unauthorized_client"}), answer(401), answer(503)
        for failure in (*mistakes, requests.ReadTimeout()):
            self.outside.token_answers = [failure]
            with self.assertRaises(requests.RequestException):
                oauth.access_token(connection)
        self.assertFalse(Connection.objects.get().needs_sign_in)

    def test_connecting_again_while_an_old_refusal_arrives(self):
        old = self.soon()

        def refuse(form):
            Connection.objects.update(refresh_token="new")
            return answer(400, {"error": "invalid_grant"})

        self.outside.token_answers = [refuse]
        with self.assertRaises(oauth.NeedsSignIn):
            oauth.access_token(old)
        self.assertFalse(Connection.objects.get().needs_sign_in)

    def test_after_the_secret_key_changed(self):
        connection = connect(self.doctor)
        with override_settings(SECRET_KEY="another key"):
            with self.assertRaises(oauth.NeedsSignIn):
                oauth.access_token(connection)
        self.assertTrue(Connection.objects.get().needs_sign_in)
