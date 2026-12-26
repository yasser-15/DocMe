from datetime import UTC, date, datetime, time, timedelta
from zoneinfo import ZoneInfo

from django.conf import settings
from django.core.management.base import BaseCommand, CommandError
from django.db import transaction
from django.utils import timezone

from accounts.models import User
from care.booking import book, open_starts
from care.models import (
    Appointment,
    OpeningTime,
    Provider,
    Review,
    Service,
    Specialty,
    VisitMode,
    Weekday,
)
from medicines.models import DoseLog
from pharmacies.models import Pharmacy

DEMO_EMAIL = "demo@docme.test"
DEMO_PASSWORD = "docme-demo-pass"
DEMO_DOCTOR_EMAIL = "doctor@docme.test"

SPECIALTIES = [
    ("cardiology", "Cardiology"),
    ("dermatology", "Dermatology"),
    ("paediatrics", "Paediatrics"),
    ("dental", "Dental"),
    ("ophthalmology", "Ophthalmology"),
    ("neurology", "Neurology"),
]

MON, TUE, WED, THU, FRI, SAT = Weekday.values[:6]

# Fictional people and clinics. A service is
# (visit mode, price in USD, minutes, weekdays, start times).
PROVIDERS = [
    {
        "full_name": "Dr. Amara Osei",
        "specialty": "cardiology",
        "clinic": "St. Mary’s Clinic",
        "phone": "+256 000 000 101",
        "address": "11 Demo Road, Mulago",
        "bio": (
            "Treats high blood pressure, heart rhythm problems and heart disease linked to "
            "diabetes. Explains every result in plain language and agrees the plan with you."
        ),
        "years_experience": 14,
        "languages": ["English", "Luganda"],
        "latitude": 0.3301,
        "longitude": 32.5736,
        "services": [
            (
                VisitMode.IN_PERSON, 120, 30, [MON, TUE, WED, THU, FRI],
                [time(9, 0), time(9, 45), time(10, 30), time(14, 0), time(15, 30)],
            ),
            (
                VisitMode.VIDEO, 90, 20, [MON, WED, FRI],
                [time(12, 0), time(12, 30), time(17, 0), time(17, 30)],
            ),
            (
                VisitMode.HOME_VISIT, 180, 45, [TUE, SAT],
                [time(8, 30), time(11, 0), time(16, 0)],
            ),
        ],
        "reviews": [
            (
                5, date(2026, 11, 18),
                "She went through my blood pressure readings one by one and changed a dose I had "
                "struggled with for months.",
            ),
            (
                5, date(2026, 10, 6),
                "The home visit saved my mother a hard trip. On time, calm and very thorough.",
            ),
            (
                4, date(2026, 9, 22),
                "Clear advice. I waited about 20 minutes past my appointment time.",
            ),
        ],
    },
    {
        "full_name": "Dr. Ravi Menon",
        "specialty": "dermatology",
        "clinic": "Skin & Laser Centre",
        "phone": "+256 000 000 102",
        "address": "12 Demo Road, Kololo",
        "bio": (
            "Sees adults and children for eczema, acne, psoriasis and mole checks. Many "
            "follow-ups can be done by video."
        ),
        "years_experience": 9,
        "languages": ["English", "Hindi", "Swahili"],
        "latitude": 0.3372,
        "longitude": 32.5921,
        "services": [
            (
                VisitMode.IN_PERSON, 85, 30, [MON, TUE, THU],
                [time(9, 30), time(10, 15), time(13, 0), time(14, 30)],
            ),
            (
                VisitMode.VIDEO, 60, 15, [WED, FRI, SAT],
                [time(10, 0), time(10, 30), time(11, 0), time(18, 0)],
            ),
        ],
        "reviews": [
            (
                5, date(2026, 11, 3),
                "Finally a cream that works for my son’s eczema. The video follow-up took ten "
                "minutes.",
            ),
            (
                4, date(2026, 8, 28),
                "Careful mole check, and he explained what to watch for.",
            ),
        ],
    },
    {
        "full_name": "Dr. Lena Fischer",
        "specialty": "neurology",
        "clinic": "Northgate Health",
        "phone": "+256 000 000 103",
        "address": "13 Demo Road, Ntinda",
        "bio": (
            "Focuses on migraine, epilepsy and nerve pain. Offers home visits for patients who "
            "find travel difficult."
        ),
        "years_experience": 18,
        "languages": ["English", "German"],
        "latitude": 0.3543,
        "longitude": 32.6107,
        "services": [
            (
                VisitMode.IN_PERSON, 150, 40, [TUE, WED, THU],
                [time(8, 30), time(9, 30), time(11, 0), time(15, 0)],
            ),
            (VisitMode.HOME_VISIT, 220, 60, [FRI], [time(9, 0), time(13, 0)]),
        ],
        "reviews": [
            (
                5, date(2026, 10, 14),
                "My migraines went from weekly to once a month. She listens before she "
                "prescribes.",
            ),
            (
                5, date(2026, 7, 9),
                "Patient with all my questions, and the written plan was easy to follow.",
            ),
        ],
    },
]

