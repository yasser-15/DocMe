from datetime import UTC, date, datetime, time, timedelta
from unittest import mock

from django.core.cache import cache
from django.test import override_settings
from knox.models import AuthToken
from rest_framework.test import APIClient

from accounts.models import User
from care.models import OpeningTime, Provider, Service, Specialty, VisitMode
from connections.models import Connection
from google_business.models import GoogleClinic
from records.models import MedicalFile

PASSWORD = "correct-horse-battery"

# Monday 4 January 2027, 09:00 in Kampala (UTC+3).
MONDAY = datetime(2027, 1, 4, 6, 0, tzinfo=UTC)

fast_passwords = override_settings(
    PASSWORD_HASHERS=["django.contrib.auth.hashers.MD5PasswordHasher"]
)


def freeze(moment):
    return mock.patch("django.utils.timezone.now", return_value=moment)


def make_user(email="ann@example.com", **fields):
    fields = {"full_name": "Ann Example", "country_code": "UG", **fields}
    return User.objects.create_user(email, PASSWORD, **fields)


def make_doctor(email="doctor@example.com", **fields):
    """A provider profile together with the account that manages it."""
    user = make_user(email, role=User.Role.PROVIDER, full_name="Dr. One")
    return make_provider(user=user, **fields)


def client_for(user):
    _, token = AuthToken.objects.create(user)
    client = APIClient()
    client.credentials(HTTP_AUTHORIZATION=f"Bearer {token}")
    return client


def make_provider(full_name="Dr. One", specialty="Cardiology", **fields):
    specialty, _ = Specialty.objects.get_or_create(
        slug=specialty.lower(), defaults={"name": specialty}
    )
    return Provider.objects.create(
        full_name=full_name,
        specialty=specialty,
        **{"clinic": "Test Clinic", "timezone": "Africa/Kampala", "is_listed": True, **fields},
    )


def make_service(provider, openings=((1, time(12, 0)),), **fields):
    """`openings` are (weekday, local start time) pairs. Default: Monday 12:00."""
    service = Service.objects.create(
        provider=provider,
        **{
            "name": "Visit",
            "price": "60.00",
            "currency": "USD",
            "duration_min": 30,
            "visit_mode": VisitMode.IN_PERSON,
            "is_published": True,
            **fields,
        },
    )
    for weekday, start_time in openings:
        OpeningTime.objects.create(service=service, weekday=weekday, start_time=start_time)
    return service


def iso(moment):
    return moment.isoformat().replace("+00:00", "Z")


def add_appointment(service, patient, starts_at, **fields):
    return patient.appointments.create(
        provider=service.provider,
        service=service,
        starts_at=starts_at,
        **{
            "ends_at": starts_at + timedelta(minutes=service.duration_min),
            "visit_mode": service.visit_mode,
            "price": service.price,
            "currency": service.currency,
            **fields,
        },
    )


def add_google_clinic(provider, **fields):
    """What was imported from Google. Needs a doctor with an account, and adds one."""
    if provider.user is None:
        provider.user = make_user(f"{provider.pk}@example.com", role=User.Role.PROVIDER)
        provider.save(update_fields=["user"])
    connection = Connection.objects.create(
        user=provider.user, service="google_business", expires_at=MONDAY
    )
    return GoogleClinic.objects.create(
        provider=provider,
        connection=connection,
        **{
            "location": "accounts/1/locations/1",
            "name": "Clinic",
            "imported_at": MONDAY,
            "checked_at": MONDAY,
            **fields,
        },
    )


MEDICAL_FILE_SECRETS = ["U1234567", "Hidden street", "Asthma", "Penicillin", "Metformin"]


def add_medical_file(patient):
    """Holds every one of MEDICAL_FILE_SECRETS."""
    patient.medical_history.create(kind="condition", title="Asthma")
    patient.medical_history.create(kind="allergy", title="Penicillin")
    patient.medicines.create(name="Metformin", times=["08:00"], started_at=MONDAY)
    MedicalFile.objects.create(
        patient=patient,
        country="MAR",
        id_number="U1234567",
        surname="Example",
        given_names="Ann",
        birth_date=date(1983, 12, 5),
        address="Hidden street",
    )


class CleanCacheMixin:
    """Throttles count in the cache, which outlives a test."""

    def setUp(self):
        super().setUp()
        cache.clear()
        self.addCleanup(cache.clear)
