"""Reading a calendar from a link a doctor typed in.

Anyone can register as a doctor, so the link and what is behind it can be hostile. The
server must not be talked into calling its own network, waiting forever or running out
of memory. A link is a secret of the doctor: it is in no error and no log.
"""

import hashlib
import ipaddress
import re
import socket
import time as clock
import zoneinfo
from datetime import UTC, datetime, timedelta
from functools import lru_cache
from http.client import HTTPException
from threading import Timer
from urllib.parse import quote, urljoin, urlsplit

import certifi
import icalendar
import recurring_ical_events
from icalendar.timezone.windows_to_olson import WINDOWS_TO_OLSON
from urllib3.connection import HTTPSConnection
from urllib3.exceptions import HTTPError

from .accounts import day_start
from .problems import Problem

PORT = 443
MAX_LENGTH = 2000
MAX_BYTES = 5 * 1024 * 1024
MAX_REDIRECTS = 5
FETCH_SECONDS = 10
MAX_EVENTS = 10_000
MAX_ZONES = 50
MAX_OCCURRENCES = 20_000
EXPAND_SECONDS = 5

NOT_A_LINK = "This is not a link to a calendar. It starts with https:// and often ends in .ics."
NO_ANSWER = "The calendar behind this link did not answer. Please try again later."
STOPPED = "This link does not work. Copy it from your calendar app again."
NOT_A_CALENDAR = "There is no calendar behind this link. Look for the address in iCal format."
TOO_LARGE = "The calendar behind this link is too large for DocMe."
TOO_OFTEN = "Something in this calendar repeats too often for DocMe."
UNREADABLE = "DocMe could not read the calendar behind this link."


# The link.


def clean(url):
    """The link as it is stored and read. Raises Problem."""
    url = re.sub(r"^webcals?://", "https://", url.strip(), flags=re.IGNORECASE)
    try:
        parts = urlsplit(url)
        host = (parts.hostname or "").encode("idna").decode().rstrip(".")
        is_plain = parts.port in (None, 443) and "@" not in parts.netloc
    except ValueError:
        raise Problem(NOT_A_LINK) from None
    if parts.scheme != "https" or not is_plain or len(url) > MAX_LENGTH:
        raise Problem(NOT_A_LINK)
    # A name, and not an address such as 10.0.0.1 or [::1].
    if not re.fullmatch(r"[a-z0-9_.-]+\.[a-z][a-z0-9-]*", host):
        raise Problem(NOT_A_LINK)
    path = quote(parts.path or "/", safe="/%:@!$&'()*+,;=~")
    query = quote(parts.query, safe="/%:@!$&'()*+,;=~?")
    return f"https://{host}{path}{'?' if query else ''}{query}"


def is_public(address):
    ip = ipaddress.ip_address(address)
    if ip.version == 4:
        return ip.is_global and not ip.is_multicast
    if ip in ipaddress.ip_network("64:ff9b::/96"):
        # How a network without IPv4 reaches an IPv4 address.
        return is_public(str(ipaddress.IPv4Address(int(ip) & 0xFFFFFFFF)))
    return ip in ipaddress.ip_network("2000::/3") and ip.is_global and ip.sixtofour is None


def fetch(url):
    """The bytes behind a link from [clean]. Raises Problem."""
    until = clock.monotonic() + FETCH_SECONDS
    for _ in range(MAX_REDIRECTS + 1):
        host = urlsplit(url).hostname
        try:
            found = socket.getaddrinfo(host, PORT, type=socket.SOCK_STREAM)
        except (OSError, UnicodeError):
            raise Problem(STOPPED) from None
        addresses = list(dict.fromkeys(row[4][0] for row in found))
        if not addresses or not all(map(is_public, addresses)):
            raise Problem(STOPPED)
        redirect, body = _get(host, addresses, url, until)
        if redirect is None:
            return body
        url = clean(urljoin(url, redirect))
    raise Problem(STOPPED)


def _get(host, addresses, url, until):
    """Where it redirects to, or the bytes: (address, None) or (None, bytes)."""
    connection = _connect(host, addresses, until)
    # Every wait has its own time-out. A server that sends a byte now and then would
    # get past those, so the connection is also cut when the time is over.
    cut = Timer(max(0, until - clock.monotonic()), _cut, [connection.sock])
    cut.daemon = True
    cut.start()
    try:
        connection.request(
            "GET",
            url.removeprefix(f"https://{host}"),
            headers={
                "Host": host,
                "User-Agent": "DocMe",
                "Accept": "text/calendar, */*;q=0.5",
                "Accept-Encoding": "identity",
            },
            preload_content=False,
        )
        response = connection.getresponse()
        if response.status in (301, 302, 303, 307, 308):
            return response.headers.get("Location", ""), None
        if response.status in (401, 403, 404, 410):
            raise Problem(STOPPED)
        if response.status != 200:
            raise Problem(NO_ANSWER)
        body = bytearray()
        # Some compress it anyway; reading in parts also limits what it unpacks to.
        while part := response.read(65536, decode_content=True):
            body += part
            if len(body) > MAX_BYTES:
                raise Problem(TOO_LARGE)
    except (HTTPError, HTTPException, OSError, ValueError, AttributeError):
        # AttributeError: from http.client, when the connection is cut while it reads.
        raise Problem(NO_ANSWER) from None
    finally:
        cut.cancel()
        connection.close()
    if clock.monotonic() >= until:
        raise Problem(NO_ANSWER)
    return None, bytes(body)