# Fictional too, and no phone number starts with +256 000.
# (name, address, phone, latitude, longitude, delivers).
PHARMACIES = [
    ("Demo Pharmacy Acacia", "1 Demo Road, Kololo", "+256 000 000 001", 0.3365, 32.5868, True),
    ("Demo Pharmacy Baobab", "2 Demo Road, Mulago", "+256 000 000 002", 0.3389, 32.5764, False),
    ("Demo Pharmacy Cassia", "3 Demo Road, Wandegeya", "+256 000 000 003", 0.3312, 32.5721, True),
    ("Demo Pharmacy Dracaena", "4 Demo Road, Nakasero", "+256 000 000 004", 0.3215, 32.5793, False),
    ("Demo Pharmacy Ebony", "5 Demo Road, Ntinda", "+256 000 000 005", 0.3531, 32.6119, True),
    ("Demo Pharmacy Ficus", "6 Demo Road, Bugolobi", "+256 000 000 006", 0.3178, 32.6181, False),
]

# Each string is the last 30 days of one daily dose, oldest first, ending yesterday:
# x taken, s skipped, - nothing logged.
HISTORY = [
    ("condition", "High blood pressure", "", 2021),
    ("condition", "Type 2 diabetes", "", 2023),
    ("allergy", "Penicillin", "Hives", 2019),
]

MEDICINES = [
    (
        "Metformin", "500 mg", "1 tablet, with food",
        {
            "08:00": "xxxxxxxxxxxxxxxxxsxxxxxxxxxxxx",
            "20:00": "xxxxxxxx-xxxxxxxxxxxxxxxsxxxxx",
        },
    ),
    ("Amlodipine", "5 mg", "1 tablet", {"13:00": "xxxsxxxx-xxxxxsxxxxx-xxxxsxx-x"}),
    ("Atorvastatin", "20 mg", "1 tablet", {"21:00": "xx-xsxxx-xsxx--xxsxxx-xsxxx-xx"}),
]


