# The doctors' app and the server

What `packages/provider_app` asks of `backend/`. The Dart side is
`ProviderRepository` and `provider_account.dart` in `docme_core`. A change here needs
the same change on both sides.

Rules for all of `/api/provider/`:

- `Authorization: Bearer <token>` of an account with the role `provider`; anyone else
  gets 403. An account gets that role by sending `"role": "provider"` to
  `/api/auth/register/`.
- Every query starts from `request.user.provider`. What belongs to another doctor
  answers 404.
- Before there is a profile, everything but `/api/provider/` and the connections
  answers 409 "Fill in your profile first."
- Nothing from a patient's medical file is ever in an answer.
- Times are ISO 8601 in UTC. Lists are `{"results": [...]}`. Errors are
  `{"detail": "..."}`, or `{"field": ["..."]}` with 400.

## Profile

`GET /api/provider/` →

```json
{
  "profile": null,
  "listing": {"is_listed": false, "google_reviews": 0, "reviews_needed": 6}
}
```

`profile`, once there is one: `id, full_name, specialty_id, specialty_name,
specialty_slug, clinic, bio, years_experience, languages, phone, address, city, region,
latitude, longitude, timezone, is_verified, average_rating, review_count, google_rating,
google_review_count, photos`.

`average_rating` and `review_count` count DocMe's own reviews only. `google_rating` (or
null) and `google_review_count` (or 0) are Google's own figures: its
[policy](https://developers.google.com/my-business/content/policies#content_storage)
forbids aggregating its content, so they are never mixed, and shown as Google's.
Doctors always see them. Patients get them, and the reviews from Google, only while the
server's setting `GOOGLE_REVIEWS_PUBLIC` is on; it is off until Google agreed.

`PATCH /api/provider/` with any of `full_name, specialty_id, clinic, bio,
years_experience, languages, phone, address, city, region, latitude, longitude,
timezone` answers the same as `GET`. The first one creates the profile and needs
`full_name, specialty_id, clinic, timezone`. The doctor cannot set `is_verified` or
`is_listed`; a new name or specialty takes the verified badge away until DocMe checked
again.

Patients find a doctor when `is_listed` is true and a service is published. It becomes
true by itself once Google Business is connected and shows more than 5 reviews; an
admin can also tick it. It does not go back by itself.

## Photos

A photo is `{"id", "path", "source": "upload" | "google"}`. `path` is
`/api/photos/<id>/`, a JPEG that anyone may load.

| | |
|---|---|
| `POST /api/provider/photos/` | `{"image": "<base64>"}` → the photo. JPEG, PNG or WebP up to 10 MB, at most 8 photos |
| `DELETE /api/provider/photos/<id>/` | 204 |
| `POST /api/provider/photos/order/` | `{"ids": [all of them]}` → `{"results": [photos]}` |

## Services

A service is what patients get (`id, provider_id, name, description, price, currency,
duration_min, visit_mode, weekdays`) plus `is_published` and `opening_times`:
`[{"weekday": 1-7, "time": "09:00"}]`, 1 being Monday, in the doctor's time zone.

| | |
|---|---|
| `GET /api/provider/services/` | |
| `POST /api/provider/services/` | the same fields without the ids and weekdays |
| `PATCH /api/provider/services/<id>/` | any of them; `opening_times` replaces them all |
| `DELETE /api/provider/services/<id>/` | 204, or 409 once a visit was booked |

## Reviews

`GET /api/provider/reviews/` → `id, provider_id, stars, review, author_name,
source: "docme" | "google", created_at`, newest first.

## Visits

`GET /api/provider/appointments/?from=&to=&status=` (all optional; `from` and `to` are
about the start; with `status=requested` and no `from`, only those still to come),
soonest first, at most 500:

```json
{
  "id": "...", "status": "requested", "visit_mode": "in_person",
  "patient_name": "Ann Example", "patient_phone": "+256700000000",
  "reason": "...", "address": "", "service_id": "...", "service_name": "Visit",
  "starts_at": "...", "ends_at": "...", "price": "60.00", "currency": "USD",
  "created_at": "...", "cancelled_by": "", "clinic_note": "",
  "overlaps_calendar": false
}
```

`patient_phone` is empty unless the visit is requested or confirmed.
`overlaps_calendar`: a busy time from one of the doctor's calendars overlaps it.

| `POST /api/provider/appointments/<id>/…` | |
|---|---|
| `confirm/` | a request that has not started |
| `cancel/` `{"note": ""}` | requested or confirmed, not started |
| `reschedule/` `{"starts_at", "note": ""}` | the same; confirmed afterwards. Any future time that overlaps no other active visit of the doctor or of the patient: the clinic agreed on it by phone, so opening times and calendars do not limit it |
| `complete/`, `no-show/` | a confirmed one that has started |

Each answers the visit, or 409 with the reason. `GET …/<id>/open-times/?days=28` →
`{"results": ["...", ...]}`: times from the opening hours it could move to, its own among
them.

A moved visit keeps its length and price, and can move up to 366 days ahead. `cancel/`
and `reschedule/` replace the note, also with an empty one.

## Accounts at Google and Microsoft

`service` is `google_calendar`, `microsoft_calendar` or `google_business`.

| | |
|---|---|
| `GET /api/provider/connections/` | `[{service, is_configured, is_connected, needs_sign_in, account}]` |
| `POST /api/provider/connections/` `{"service"}` | `{"url"}` to send the browser to |
| `POST /api/provider/connections/finish/` `{"state", "code"}` | `{service, account}` |
| `DELETE /api/provider/connections/<service>/` | 204 |

The browser comes back to the app's own address with `state` and `code`, or `error`.

## Calendars

A calendar is `{id, kind: "google" | "microsoft" | "link", name, adds_visits,
synced_at, problem}`.

| | |
|---|---|
| `GET /api/provider/calendars/` | `{"results": [...], "feed_path": "/api/calendar-feed/<token>.ics"}` |
| `POST /api/provider/calendars/` | `{"service", "external_id", "adds_visits"}` or `{"url", "name"}` → the calendar |
| `PATCH /api/provider/calendars/<id>/` `{"adds_visits"}` | not for a link |
| `DELETE /api/provider/calendars/<id>/` | 204; visits DocMe wrote there are removed |
| `GET /api/provider/calendars/choices/?service=` | `[{id, name, detail}]` |
| `POST /api/provider/calendars/sync/` | reads and writes now → as `GET` |
| `POST /api/provider/calendars/feed/reset/` | a new secret address → as `GET` |
| `GET /api/provider/calendars/busy/?from=&to=` | `[{starts_at, ends_at}]` |

Only the times are kept of what is in a doctor's calendar, never what it says. What
DocMe writes to one, and to the feed, is the patient's name and the kind of visit, and
for a home visit the address; never the problem, the phone number or the service.

A bad link answers 400 with `url`; a duplicate, an 11th calendar or an account that is
not connected 409; 502 when Google or Microsoft does not answer.

## Google Business

| | |
|---|---|
| `GET /api/provider/google-business/` | `{"clinic": null}` or `{"clinic": {id, name, review_count, average_rating, imported_at, problem}}` |
| `GET /api/provider/google-business/locations/` | `[{id, name, detail}]`, `detail` being the address |
| `POST /api/provider/google-business/import/` `{"location", "details"}` | as `GET`. Always the reviews; with `details` also name, address, phone, coordinates and photos |

## What patients get since then

- `/api/providers/`: only listed doctors; also `address`, `phone`, `photos`,
  `google_rating` and `google_review_count`.
- `/api/providers/<id>/reviews/`: also `author_name` and `source`.
- `POST /api/appointments/`: `phone` is required for `in_person` and `video`, and kept
  with the visit and in the patient's profile. A home visit takes none.
- An appointment also has `cancelled_by` and `clinic_note`, and moves when the clinic
  moved it.
