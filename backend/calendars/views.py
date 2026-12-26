import time as clock
from datetime import timedelta

import icalendar
from django.db import transaction
from django.db.models import F
from django.http import HttpResponse, JsonResponse
from django.utils import timezone
from django.views.decorators.http import require_safe
from rest_framework import serializers, status
from rest_framework.exceptions import NotFound, ValidationError
from rest_framework.response import Response
from rest_framework.throttling import UserRateThrottle
from rest_framework.views import APIView

from accounts.permissions import IsProvider
from care.booking import HORIZON_DAYS
from care.models import Appointment, Provider
from care.provider_views import own_provider
from care.views import Conflict, validated
from connections.crypto import encrypt
from connections.views import OutsideServiceDown

from . import links, problems
from .accounts import KINDS, account_for
from .models import BusyTime, Calendar, VisitFeed, new_token
from .sync import (
    KEPT,
    link_of,
    merged,
    read_link,
    remove_visits,
    save_busy,
    sync_calendar,
    visit_place,
    visit_title,
)

MAX_CALENDARS = 10
FEED_PAST_DAYS = 30
# How long a request goes on with new work. What it is waiting for then can take a bit
# longer, and the whole has to stay within the time-out of the web server.
WORK_SECONDS = 10


class CalendarThrottle(UserRateThrottle):
    """Each of these requests makes the server wait for others."""

    scope = "calendars"
    rate = "120/hour"

    def allow_request(self, request, view):
        return request.method in ("GET", "DELETE") or super().allow_request(request, view)


class CalendarSerializer(serializers.ModelSerializer):
    class Meta:
        model = Calendar
        # Never the link, which is a secret.
        fields = ["id", "kind", "name", "adds_visits", "synced_at", "problem"]


class AccountCalendarSerializer(serializers.Serializer):
    service = serializers.ChoiceField(list(KINDS))
    external_id = serializers.CharField(max_length=300)
    adds_visits = serializers.BooleanField(default=False)


class LinkSerializer(serializers.Serializer):
    url = serializers.CharField(max_length=links.MAX_LENGTH)
    name = serializers.CharField(max_length=200, allow_blank=True, default="")


class ChangeSerializer(serializers.Serializer):
    adds_visits = serializers.BooleanField()


class ChoicesQuerySerializer(serializers.Serializer):
    service = serializers.ChoiceField(list(KINDS))


class BusyQuerySerializer(serializers.Serializer):
    def get_fields(self):  # `from` cannot be the name of an attribute.
        return {
            "from": serializers.DateTimeField(required=False),
            "to": serializers.DateTimeField(required=False),
        }


def own_calendars(provider):
    feed, _ = VisitFeed.objects.get_or_create(provider=provider)
    return Response(
        {
            "results": CalendarSerializer(provider.calendars.all(), many=True).data,
            "feed_path": f"/api/calendar-feed/{feed.token}.ics",
        }
    )


def own_calendar(request, calendar_id):
    calendar = (
        own_provider(request)
        .calendars.select_related("connection", "provider")
        .filter(pk=calendar_id)
        .first()
    )
    if calendar is None:
        raise NotFound("This calendar could not be found.")
    return calendar


def own_account(request, service):
    connection = request.user.connections.filter(service=service).first()
    if connection is None:
        raise Conflict("Connect this account first.")
    return connection


def ask(question):
    """What an outside account answers, with its problems as answers to the app."""
    try:
        return question()
    except problems.NotConnected as problem:
        raise Conflict(str(problem))
    except problems.NotFound as problem:
        raise ValidationError({"external_id": [str(problem)]})
    except problems.Problem as problem:
        raise OutsideServiceDown(str(problem))


def check_can_write(can_write):
    if not can_write:
        raise ValidationError(
            {"adds_visits": ["DocMe may only read this calendar. Choose one of your own."]}
        )


def check_new(provider, connection=None, external_id="", url=""):
    calendars = list(provider.calendars.all())
    if any(
        c.connection_id == connection.pk and c.external_id == external_id
        if connection
        else c.url and link_of(c) == url
        for c in calendars
    ):
        raise Conflict("This calendar is already added.")
    if len(calendars) >= MAX_CALENDARS:
        raise Conflict(f"You can add up to {MAX_CALENDARS} calendars.")


class CalendarListView(APIView):
    permission_classes = [IsProvider]
    throttle_classes = [CalendarThrottle]

    def get(self, request):
        return own_calendars(own_provider(request))

    def post(self, request):
        provider = own_provider(request)
        is_link = isinstance(request.data, dict) and "url" in request.data
        add = self._add_link if is_link else self._add_from_account
        calendar = add(request, provider)
        return Response(CalendarSerializer(calendar).data, status=status.HTTP_201_CREATED)

    def _add_from_account(self, request, provider):
        wanted = validated(AccountCalendarSerializer, request.data)
        connection = own_account(request, wanted["service"])
        check_new(provider, connection, wanted["external_id"])
        external_id, name, can_write, _ = ask(
            lambda: account_for(connection).find(wanted["external_id"])
        )
        if wanted["adds_visits"]:
            check_can_write(can_write)
        with transaction.atomic():
            Provider.objects.select_for_update(of=("self",)).get(pk=provider.pk)
            check_new(provider, connection, external_id)
            calendar = provider.calendars.create(
                kind=KINDS[wanted["service"]],
                connection=connection,
                external_id=external_id,
                name=name[:200],
                adds_visits=wanted["adds_visits"],
            )
        sync_calendar(calendar, clock.monotonic() + WORK_SECONDS)
        return calendar

    def _add_link(self, request, provider):
        wanted = validated(LinkSerializer, request.data)
        try:
            url = links.clean(wanted["url"])
            check_new(provider, url=url)
            busy = read_link(url, provider)
        except problems.Problem as problem:
            raise ValidationError({"url": [str(problem)]})
        with transaction.atomic():
            Provider.objects.select_for_update(of=("self",)).get(pk=provider.pk)
            check_new(provider, url=url)
            calendar = provider.calendars.create(
                kind=Calendar.Kind.LINK,
                url=encrypt(url),
                name=wanted["name"] or "Calendar",
                synced_at=timezone.now(),
            )
            save_busy(calendar, busy)
        return calendar


