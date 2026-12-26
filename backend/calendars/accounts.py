"""Calendars in the Google and Microsoft accounts that doctors connect."""

import re
from datetime import UTC, date, datetime, time
from urllib.parse import quote

import requests

from connections.models import Service
from connections.oauth import NeedsSignIn, access_token, expire

from .models import Calendar
from .problems import NotConnected, NotFound, Problem, Refused

# To connect, and between two parts of an answer.
TIMEOUT = (5, 10)

# What DocMe writes can be recognised in every calendar it turns up in: by the key
# (see VisitEvent), which Google also makes the iCal UID of, and by the UID in the feed.
OWN_ID = re.compile(r"docme[0-9a-f]{32}(@google\.com)?|.*@docme", re.DOTALL)


def is_own(*ids):
    # Exchange wraps the UID of an event that came from a file or a feed in hex.
    return any(OWN_ID.fullmatch(i) or b"@docme".hex() in i.lower() for i in ids if i)


def day_start(day, zone):
    return datetime.combine(day, time.min, tzinfo=zone).astimezone(UTC)


def utc(moment):
    return moment.astimezone(UTC).strftime("%Y-%m-%dT%H:%M:%S")


class _Account:
    headers = {}

    def __init__(self, connection):
        self._connection = connection
        self._session = requests.Session()

    @property
    def _name(self):
        return self._connection.get_service_display()

    def _send(self, method, url, ignore=(), **kwargs):
        """The JSON of the answer, or None when its status is one of [ignore]."""
        response = self._answer(method, url, kwargs)
        if response.status_code == 401:
            # The permission can be taken back while the token still looks good.
            # Asking for a new one tells whether that is so.
            expire(self._connection)
            response = self._answer(method, url, kwargs)
        status = response.status_code
        if status in ignore:
            return None
        if status == 401:
            raise self._not_connected()
        if status == 429 or status >= 500 or (status == 403 and _is_rate_limit(response)):
            raise self._no_answer()
        if status == 403:
            raise Problem(f"{self._name} does not let DocMe do this with this calendar.")
        if status in (404, 410):
            raise NotFound(f"This calendar is no longer in the {self._name} account.")
        if not response.ok:
            raise Refused(f"{self._name} did not accept a change to this calendar.")
        if status == 204:
            return {}
        try:
            return response.json()
        except requests.RequestException:
            raise self._no_answer() from None

    def _answer(self, method, url, kwargs):
        try:
            token = access_token(self._connection)
            return self._session.request(
                method,
                url,
                headers={"Authorization": f"Bearer {token}", **self.headers},
                timeout=TIMEOUT,
                **kwargs,
            )
        except NeedsSignIn:
            raise self._not_connected() from None
        except requests.RequestException:
            raise self._no_answer() from None

    def _not_connected(self):
        return NotConnected(f"Connect your {self._name} account again.")

    def _no_answer(self):
        return Problem(f"{self._name} did not answer. DocMe tries again by itself.")


def _is_rate_limit(response):
    return "ratelimitexceeded" in response.text.lower()