class Command(BaseCommand):
    help = "Adds demo doctors, pharmacies and two demo accounts. Development only; safe to run again."

    @transaction.atomic
    def handle(self, *args, **options):
        if not settings.DEBUG:
            raise CommandError("Demo data is for development only. Set DEBUG=1 to use it.")

        for slug, name in SPECIALTIES:
            Specialty.objects.update_or_create(slug=slug, defaults={"name": name})
        for demo in PROVIDERS:
            self.add_provider(**demo)
        for name, address, phone, latitude, longitude, delivers in PHARMACIES:
            Pharmacy.objects.update_or_create(
                name=name,
                defaults={
                    "address": address,
                    "city": "Kampala",
                    "phone": phone,
                    "latitude": latitude,
                    "longitude": longitude,
                    "delivers": delivers,
                    "accepts_orders": True,
                },
            )
        self.add_patient()
        self.add_doctor()
        self.stdout.write(f"Demo data is ready. Sign in as {DEMO_EMAIL} / {DEMO_PASSWORD}")
        self.stdout.write(f"In the doctors' app: {DEMO_DOCTOR_EMAIL} / {DEMO_PASSWORD}")

    def add_provider(self, full_name, specialty, services, reviews, **details):
        provider, _ = Provider.objects.update_or_create(
            full_name=full_name,
            defaults={
                **details,
                "specialty": Specialty.objects.get(slug=specialty),
                "is_verified": True,
                "is_listed": True,
                "city": "Kampala",
                "region": "Central Region",
                "timezone": "Africa/Kampala",
            },
        )
        for mode, price, minutes, weekdays, start_times in services:
            service, _ = Service.objects.update_or_create(
                provider=provider,
                visit_mode=mode,
                defaults={
                    "name": mode.label,
                    "price": price,
                    "currency": "USD",
                    "duration_min": minutes,
                    "is_published": True,
                },
            )
            for weekday in weekdays:
                for start_time in start_times:
                    OpeningTime.objects.get_or_create(
                        service=service, weekday=weekday, start_time=start_time
                    )
        for stars, day, text in reviews:
            Review.objects.update_or_create(
                provider=provider,
                created_at=datetime(day.year, day.month, day.day, tzinfo=UTC),
                defaults={"stars": stars, "review": text},
            )

    def add_patient(self):
        patient = User.objects.filter(email=DEMO_EMAIL).first()
        if patient is None:
            patient = User.objects.create_user(
                DEMO_EMAIL,
                DEMO_PASSWORD,
                full_name="Joseph Kato",
                country_code="UG",
                city="Kampala",
                region="Central Region",
            )
        if not patient.medicines.exists():
            self.add_medicines(patient)
        if not patient.medical_history.exists():
            for kind, title, notes, year in HISTORY:
                patient.medical_history.create(kind=kind, title=title, notes=notes, year=year)
        if patient.appointments.filter(
            status=Appointment.Status.CONFIRMED, starts_at__gt=timezone.now()
        ).exists():
            return
        service = Service.objects.get(
            provider__full_name="Dr. Amara Osei", visit_mode=VisitMode.IN_PERSON
        )
        in_two_days = timezone.now() + timedelta(days=2)
        start = next(s for s in open_starts(service, patient, 28) if s > in_two_days)
        appointment = book(
            patient,
            service.pk,
            start,
            reason="Blood pressure check",
            phone="+256 000 000 201",
        )
        appointment.status = Appointment.Status.CONFIRMED
        appointment.save(update_fields=["status"])

    def add_doctor(self):
        """The account that manages the first demo doctor."""
        doctor = User.objects.filter(email=DEMO_DOCTOR_EMAIL).first()
        if doctor is None:
            doctor = User.objects.create_user(
                DEMO_DOCTOR_EMAIL,
                DEMO_PASSWORD,
                role=User.Role.PROVIDER,
                full_name="Dr. Amara Osei",
                country_code="UG",
            )
        if not Provider.objects.filter(user=doctor).exists():
            Provider.objects.filter(full_name="Dr. Amara Osei").update(user=doctor)

    def add_medicines(self, patient):
        kampala = ZoneInfo("Africa/Kampala")
        first_day = timezone.now().date() - timedelta(days=30)
        # 07:00, so that the first dose is after the start.
        started_at = datetime.combine(first_day, time(7), tzinfo=kampala)
        for name, strength, dosage, history in MEDICINES:
            medicine = patient.medicines.create(
                name=name,
                strength=strength,
                dosage=dosage,
                times=list(history),
                started_at=started_at,
                created_at=started_at,
            )
            for dose_time, marks in history.items():
                for offset, mark in enumerate(marks):
                    if mark == "-":
                        continue
                    day = first_day + timedelta(days=offset)
                    DoseLog.objects.create(
                        medicine=medicine,
                        day=day,
                        time=dose_time,
                        skipped=mark == "s",
                        logged_at=datetime.combine(
                            day, time.fromisoformat(dose_time), tzinfo=kampala
                        ),
                    )
