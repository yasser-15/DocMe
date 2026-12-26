"""Brings a doctor's clinic from Google into DocMe, and keeps it as Google has it."""

import logging
import time
from datetime import timedelta

import requests
from django.db import transaction
from django.db.models import Q
from django.utils import timezone
from django.utils.dateparse import parse_datetime

from care.models import Provider, ProviderPhoto, Review
from care.photos import MAX_PHOTOS, TooManyPhotos, add_photo, to_jpeg
from connections import oauth
from connections.models import Connection

from . import google
from .listing import REVIEWS_NEEDED
from .models import GoogleClinic

log = logging.getLogger(__name__)

REFRESH_AFTER = timedelta(days=1)
RETRY_AFTER = timedelta(hours=1)
# Google allows 30 days.
KEEP_FOR = timedelta(days=29)
NEW_PHOTO_AFTER = timedelta(days=20)
# The name once the real one had to be deleted.
NO_NAME = "Your clinic on Google"
DOWNLOAD_SECONDS = 20

STARS = {"ONE": 1, "TWO": 2, "THREE": 3, "FOUR": 4, "FIVE": 5}


class UnknownLocation(Exception):
    """Not a clinic in this doctor's own Google account."""


class Disconnected(Exception):
    """The doctor took the connection away in the meantime."""


def ask(connection, question):
    """What question(token) gives. Raises NeedsSignIn, GoogleProblem or RequestException."""
    try:
        return question(oauth.access_token(connection))
    except google.SignInRefused:
        Connection.objects.filter(pk=connection.pk).update(needs_sign_in=True)
        raise oauth.NeedsSignIn


def import_clinic(provider, connection, location, details):
    def read(token):
        if all(place["id"] != location for place in google.locations(token)):
            raise UnknownLocation
        return (
            google.details(token, location),
            google.reviews(token, location),
            google.photos(token, location) if details else {},
        )

    place, reviews, photos = ask(connection, read)
    with transaction.atomic():
        # Locked, so that nothing is written for a connection that is being deleted.
        if not Connection.objects.select_for_update().filter(pk=connection.pk).first():
            raise Disconnected
        clinic = GoogleClinic.objects.filter(provider=provider).first()
        if clinic is None:
            clinic = GoogleClinic(provider=provider)
        elif clinic.location != location:
            clinic.delete_content()
        clinic.connection = connection
        clinic.location = location
        _save(clinic, place, reviews)
        if details:
            _fill_in(provider, place)
    _add_photos(clinic, photos)


def refresh_due():
    """For the background worker. One clinic that fails does not stop the others."""
    now = timezone.now()
    due = GoogleClinic.objects.filter(
        Q(checked_at__lte=now - REFRESH_AFTER)
        | Q(checked_at__lte=now - RETRY_AFTER) & ~Q(problem="")
    )
    for clinic in due.select_related("connection").order_by("checked_at"):
        try:
            _refresh(clinic)
        except oauth.NeedsSignIn:
            _note(clinic, "Sign in to Google Business again.")
        except google.GoogleProblem as problem:
            _note(clinic, str(problem))
        except requests.RequestException:
            _note(clinic, "Google did not answer. DocMe will try again.")
        except Exception:
            log.exception("A clinic from Google could not be refreshed.")
            _note(clinic, "Something went wrong. DocMe will try again.")
    _delete_old()


def _refresh(clinic):
    place, reviews = ask(
        clinic.connection,
        lambda token: (
            google.details(token, clinic.location),
            google.reviews(token, clinic.location),
        ),
    )
    with transaction.atomic():
        if current := _locked(clinic):
            _save(current, place, reviews)
    _refresh_photos(clinic)


def _locked(clinic):
    """None when the doctor disconnected or chose another one while Google answered."""
    return (
        GoogleClinic.objects.select_for_update()
        .filter(pk=clinic.pk, location=clinic.location)
        .first()
    )


def _note(clinic, problem):
    GoogleClinic.objects.filter(pk=clinic.pk, location=clinic.location).update(
        problem=problem, checked_at=timezone.now()
    )