def _connect(host, addresses, until):
    """Connects to one of exactly these addresses, which were checked. Looking the name
    up again could give another one. The certificate still has to be for the name."""
    for address in addresses[:3]:
        left = until - clock.monotonic()
        if left <= 0:
            break
        connection = HTTPSConnection(
            address,
            PORT,
            timeout=min(5, left),
            cert_reqs="CERT_REQUIRED",
            ca_certs=certifi.where(),
            server_hostname=host,
            assert_hostname=host,
        )
        try:
            connection.connect()
            return connection
        except (HTTPError, OSError, ValueError):
            # ValueError: a certificate for another name.
            connection.close()
    raise Problem(NO_ANSWER)


def _cut(sock):
    try:
        sock.shutdown(socket.SHUT_RDWR)
    except OSError:
        pass  # Closed in the meantime.


# The calendar.


def busy(content, start, end, zone):
    """(ids, start, end) of all in an iCal file that keeps the doctor busy between
    [start] and [end]. Raises Problem."""
    text = content.decode("utf-8-sig", errors="replace").strip()
    # A file that was cut off would make the doctor look free.
    if text[:15].upper() != "BEGIN:VCALENDAR" or text[-13:].upper() != "END:VCALENDAR":
        raise Problem(NOT_A_CALENDAR)
    needed, zone_of_floating = _reduce(text, start, end, zone)
    until = clock.monotonic() + EXPAND_SECONDS
    count = 0
    try:
        calendar = icalendar.Calendar.from_ical(needed)
        # Skips an event that makes no sense, so that it does not hide the others.
        query = recurring_ical_events.of(calendar, skip_bad_series=True)
        # A day more on both sides: times without a zone are compared as if in UTC.
        margin = timedelta(days=1)
        for series in query.series:
            for occurrence in series.between(start - margin, end + margin):
                count += 1
                if count > MAX_OCCURRENCES or clock.monotonic() > until:
                    raise Problem(TOO_LARGE)
                event = occurrence.as_component(False)
                if _is_busy(event):
                    yield (
                        (str(event.get("UID", "")),),
                        _moment(occurrence.start, zone, zone_of_floating),
                        _moment(occurrence.end, zone, zone_of_floating),
                    )
            if clock.monotonic() > until:
                raise Problem(TOO_LARGE)
    except (ValueError, TypeError, KeyError, AttributeError, OverflowError, RecursionError):
        raise Problem(UNREADABLE) from None


def _is_busy(event):
    shown = str(event.get("TRANSP", "")).upper()
    outlook = str(event.get("X-MICROSOFT-CDO-BUSYSTATUS", "")).upper()
    if str(event.get("STATUS", "")).upper() == "CANCELLED":
        return False
    if shown == "TRANSPARENT" or outlook in ("FREE", "WORKINGELSEWHERE"):
        return False
    if isinstance(event["DTSTART"].dt, datetime):
        return True
    # The standard says busy when nothing is said. But Google, Outlook and Apple all
    # make an all-day event "free" by themselves, and an app that says nothing mostly
    # has birthdays and holidays. So it only blocks the day when it says so.
    return shown == "OPAQUE" or outlook in ("BUSY", "OOF", "TENTATIVE")


def _moment(value, zone, zone_of_floating):
    if not isinstance(value, datetime):
        return day_start(value, zone)
    if value.tzinfo is None:
        value = value.replace(tzinfo=zone_of_floating)
    return value.astimezone(UTC)


_EVENT_LINES = {
    "UID", "DTSTART", "DTEND", "DURATION", "RRULE", "RDATE", "EXDATE", "RECURRENCE-ID",
    "SEQUENCE", "STATUS", "TRANSP", "X-MICROSOFT-CDO-BUSYSTATUS",
}  # fmt: skip
_ZONE_LINES = {
    "BEGIN", "END", "TZID", "DTSTART", "RRULE", "RDATE", "TZOFFSETFROM", "TZOFFSETTO",
}  # fmt: skip
_NAME = re.compile(r"([A-Za-z0-9-]+)[;:]")
_TZID = re.compile(r';TZID=("[^"]*"|[^;:]*)', re.IGNORECASE)


