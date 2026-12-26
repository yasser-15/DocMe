"""Google Calendar and Microsoft Graph as far as DocMe uses them, for the tests."""

import json
from datetime import datetime, timedelta
from unittest import mock
from urllib.parse import parse_qs, unquote, urlsplit

import requests
from django.test import override_settings
from django.utils import timezone

from connections.crypto import encrypt
from connections.models import Connection

oauth_clients = override_settings(
    OAUTH_CLIENTS={
        "google": ("google-id", "google-secret"),
        "microsoft": ("microsoft-id", "microsoft-secret"),
    }
)


def connect(user, service="google_calendar", **fields):
    return Connection.objects.create(
        user=user,
        service=service,
        **{
            "account": "doctor@example.com",
            "access_token": encrypt("access-1"),
            "refresh_token": encrypt("refresh-1"),
            "expires_at": timezone.now() + timedelta(days=400),
            **fields,
        },
    )


def answer(status=200, body=None):
    response = requests.Response()
    response.status_code = status
    response._content = b"" if body is None else json.dumps(body).encode()
    return response


class Outside:
    """Takes the place of the network below `requests`. Anything without an answer here
    fails the test."""

    def __init__(self, test):
        self.requests = []
        # What to answer or raise in place of the real answer, per "METHOD /path part".
        self.broken = {}
        # Does what is asked, but the answer never arrives.
        self.loses_answers = False
        self.token_answers = []
        self.tokens = {"access-1"}
        patcher = mock.patch(
            "requests.adapters.HTTPAdapter.send", lambda _, request, **kw: self._send(request, kw)
        )
        patcher.start()
        test.addCleanup(patcher.stop)

    def _send(self, request, options):
        assert options["timeout"], "Every request needs a time-out."
        parts = urlsplit(request.url)
        path = unquote(parts.path)
        query = {name: values[0] for name, values in parse_qs(parts.query).items()}
        self.requests.append(f"{request.method} {path}")
        if path.endswith("/token"):
            sent = {name: values[0] for name, values in parse_qs(request.body).items()}
            response = self.token_answers.pop(0)
            response = response(sent) if callable(response) else response
        else:
            response = next(
                (
                    result
                    for key, result in self.broken.items()
                    if f"{request.method} {path}".startswith(key)
                ),
                None,
            )
            if response is None:
                token = request.headers["Authorization"].removeprefix("Bearer ")
                body = json.loads(request.body) if request.body else None
                response = (
                    self.answer(request.method, path, query, body, request.headers)
                    if token in self.tokens
                    else answer(401)
                )
        if isinstance(response, Exception):
            raise response
        if self.loses_answers and request.method != "GET":
            raise requests.ReadTimeout("The answer got lost.")
        response.request, response.url = request, request.url
        return response

    def answer(self, method, path, query, body, headers):
        raise AssertionError(f"Nothing should be asked: {method} {path}")