def _save(clinic, place, answer):
    before = clinic.review_count
    clinic.name = google.line(place.get("title"))[:300] or "Clinic"
    clinic.review_count = answer.get("totalReviewCount", 0)
    clinic.average_rating = answer.get("averageRating") or None
    clinic.imported_at = clinic.checked_at = timezone.now()
    clinic.problem = ""
    clinic.save()
    # Only when the number is reached, so that an admin can take a doctor off the list.
    if before < REVIEWS_NEEDED <= clinic.review_count:
        Provider.objects.filter(pk=clinic.provider_id).update(is_listed=True)

    gone = {
        review.external_id: review
        for review in Review.objects.filter(
            provider_id=clinic.provider_id, source=Review.Source.GOOGLE
        )
    }
    for row in answer.get("reviews", []):
        stars = STARS.get(row.get("starRating"))
        created_at = parse_datetime(row.get("createTime", ""))
        if not stars or not created_at:
            continue
        review = gone.pop(row["reviewId"], None) or Review(
            provider_id=clinic.provider_id,
            source=Review.Source.GOOGLE,
            external_id=row["reviewId"],
        )
        reviewer = row.get("reviewer", {})
        name = "" if reviewer.get("isAnonymous") else google.line(reviewer.get("displayName"))
        review.stars = stars
        review.review = original_text(row.get("comment", ""))
        review.author_name = name[:150] or "A Google user"
        review.created_at = created_at
        review.save()
    Review.objects.filter(pk__in=[review.pk for review in gone.values()]).delete()


def original_text(comment):
    """What the reviewer wrote. Google adds its own translation before or after it."""
    comment = comment.replace("\x00", "")
    if comment.startswith("(Translated by Google)") and "(Original)" in comment:
        return comment.split("(Original)", 1)[1].strip()
    return comment.split("\n\n(Translated by Google)", 1)[0].strip()


def _fill_in(provider, place):
    """Only what Google has, and never the doctor's own name."""
    address = google.address(place)
    phone = google.line(place.get("phoneNumbers", {}).get("primaryPhone"))
    fields = {
        "clinic": google.line(place.get("title"))[:150],
        "address": google.street(place)[:300],
        "city": google.line(address.get("locality"))[:100],
        "region": google.line(address.get("administrativeArea"))[:100],
        # Part of a number would reach someone else.
        "phone": phone if len(phone) <= 32 else "",
    }
    fields = {name: value for name, value in fields.items() if value}
    point = place.get("latlng", {})
    if "latitude" in point and "longitude" in point:
        fields |= {"latitude": point["latitude"], "longitude": point["longitude"]}
    if fields:
        Provider.objects.filter(pk=provider.pk).update(**fields)


def _add_photos(clinic, photos):
    mine = clinic.provider.photos
    known = set(mine.values_list("external_id", flat=True))
    room = MAX_PHOTOS - mine.count()
    until = time.monotonic() + DOWNLOAD_SECONDS
    for key, url in photos.items():
        if room <= 0 or time.monotonic() > until:
            return
        if key in known or not (data := google.download(url, until)):
            continue
        with transaction.atomic():
            if not _locked(clinic):
                return
            try:
                add_photo(clinic.provider, data, ProviderPhoto.Source.GOOGLE, external_id=key)
            except ValueError:
                continue
            except TooManyPhotos:
                return
        room -= 1


def _refresh_photos(clinic):
    """Only those DocMe has: one that the doctor deleted here does not come back."""
    kept = ProviderPhoto.objects.filter(
        provider_id=clinic.provider_id, source=ProviderPhoto.Source.GOOGLE
    )
    rows = list(kept.values_list("pk", "external_id", "created_at"))
    if not rows:
        return
    there = ask(clinic.connection, lambda token: google.photos(token, clinic.location))
    until = time.monotonic() + DOWNLOAD_SECONDS
    now = timezone.now()
    for pk, key, created_at in rows:
        if key not in there:
            kept.filter(pk=pk).delete()
        elif created_at <= now - NEW_PHOTO_AFTER and (data := google.download(there[key], until)):
            try:
                kept.filter(pk=pk).update(jpeg=to_jpeg(data), created_at=now)
            except ValueError:
                pass


def _delete_old():
    limit = timezone.now() - KEEP_FOR
    for clinic in GoogleClinic.objects.filter(imported_at__lte=limit).exclude(name=NO_NAME):
        with transaction.atomic():
            old = GoogleClinic.objects.filter(pk=clinic.pk, imported_at__lte=limit)
            if old.update(name=NO_NAME, review_count=0, average_rating=None):
                clinic.delete_content()
    ProviderPhoto.objects.filter(
        source=ProviderPhoto.Source.GOOGLE, created_at__lte=limit
    ).delete()