class CalendarView(APIView):
    permission_classes = [IsProvider]
    throttle_classes = [CalendarThrottle]

    def patch(self, request, calendar_id):
        calendar = own_calendar(request, calendar_id)
        adds_visits = validated(ChangeSerializer, request.data)["adds_visits"]
        if calendar.kind == Calendar.Kind.LINK:
            raise ValidationError({"adds_visits": ["DocMe can only read a link."]})
        if adds_visits != calendar.adds_visits:
            if adds_visits:
                found = ask(lambda: account_for(calendar.connection).find(calendar.external_id))
                check_can_write(found[2])
            calendar.adds_visits = adds_visits
            calendar.save(update_fields=["adds_visits"])
            sync_calendar(calendar, clock.monotonic() + WORK_SECONDS)
        return Response(CalendarSerializer(calendar).data)

    def delete(self, request, calendar_id):
        calendar = own_calendar(request, calendar_id)
        remove_visits([calendar], WORK_SECONDS)
        calendar.delete()
        return Response(status=status.HTTP_204_NO_CONTENT)


class ChoiceListView(APIView):
    permission_classes = [IsProvider]

    def get(self, request):
        own_provider(request)
        service = validated(ChoicesQuerySerializer, request.query_params)["service"]
        connection = own_account(request, service)
        added = set(connection.calendars.values_list("external_id", flat=True))
        found = ask(lambda: list(account_for(connection).choices()))
        return Response(
            {
                "results": [
                    {
                        "id": external_id,
                        "name": name,
                        "detail": (
                            "Main calendar" if is_main else "" if can_write else "Read only"
                        ),
                    }
                    for external_id, name, can_write, is_main in found
                    if external_id not in added
                ]
            }
        )


class SyncView(APIView):
    permission_classes = [IsProvider]
    throttle_classes = [CalendarThrottle]

    def post(self, request):
        provider = own_provider(request)
        until = clock.monotonic() + WORK_SECONDS
        # The longest ago first, so that asking again gets to those there was no time for.
        calendars = provider.calendars.select_related("connection", "provider")
        for calendar in calendars.order_by(F("synced_at").asc(nulls_first=True)):
            if clock.monotonic() > until:
                break
            sync_calendar(calendar, until)
        return own_calendars(provider)


class FeedResetView(APIView):
    permission_classes = [IsProvider]

    def post(self, request):
        provider = own_provider(request)
        VisitFeed.objects.update_or_create(provider=provider, defaults={"token": new_token()})
        return own_calendars(provider)


class BusyView(APIView):
    permission_classes = [IsProvider]

    def get(self, request):
        provider = own_provider(request)
        query = validated(BusyQuerySerializer, request.query_params)
        start = query.get("from", timezone.now())
        end = query.get("to", start + timedelta(days=HORIZON_DAYS))
        times = BusyTime.objects.filter(
            calendar__provider=provider, ends_at__gt=start, starts_at__lt=end
        ).values_list("starts_at", "ends_at")
        to_json = serializers.DateTimeField().to_representation
        return Response(
            {
                "results": [
                    {"starts_at": to_json(begins), "ends_at": to_json(ends)}
                    for begins, ends in merged(times)
                ]
            }
        )


@require_safe
def visit_feed(request, token):
    """For calendar apps, which cannot sign in: whoever has the address can read it.

    Not a view of the REST framework, which refuses an app that asks for text/calendar.
    """
    feed = VisitFeed.objects.filter(token=token).first()
    if feed is None:
        return JsonResponse({"detail": "Not found."}, status=404)
    now = timezone.now()
    calendar = icalendar.Calendar()
    calendar.add("prodid", "-//DocMe//Visits//EN")
    calendar.add("version", "2.0")
    calendar.add("method", "PUBLISH")
    calendar.add("x-wr-calname", "DocMe visits")
    calendar.add("refresh-interval", timedelta(minutes=15), parameters={"value": "DURATION"})
    calendar.add("x-published-ttl", "PT15M")
    visits = Appointment.objects.filter(
        provider=feed.provider_id,
        status__in=KEPT,
        ends_at__gt=now - timedelta(days=FEED_PAST_DAYS),
    ).select_related("patient")
    for visit in visits.order_by("starts_at"):
        event = icalendar.Event()
        # The UID never changes, and the newest copy wins: so a visit that moved is moved.
        # It also tells DocMe not to read its own visits as busy times.
        event.add("uid", f"{visit.pk}@docme")
        event.add("dtstamp", now)
        event.add("last-modified", now)
        event.add("dtstart", visit.starts_at)
        event.add("dtend", visit.ends_at)
        event.add("summary", visit_title(visit))
        if place := visit_place(visit):
            event.add("location", place)
        event.add("class", "PRIVATE")
        event.add("transp", "OPAQUE")
        calendar.add_component(event)
    response = HttpResponse(calendar.to_ical(), content_type="text/calendar; charset=utf-8")
    response["Cache-Control"] = "private, no-store"
    response["X-Robots-Tag"] = "noindex"
    return response
