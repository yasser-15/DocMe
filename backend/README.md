# DocMe backend

Django REST API for the DocMe apps, plus the admin site for whoever runs DocMe, and for
pharmacies to manage their orders. Commands are for
Windows PowerShell, run from this folder.

## Set up

```powershell
python -m venv .venv
.\.venv\Scripts\Activate.ps1
pip install -r requirements.txt

$env:DEBUG = "1"             # needed in every new terminal
python manage.py migrate
python manage.py seed_demo   # optional demo doctors, pharmacies and patient; prints the sign-ins
```

`DEBUG` is off by default, and without it the server refuses to start unless
`SECRET_KEY` is set. In development the data is in `db.sqlite3`; delete that
file and run `migrate` again to start over.

## Run

```powershell
python manage.py runserver 127.0.0.1:8000
python manage.py sync_calendars --watch   # in a second terminal
```

The second one keeps doctors' calendars and their reviews from Google up to date.
`.\build.ps1 server run` starts both.

The Android emulator reaches this at `http://10.0.2.2:8000`. Nothing else on the
network can, which is what you want for health data.

## Test

```powershell
python manage.py test --noinput
```

This needs `DEBUG=1`, like everything above. To test against Postgres, set
`DATABASE_URL` first.

## Admin

```powershell
python manage.py createsuperuser
```

Sign in at `http://127.0.0.1:8000/admin/`.

- **Doctors:** they sign up and fill in everything themselves in the doctors' app. Patients
  find one who has a published service and "patients can find them" ticked. That ticks
  itself when their Google Business account shows more than 5 reviews, and you can tick or
  untick it. Tick "is verified" once you checked who they are; a new name or specialty
  unticks it. You can also add a provider by hand, then its services. A service's weekly opening
  times are on the service's own page, in the provider's time zone. Patients see
  a service once it is published.
- **Appointments:** the doctor or their secretary answers them in the doctors' app. Here,
  select them in the list and use an action: confirm, mark as
  completed or no-show, cancel. They cannot be edited directly, because that
  would skip the double-booking check. Open one to read the problem the patient
  wants to be seen for ("reason"). Nothing from their medical file is shown.
- **Clinic staff:** create a user, tick "staff status" and give them permissions
  for `care`. Staff see the appointments of every clinic, not only their own.
- **Pharmacies:** add one by hand or import them (below). Patients can order only from
  a pharmacy with "accepts orders" ticked, so tick it once the pharmacy has agreed.
- **Medicine orders:** open an order to see the prescription photo, what it is for if the
  patient said so, and to write the pharmacy's note, which the patient sees. Move orders with the actions in the list:
  confirm, mark as ready, mark as completed, decline. The photo is deleted when an order
  is completed, declined or cancelled.
- **Pharmacy staff:** give them permissions for `pharmacies` medicine orders. They see the
  orders and photos of every pharmacy, not only their own.
- **Lost phone:** delete that user's rows under Knox > Auth tokens. Changing the
  password does not sign devices out.

## Import pharmacies

```powershell
python manage.py import_pharmacies 0.33 32.58 --km 5     # latitude, longitude, radius
```

Adds the pharmacies around a point from OpenStreetMap, 10 km by default and 50 at most.
Running it again updates names, addresses, phones and places, and leaves "accepts
orders", "delivers" and "is active" as you set them. New ones do not accept orders. The
data is © OpenStreetMap contributors (ODbL): the app has to say so where it shows it.

## Pharmacy and order endpoints

| Endpoint | |
|---|---|
| `GET /api/pharmacies/` | Active pharmacies, at most 2000. Takes no location |
| `GET /api/orders/` | The patient's own orders, newest first, without the photo |
| `POST /api/orders/` | `request_id`, `pharmacy_id`, `photo` (base64 JPEG, at most 3 MB), `delivery`; optional `items`, `reason` (what it is for), `address`. The same `request_id` again returns the first order with 200 |
| `POST /api/orders/{id}/cancel/` | While requested or confirmed |

## Medical file endpoints

| Endpoint | |
|---|---|
| `GET /api/record/` | `file` (null until the patient added their identity card) and `history` |
| `PUT /api/record/file/` | Creates or replaces the file: `country`, `id_number`, `surname`, `given_names`, `birth_date`; optional `sex`, `birth_place`, `address`, `father_name`, `mother_name`, `card_expires_on`. 409 when another account has the number. 20 a day per patient, because that answer tells whether a number is in use |
| `DELETE /api/record/file/` | Forgets the card. History and medicines stay |
| `POST /api/record/history/` | `kind` (condition, allergy, operation, vaccination), `title`; optional `notes`, `year` |
| `DELETE /api/record/history/{id}/` | |

## Doctors' app endpoints

See [docs/provider-api.md](../docs/provider-api.md). How to register DocMe with Google and
Microsoft: [docs/connect-google-microsoft.md](../docs/connect-google-microsoft.md).

## Code

- `docme/` settings and URLs
- `accounts/` users, sign-in, profile
- `care/` doctors, times, appointments. `care/booking.py` decides which times are
  open and makes the booking; `care/provider_views.py` is what doctors do.
- `connections/` signing in to a doctor's Google and Microsoft accounts. Tokens are
  encrypted with a key made from `SECRET_KEY`.
- `calendars/` busy times from doctors' calendars, and confirmed visits to them.
- `google_business/` a doctor's clinic, photos and reviews from Google.
- `medicines/` each patient's own medicines and the doses they log. Not in the admin
  site, because patients have not agreed to share them.
- `pharmacies/` pharmacies, and medicine orders with a prescription photo.
- `records/` each patient's identity card details and medical history. Not in the admin
  site, for the same reason.

## Deploy

Settings come from environment variables; `.env.example` lists them all. In
production leave `DEBUG` unset and set at least `SECRET_KEY`, `ALLOWED_HOSTS` and
`DATABASE_URL` (Postgres). HTTPS is then required. Behind a reverse proxy also
set `TRUST_PROXY_SSL_HEADER=1` and `NUM_PROXIES`, or every request redirects and
all patients share one login limit.

On each release:

```powershell
python manage.py migrate
python manage.py createcachetable   # holds the login limits
python manage.py collectstatic --noinput
python manage.py check --deploy
```

Next to the web server, run one `python manage.py sync_calendars --watch`, restarted when
it stops, with the same environment. It must run even when no doctor connected a calendar:
it also deletes what came from Google after 29 days without an answer, and Google allows 30.

- Give the web server a time-out of about 60 seconds: adding a calendar waits for others.
- Allow outgoing HTTPS on port 443. Calendar links ignore proxy settings.
- Keep `/api/calendar-feed/` out of access logs. The address is the secret.
- Do not change `SECRET_KEY` without need: doctors then have to connect again.
- `.\build.ps1 web build --dart-define=DOCME_API_BASE_URL=https://...` makes the doctors'
  app; serve `packages/provider_app/build/web` over HTTPS at `PROVIDER_APP_URL`.

`runserver` is for development only. Production needs a WSGI server pointed at
`docme.wsgi`, and something to serve `staticfiles/` for the admin site. Neither is
set up yet.
