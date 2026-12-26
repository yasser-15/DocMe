"""What DocMe reads at Google Business Profile. It never changes anything there."""

import re
import time
from urllib.parse import urlsplit

import requests

ACCOUNTS = "https://mybusinessaccountmanagement.googleapis.com/v1/accounts"
INFORMATION = "https://mybusinessbusinessinformation.googleapis.com/v1/"
# Reviews and photos are still only in the old API; the new one for reviews is an alpha
# that Google says not to use yet.
OLD = "https://mybusiness.googleapis.com/v4/"

TIMEOUT = 15
MAX_PAGES = 20
# Google allows keeping "limited amounts". This is also one page, and only the first
# page is sure to be complete.
REVIEWS_KEPT = 50
MAX_PHOTO_BYTES = 15_000_000
PHOTO_HOST = re.compile(r"lh\d+\.(googleusercontent|ggpht)\.com")

NO_ACCESS = "Google has not given DocMe access to Google Business yet. Please try again later."


class GoogleProblem(Exception):
    """The message is written for the doctor."""


class SignInRefused(Exception):
    """Google does not accept the permission any more, or it is not enough."""


def locations(token):
    """Every clinic in the doctor's accounts. The id names the account too, because
    the old API needs it."""
    found = {}
    for account in _pages(token, ACCOUNTS, "accounts", pageSize=20):
        for place in _pages(
            token,
            f"{INFORMATION}{account['name']}/locations",
            "locations",
            pageSize=100,
            readMask="name,title,storefrontAddress",
        ):
            # The same clinic can be in an account and in a group.
            found.setdefault(place["name"], (account["name"], place))
    return [
        {
            "id": f"{account}/{name}",
            "name": line(place.get("title")),
            "detail": ", ".join(
                part for part in (street(place), line(address(place).get("locality"))) if part
            ),
        }
        for name, (account, place) in found.items()
    ]


def details(token, location):
    name = location[location.index("locations/") :]
    mask = "title,phoneNumbers,storefrontAddress,latlng"
    return _get(token, INFORMATION + name, readMask=mask)


def reviews(token, location):
    """The newest reviews, with Google's own count and average of all of them."""
    return _get(token, f"{OLD}{location}/reviews", pageSize=REVIEWS_KEPT)


def photos(token, location):
    """Google's key of each photo of the clinic → where it is, the cover first."""
    items = _get(token, f"{OLD}{location}/media", pageSize=2500).get("mediaItems", [])
    items.sort(key=lambda item: item.get("locationAssociation", {}).get("category") != "COVER")
    return {
        item["name"].split("/media/")[-1]: item["googleUrl"]
        for item in items
        # One with an attribution may not be shown without it, and DocMe has no place for it.
        if item.get("mediaFormat") == "PHOTO"
        and item.get("googleUrl")
        and not item.get("attribution")
    }


def download(url, until):
    """The photo, or None. [until] is on the clock of time.monotonic."""
    parts = urlsplit(url)
    if parts.scheme != "https" or not PHOTO_HOST.fullmatch(parts.netloc):
        return None
    data = bytearray()
    try:
        with requests.get(url, stream=True, timeout=5, allow_redirects=False) as response:
            if response.status_code != 200:
                return None
            for chunk in response.iter_content(64 * 1024):
                data += chunk
                if len(data) > MAX_PHOTO_BYTES or time.monotonic() > until:
                    return None
    except requests.RequestException:
        return None
    return bytes(data)


def line(value):
    """On one line, without control characters; Postgres refuses some of them."""
    return " ".join("".join(c if c.isprintable() else " " for c in str(value or "")).split())


def address(place):
    return place.get("storefrontAddress") or {}


def street(place):
    return line(", ".join(address(place).get("addressLines", [])))


def _pages(token, url, key, **params):
    for _ in range(MAX_PAGES):
        answer = _get(token, url, **params)
        yield from answer.get(key, [])
        if not answer.get("nextPageToken"):
            return
        params["pageToken"] = answer["nextPageToken"]


def _get(token, url, **params):
    response = requests.get(
        url,
        params=params,
        headers={"Authorization": f"Bearer {token}"},
        timeout=TIMEOUT,
        allow_redirects=False,
    )
    if response.status_code == 200:
        return response.json()
    if response.status_code == 401:
        raise SignInRefused
    if response.status_code in (403, 429):
        reasons, limits = _reasons(response)
        if reasons & {"SERVICE_DISABLED", "accessNotConfigured"} or "0" in limits:
            raise GoogleProblem(NO_ACCESS)
        if reasons & {"ACCESS_TOKEN_SCOPE_INSUFFICIENT", "insufficientPermissions"}:
            raise SignInRefused
        if response.status_code == 429 or "rateLimitExceeded" in reasons:
            raise GoogleProblem("Google is busy. Please try again in a few minutes.")
        raise GoogleProblem("Your Google account may not open this clinic. Check it at Google.")
    if response.status_code == 404:
        raise GoogleProblem("This clinic is not in your Google account any more. Choose it again.")
    raise requests.HTTPError(f"Google answered {response.status_code}")


def _reasons(response):
    """Why Google refused, and the limits it names."""
    try:
        error = response.json()["error"]
        parts = [*error.get("details", []), *error.get("errors", [])]
        return (
            {part.get("reason") for part in parts},
            {part.get("metadata", {}).get("quota_limit_value") for part in parts},
        )
    except (requests.JSONDecodeError, KeyError, TypeError, AttributeError):
        return set(), set()