def _reduce(text, start, end, zone):
    """The same calendar with only what [busy] needs, and the zone that times without
    one are in.

    Reading everything would take a minute for a large calendar. This also leaves out
    what would never finish, and gives every zone a name of its own: the iCal library
    remembers zones by name for the whole server, so one doctor's "Custom" would
    otherwise be used for the next one's.
    """
    first = (start - timedelta(days=2)).strftime("%Y%m%d")
    last = (end + timedelta(days=2)).strftime("%Y%m%d")
    events, zones, calendar_zone = [], {}, None
    block, inside, depth = [], None, 0
    for line in re.split(r"\r?\n", re.sub(r"\r?\n[ \t]", "", text)):
        match = _NAME.match(line)
        if match is None:
            continue
        name = match[1].upper()
        value = line[match.end() :].strip().upper()
        if inside is None:
            if name == "BEGIN" and value in ("VEVENT", "VTIMEZONE"):
                block, inside, depth = [], value, 0
            elif name == "X-WR-TIMEZONE":
                calendar_zone = _known_zone(line.partition(":")[2])
        elif name == "END" and value == inside:
            if inside == "VTIMEZONE":
                _add_zone(zones, block)
            elif _may_matter(block, first, last):
                events.append(block)
                if len(events) > MAX_EVENTS:
                    raise Problem(TOO_LARGE)
            inside = None
        elif inside == "VTIMEZONE":
            if name in _ZONE_LINES:
                block.append((name, line))
        elif name in ("BEGIN", "END"):
            depth += 1 if name == "BEGIN" else -1  # An alarm in an event.
        elif depth == 0 and name in _EVENT_LINES:
            block.append((name, line))

    used = {}

    def rename(match):
        tzid = match[1].strip('"')
        if known := _known_zone(tzid):
            return f";TZID={known}"
        if tzid not in zones:
            return ""  # As if it had no zone.
        used[tzid] = zones[tzid]
        return f";TZID={zones[tzid][0]}"

    body = []
    for block in events:
        body += ["BEGIN:VEVENT", *(_TZID.sub(rename, line) for _, line in block), "END:VEVENT"]
    head = ["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:DocMe"]
    if calendar_zone:
        head.append(f"X-WR-TIMEZONE:{calendar_zone}")
        zone = zoneinfo.ZoneInfo(calendar_zone)
    for name, definition in used.values():
        head += ["BEGIN:VTIMEZONE", f"TZID:{name}", *definition, "END:VTIMEZONE"]
    return "\r\n".join([*head, *body, "END:VCALENDAR", ""]), zone


def _add_zone(zones, block):
    tzid = next((line.partition(":")[2].strip() for name, line in block if name == "TZID"), "")
    definition = [line for name, line in block if name != "TZID"]
    rules = [line.upper() for name, line in block if name == "RRULE"]
    if len(zones) < MAX_ZONES and all("FREQ=YEARLY" in rule for rule in rules):
        digest = hashlib.sha256("\n".join(definition).encode()).hexdigest()
        zones[tzid] = f"docme-{digest}", definition


def _may_matter(block, first, last):
    """Whether an event can fall between two days, written like 20270104."""
    lines = dict(block)
    if "RRULE" in lines:
        rule = lines["RRULE"].upper().rpartition(":")[2]
        parts = dict(part.partition("=")[::2] for part in rule.split(";"))
        # Every minute is more than anyone has in a calendar, and enough to keep the
        # server busy for hours.
        if (
            parts.get("FREQ") not in ("DAILY", "WEEKLY", "MONTHLY", "YEARLY")
            or any("," in parts.get(name, "") for name in ("BYHOUR", "BYMINUTE", "BYSECOND"))
            or sum(name == "RRULE" for name, _ in block) > 1
        ):
            raise Problem(TOO_OFTEN)
        return True
    if "RDATE" in lines or "RECURRENCE-ID" in lines:
        return True

    def day(name):
        return lines[name].rpartition(":")[2].strip()[:8]

    if "DTSTART" not in lines or day("DTSTART") > last:
        return False
    if "DTEND" in lines:
        return day("DTEND") >= first
    return "DURATION" in lines or day("DTSTART") >= first


@lru_cache(maxsize=1)
def _all_zones():
    return zoneinfo.available_timezones()


def _known_zone(tzid):
    """The usual name of a time zone, or None. Outlook writes "Romance Standard Time",
    and some apps put their own name before it: /example.org/Europe/Paris."""
    name = tzid.strip().strip('"').strip("/")
    name = WINDOWS_TO_OLSON.get(name, name)
    parts = name.split("/")
    candidates = ("/".join(parts[i:]) for i in range(len(parts)))
    return next((c for c in candidates if c in _all_zones()), None)
