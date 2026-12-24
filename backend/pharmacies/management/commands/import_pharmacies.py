import json
from http.client import HTTPException
from urllib.parse import urlencode
from urllib.request import Request, urlopen

from django.core.management.base import BaseCommand, CommandError
from django.db import transaction

from pharmacies.models import Pharmacy

URL = "https://overpass-api.de/api/interpreter"
USER_AGENT = "pharmacy-import/1.0"
MAX_KM = 50
MAX_ANSWER_BYTES = 20_000_000


def fetch(latitude, longitude, km):
    """The pharmacies around a point, as Overpass describes them."""
    query = (
        "[out:json][timeout:60];"
        f'nwr["amenity"="pharmacy"](around:{km * 1000:.0f},{latitude:.6f},{longitude:.6f});'
        "out center tags;"
    )
    request = Request(
        URL, data=urlencode({"data": query}).encode(), headers={"User-Agent": USER_AGENT}
    )
    try:
        with urlopen(request, timeout=90) as response:
            answer = json.loads(response.read(MAX_ANSWER_BYTES))
    except (OSError, HTTPException) as error:
        raise CommandError(f"OpenStreetMap could not be reached: {error}")
    except ValueError:
        raise CommandError("OpenStreetMap sent an answer that could not be read. Try again later.")
    if not isinstance(answer, dict) or not isinstance(answer.get("elements"), list):
        raise CommandError("OpenStreetMap sent an answer that could not be read. Try again later.")
    # Overpass reports a query that ran out of time or memory here, with status 200.
    if "error" in str(answer.get("remark", "")):
        raise CommandError(f"OpenStreetMap could not finish: {answer['remark']}")
    return answer["elements"]


def read(element):
    """The osm_id and fields of one pharmacy, or None. Anyone can edit OpenStreetMap."""
    if not isinstance(element, dict) or not isinstance(element.get("tags"), dict):
        return None
    if element.get("type") not in ("node", "way", "relation") or type(element.get("id")) is not int:
        return None

    def text(*names):
        for name in names:
            value = str(element["tags"].get(name, ""))
            # Control characters become spaces; Postgres refuses some of them.
            value = " ".join("".join(c if c.isprintable() else " " for c in value).split())
            if value:
                return value
        return ""

    # A node has its own coordinates, the other two a centre.
    point = element if element["type"] == "node" else element.get("center")
    if not isinstance(point, dict):
        return None
    latitude, longitude = point.get("lat"), point.get("lon")
    if not all(isinstance(value, int | float) for value in (latitude, longitude)):
        return None
    name = text("name", "name:fr", "name:en")
    if not name or not (-90 <= latitude <= 90 and -180 <= longitude <= 180):
        return None

    street = f"{text('addr:housenumber')} {text('addr:street')}".strip()
    phone = text("phone", "contact:phone").split(";")[0].strip()
    return f"{element['type']}/{element['id']}", {
        "name": name[:150],
        "address": (text("addr:full") or street)[:200],
        "city": text("addr:city")[:100],
        # Part of a number would reach someone else.
        "phone": phone if len(phone) <= 32 else "",
        "latitude": latitude,
        "longitude": longitude,
    }


class Command(BaseCommand):
    help = (
        "Adds the pharmacies around a point from OpenStreetMap, or updates them. "
        "New ones do not take orders until that is turned on in the admin site."
    )

    def add_arguments(self, parser):
        parser.add_argument("latitude", type=float)
        parser.add_argument("longitude", type=float)
        parser.add_argument("--km", type=float, default=10, help="Radius, at most 50. Default: 10.")

    def handle(self, *args, latitude, longitude, km, **options):
        if not (-90 <= latitude <= 90 and -180 <= longitude <= 180):
            raise CommandError("Give a latitude from -90 to 90 and a longitude from -180 to 180.")
        if not 0 < km <= MAX_KM:
            raise CommandError(f"--km must be more than 0 and at most {MAX_KM}.")

        rows = [row for element in fetch(latitude, longitude, km) if (row := read(element))]
        added = 0
        with transaction.atomic():
            for osm_id, fields in rows:
                _, created = Pharmacy.objects.update_or_create(osm_id=osm_id, defaults=fields)
                added += created
        self.stdout.write(f"Pharmacies added: {added}, updated: {len(rows) - added}")
        self.stdout.write("Data © OpenStreetMap contributors (ODbL)")