class GoogleAccount(_Account):
    root = "https://www.googleapis.com/calendar/v3"

    def choices(self):
        """(id, name, whether DocMe can write to it, whether it is the main one)"""
        params = {"minAccessRole": "reader", "maxResults": 250}
        while True:
            page = self._send("GET", f"{self.root}/users/me/calendarList", params=params)
            for row in page.get("items", []):
                yield self._choice(row)
            if not page.get("nextPageToken"):
                return
            params["pageToken"] = page["nextPageToken"]

    def find(self, calendar_id):
        url = f"{self.root}/users/me/calendarList/{quote(calendar_id, safe='')}"
        return self._choice(self._send("GET", url))

    def _choice(self, row):
        return (
            row["id"],
            row.get("summaryOverride") or row.get("summary") or row["id"],
            row.get("accessRole") in ("owner", "writer"),
            bool(row.get("primary")),
        )

    def busy(self, calendar_id, start, end, zone):
        """(ids, start, end) of all that keeps the doctor busy, DocMe's visits included."""
        params = {
            "singleEvents": "true",
            "timeMin": f"{utc(start)}Z",
            "timeMax": f"{utc(end)}Z",
            "maxResults": 2500,
            # With more guests than this, only the doctor is in the answer.
            "maxAttendees": 1,
            # Not the titles: DocMe has no business knowing them.
            "fields": "nextPageToken,items(id,iCalUID,status,transparency,eventType,"
            "start,end,attendees(self,responseStatus))",
        }
        while True:
            page = self._send("GET", self._events(calendar_id), params=params)
            for event in page.get("items", []):
                if (
                    event.get("status") != "cancelled"
                    # All-day events are "free" at Google unless the doctor changes
                    # that, so an all-day one that is busy is meant to be.
                    and event.get("transparency") != "transparent"
                    and event.get("eventType") != "workingLocation"
                    and not any(
                        guest.get("self") and guest.get("responseStatus") == "declined"
                        for guest in event.get("attendees", [])
                    )
                ):
                    yield (
                        (event.get("id"), event.get("iCalUID")),
                        _google_time(event["start"], zone),
                        _google_time(event["end"], zone),
                    )
            if not page.get("nextPageToken"):
                return
            params["pageToken"] = page["nextPageToken"]

    def add(self, calendar_id, visit, title, place, is_retry):
        """Returns the id and the iCal UID. Safe to repeat."""
        body = {
            "id": visit.key,
            "summary": title,
            "location": place,
            # Others who see this calendar see that the doctor is busy, not with whom.
            "visibility": "private",
            **self._times(visit),
        }
        # 409: it was added before, but the answer got lost.
        if self._send("POST", self._events(calendar_id), ignore=(409,), json=body) is None:
            self.move(calendar_id, visit.key, visit)
        return visit.key, f"{visit.key}@google.com"

    def move(self, calendar_id, event_id, visit):
        url = f"{self._events(calendar_id)}/{quote(event_id, safe='')}"
        found = self._send("GET", url, ignore=(404, 410), params={"fields": "status"})
        # What the doctor deleted stays deleted.
        if found and found.get("status") != "cancelled":
            self._send("PATCH", url, ignore=(404, 410), json=self._times(visit))

    def remove(self, calendar_id, event_id, key):
        url = f"{self._events(calendar_id)}/{quote(event_id or key, safe='')}"
        self._send("DELETE", url, ignore=(404, 410))

    def _events(self, calendar_id):
        return f"{self.root}/calendars/{quote(calendar_id, safe='')}/events"

    def _times(self, visit):
        return {
            "start": {"dateTime": f"{utc(visit.starts_at)}Z"},
            "end": {"dateTime": f"{utc(visit.ends_at)}Z"},
        }


def _google_time(value, zone):
    if "date" in value:
        return day_start(date.fromisoformat(value["date"]), zone)
    return datetime.fromisoformat(value["dateTime"]).astimezone(UTC)