class FakeGoogle(Outside):
    page_size = 100

    def __init__(self, test):
        super().__init__(test)
        self.calendars = {
            "doctor@example.com": {"summary": "Dr. One", "accessRole": "owner", "primary": True}
        }
        self.events = {"doctor@example.com": {}}

    def add(self, event_id, start, end, calendar="doctor@example.com", **fields):
        def value(moment):
            is_time = isinstance(moment, datetime)
            return {"dateTime" if is_time else "date": moment.isoformat()}

        self.events[calendar][event_id] = {
            "id": event_id,
            "iCalUID": f"{event_id}@google.com",
            "status": "confirmed",
            "start": value(start),
            "end": value(end),
            **fields,
        }

    def answer(self, method, path, query, body, headers):
        path = path.removeprefix("/calendar/v3/")
        if path.startswith("users/me/calendarList"):
            return self._calendar_list(path.removeprefix("users/me/calendarList").strip("/"))
        calendar, _, event_id = path.removeprefix("calendars/").partition("/events")
        events = self.events.get(calendar)
        event_id = event_id.strip("/")
        if events is None:
            return answer(404)
        if method == "GET" and not event_id:
            assert query["singleEvents"] == "true"
            assert "summary" not in query["fields"]
            found = [e for e in events.values() if e["status"] != "cancelled"]
            first = int(query.get("pageToken", 0))
            page = {"items": found[first : first + self.page_size]}
            if len(found) > first + self.page_size:
                page["nextPageToken"] = str(first + self.page_size)
            return answer(200, page)
        if method == "POST":
            if body["id"] in events:
                return answer(409)
            events[body["id"]] = {
                "iCalUID": f"{body['id']}@google.com",
                "status": "confirmed",
                **body,
            }
            return answer(200, events[body["id"]])
        if event_id not in events:
            return answer(404)
        if method == "GET":
            return answer(200, {"status": events[event_id]["status"]})
        if events[event_id]["status"] == "cancelled":
            return answer(410)
        if method == "PATCH":
            events[event_id].update(body)
            return answer(200, events[event_id])
        events[event_id]["status"] = "cancelled"
        return answer(204)

    def _calendar_list(self, calendar_id):
        if not calendar_id:
            rows = [{"id": i, **fields} for i, fields in self.calendars.items()]
            return answer(200, {"items": rows})
        if calendar_id not in self.calendars:
            return answer(404)
        return answer(200, {"id": calendar_id, **self.calendars[calendar_id]})

    def visits(self, calendar="doctor@example.com"):
        """What DocMe added and is still there."""
        return [
            event
            for event in self.events[calendar].values()
            if event["id"].startswith("docme") and event["status"] != "cancelled"
        ]


class FakeMicrosoft(Outside):
    page_size = 100
    root = "https://graph.microsoft.com/v1.0"

    def __init__(self, test):
        super().__init__(test)
        main = {"name": "Calendar", "canEdit": True, "isDefaultCalendar": True}
        self.calendars = {"cal-1": main}
        self.events = {}

    def add(self, event_id, start, end, **fields):
        self.events[event_id] = {
            "id": event_id,
            "iCalUId": f"040000008200E00074C5{event_id}",
            "start": {"dateTime": f"{start:%Y-%m-%dT%H:%M:%S}.0000000", "timeZone": "UTC"},
            "end": {"dateTime": f"{end:%Y-%m-%dT%H:%M:%S}.0000000", "timeZone": "UTC"},
            "showAs": "busy",
            "isAllDay": False,
            "isCancelled": False,
            **fields,
        }

    def answer(self, method, path, query, body, headers):
        assert "ImmutableId" in headers["Prefer"]
        path = path.removeprefix("/v1.0/me/")
        if path.startswith("events/"):
            event_id = path.removeprefix("events/")
            if event_id not in self.events:
                return answer(404)
            if method == "DELETE":
                del self.events[event_id]
                return answer(204)
            self.events[event_id].update(body)
            return answer(200, self.events[event_id])
        _, _, rest = path.partition("calendars")
        calendar, _, what = rest.strip("/").partition("/")
        if not calendar:
            rows = [{"id": i, **fields} for i, fields in self.calendars.items()]
            return answer(200, {"value": rows})
        if calendar not in self.calendars:
            return answer(404)
        if not what:
            return answer(200, {"id": calendar, **self.calendars[calendar]})
        if method == "POST":
            event_id = f"event-{len(self.requests)}"
            self.events[event_id] = {
                "id": event_id,
                "iCalUId": f"040000008200E00074C5{event_id}",
                "isAllDay": False,
                "isCancelled": False,
                **body,
            }
            return answer(201, self.events[event_id])
        if what == "events":
            return answer(
                200,
                {
                    "value": [
                        event
                        for event in self.events.values()
                        for extra in event.get("singleValueExtendedProperties", [])
                        if f"'{extra['id']}'" in query["$filter"]
                        and f"'{extra['value']}'" in query["$filter"]
                    ]
                },
            )
        assert "subject" not in query.get("$select", "")
        first = int(query.get("$skip", 0))
        rows = list(self.events.values())
        page = {"value": rows[first : first + self.page_size]}
        if len(rows) > first + self.page_size:
            page["@odata.nextLink"] = (
                f"{self.root}/me/calendars/{calendar}/calendarView?$skip={first + self.page_size}"
            )
        return answer(200, page)

    def visits(self):
        return [e for e in self.events.values() if e.get("transactionId", "").startswith("docme")]