class MicrosoftAccount(_Account):
    root = "https://graph.microsoft.com/v1.0"
    # Ids that stay the same when the doctor moves an event to another calendar.
    headers = {"Prefer": 'IdType="ImmutableId", outlook.timezone="UTC"'}
    key_property = "String {5d0c1a52-6f0e-4c8b-9a53-0f3f7f1f6c11} Name DocMeVisit"

    def choices(self):
        params = {"$select": "id,name,canEdit,isDefaultCalendar", "$top": 100}
        for row in self._pages(f"{self.root}/me/calendars", params):
            yield self._choice(row)

    def find(self, calendar_id):
        params = {"$select": "id,name,canEdit,isDefaultCalendar"}
        return self._choice(self._send("GET", self._calendar(calendar_id), params=params))

    def _choice(self, row):
        return (
            row["id"],
            row.get("name") or "Calendar",
            bool(row.get("canEdit")),
            bool(row.get("isDefaultCalendar")),
        )

    def busy(self, calendar_id, start, end, zone):
        params = {
            "startDateTime": f"{utc(start)}Z",
            "endDateTime": f"{utc(end)}Z",
            "$select": "id,iCalUId,transactionId,start,end,isAllDay,isCancelled,showAs,"
            "responseStatus",
            "$top": 500,
        }
        for event in self._pages(f"{self._calendar(calendar_id)}/calendarView", params):
            if (
                not event.get("isCancelled")
                # All-day events are "free" in Outlook too unless the doctor changes it.
                # Working elsewhere is where they are, not something they are busy with.
                and event.get("showAs") not in ("free", "workingElsewhere")
                and (event.get("responseStatus") or {}).get("response") != "declined"
            ):
                all_day = bool(event.get("isAllDay"))
                yield (
                    (event.get("id"), event.get("iCalUId"), event.get("transactionId")),
                    _microsoft_time(event["start"], all_day, zone),
                    _microsoft_time(event["end"], all_day, zone),
                )

    def add(self, calendar_id, visit, title, place, is_retry):
        # Microsoft does not say what it answers to a repeated transactionId, so after
        # a lost answer this looks first.
        found = self._find_event(calendar_id, visit.key) if is_retry else None
        if found is None:
            body = {
                "subject": title,
                "location": {"displayName": place},
                "sensitivity": "private",
                "showAs": "busy",
                "transactionId": visit.key,
                "singleValueExtendedProperties": [
                    {"id": self.key_property, "value": visit.key}
                ],
                **self._times(visit),
            }
            url = f"{self._calendar(calendar_id)}/events"
            made = self._send("POST", url, ignore=(409,), json=body)
            if made is not None:
                return made["id"], made.get("iCalUId", "")
            found = self._find_event(calendar_id, visit.key)
            if found is None:
                # Added before, and deleted by the doctor since.
                return visit.key, ""
        self.move(calendar_id, found["id"], visit)
        return found["id"], found.get("iCalUId", "")

    def move(self, calendar_id, event_id, visit):
        # 404: the doctor deleted it, and it stays deleted.
        self._send("PATCH", self._event(event_id), ignore=(404, 410), json=self._times(visit))

    def remove(self, calendar_id, event_id, key):
        if not event_id:
            found = self._find_event(calendar_id, key)
            if found is None:
                return
            event_id = found["id"]
        self._send("DELETE", self._event(event_id), ignore=(404, 410))

    def _find_event(self, calendar_id, key):
        params = {
            "$filter": f"singleValueExtendedProperties/Any(ep: ep/id eq '{self.key_property}'"
            f" and ep/value eq '{key}')",
            "$select": "id,iCalUId",
        }
        page = self._send("GET", f"{self._calendar(calendar_id)}/events", params=params)
        return next(iter(page.get("value", [])), None)

    def _pages(self, url, params):
        while url:
            page = self._send("GET", url, params=params)
            yield from page.get("value", [])
            # It has the parameters in it already.
            url, params = page.get("@odata.nextLink"), None
            if url and not url.startswith(f"{self.root}/"):
                raise self._no_answer()

    def _calendar(self, calendar_id):
        return f"{self.root}/me/calendars/{quote(calendar_id, safe='')}"

    def _event(self, event_id):
        return f"{self.root}/me/events/{quote(event_id, safe='')}"

    def _times(self, visit):
        return {
            "start": {"dateTime": utc(visit.starts_at), "timeZone": "UTC"},
            "end": {"dateTime": utc(visit.ends_at), "timeZone": "UTC"},
        }


def _microsoft_time(value, all_day, zone):
    # It has seven decimals.
    moment = datetime.fromisoformat(value["dateTime"][:19])
    if all_day and moment.time() == time.min:
        return day_start(moment.date(), zone)
    return moment.replace(tzinfo=UTC)


KINDS = {
    Service.GOOGLE_CALENDAR.value: Calendar.Kind.GOOGLE,
    Service.MICROSOFT_CALENDAR.value: Calendar.Kind.MICROSOFT,
}


def account_for(connection):
    if connection.service == Service.GOOGLE_CALENDAR:
        return GoogleAccount(connection)
    return MicrosoftAccount(connection)
