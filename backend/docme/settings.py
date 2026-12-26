import os
from datetime import timedelta
from pathlib import Path
from urllib.parse import urlsplit

import dj_database_url
from django.core.exceptions import ImproperlyConfigured

BASE_DIR = Path(__file__).resolve().parent.parent


def env_flag(name, default=False):
    value = os.environ.get(name, "").strip().lower()
    return value in ("1", "true", "yes", "on") if value else default


def env_list(name):
    return [item.strip() for item in os.environ.get(name, "").split(",") if item.strip()]


DEBUG = env_flag("DEBUG")
SECRET_KEY = os.environ.get("SECRET_KEY", "")
ALLOWED_HOSTS = env_list("ALLOWED_HOSTS")

if DEBUG:
    SECRET_KEY = SECRET_KEY or "development-only-key-never-use-this-in-production"
    # 10.0.2.2 is how the Android emulator reaches this machine.
    ALLOWED_HOSTS += ["localhost", "127.0.0.1", "10.0.2.2", "testserver"]
elif not SECRET_KEY:
    raise ImproperlyConfigured("Set SECRET_KEY, or DEBUG=1 for local development.")

INSTALLED_APPS = [
    "django.contrib.admin",
    "django.contrib.auth",
    "django.contrib.contenttypes",
    "django.contrib.sessions",
    "django.contrib.messages",
    "django.contrib.staticfiles",
    "rest_framework",
    "corsheaders",
    "knox",
    "accounts",
    "calendars",
    "care",
    "connections",
    "google_business",
    "medicines",
    "pharmacies",
    "records",
]

MIDDLEWARE = [
    "corsheaders.middleware.CorsMiddleware",
    "django.middleware.security.SecurityMiddleware",
    "django.contrib.sessions.middleware.SessionMiddleware",
    "django.middleware.common.CommonMiddleware",
    "django.middleware.csrf.CsrfViewMiddleware",
    "django.contrib.auth.middleware.AuthenticationMiddleware",
    "django.contrib.messages.middleware.MessageMiddleware",
    "django.middleware.clickjacking.XFrameOptionsMiddleware",
]

ROOT_URLCONF = "docme.urls"
WSGI_APPLICATION = "docme.wsgi.application"

TEMPLATES = [
    {
        "BACKEND": "django.template.backends.django.DjangoTemplates",
        "APP_DIRS": True,
        "OPTIONS": {
            "context_processors": [
                "django.template.context_processors.request",
                "django.contrib.auth.context_processors.auth",
                "django.contrib.messages.context_processors.messages",
            ],
        },
    },
]

DATABASES = {
    "default": dj_database_url.config(
        default=f"sqlite:///{(BASE_DIR / 'db.sqlite3').as_posix()}"
    )
}
if DATABASES["default"]["ENGINE"] == "django.db.backends.sqlite3":
    # SQLite has no row locks. IMMEDIATE takes the write lock when a transaction
    # starts, so two bookings run one after the other.
    DATABASES["default"]["OPTIONS"] = {"transaction_mode": "IMMEDIATE", "timeout": 20}
    # A file, because the in-memory test database cannot wait for a lock.
    # TEST_DATABASE lets two test runs work side by side.
    DATABASES["default"]["TEST"] = {
        "NAME": os.environ.get("TEST_DATABASE", BASE_DIR / "test.sqlite3")
    }

# Login throttling counts attempts in the cache, so every server process has to
# share it. In production that is a database table: `manage.py createcachetable`.
if DEBUG:
    CACHES = {"default": {"BACKEND": "django.core.cache.backends.locmem.LocMemCache"}}
else:
    CACHES = {
        "default": {
            "BACKEND": "django.core.cache.backends.db.DatabaseCache",
            "LOCATION": "django_cache",
        }
    }

# The web app for doctors. It is on another origin than this server, and signs in
# with a token and not a cookie, so other sites gain nothing from CORS.
PROVIDER_APP_URL = os.environ.get("PROVIDER_APP_URL", "http://localhost:8080/")
CORS_ALLOWED_ORIGINS = ["{0.scheme}://{0.netloc}".format(urlsplit(PROVIDER_APP_URL))]
CORS_URLS_REGEX = r"^/api/"
if DEBUG:
    CORS_ALLOWED_ORIGIN_REGEXES = [r"^http://(localhost|127\.0\.0\.1):\d+$"]

# From registering DocMe with Google and Microsoft. Without them the doctor is told
# that the connection is not set up yet. The redirect address is PROVIDER_APP_URL.
OAUTH_CLIENTS = {
    "google": (os.environ.get("GOOGLE_CLIENT_ID", ""), os.environ.get("GOOGLE_CLIENT_SECRET", "")),
    "microsoft": (
        os.environ.get("MICROSOFT_CLIENT_ID", ""),
        os.environ.get("MICROSOFT_CLIENT_SECRET", ""),
    ),
}
# Whether patients see reviews and ratings that come from Google. Its terms do not
# clearly allow that, so ask Google before turning it on. Doctors always see their own.
GOOGLE_REVIEWS_PUBLIC = env_flag("GOOGLE_REVIEWS_PUBLIC")

AUTH_USER_MODEL = "accounts.User"
AUTH_PASSWORD_VALIDATORS = [
    {
        "NAME": "django.contrib.auth.password_validation.UserAttributeSimilarityValidator",
        "OPTIONS": {"user_attributes": ("email", "full_name")},
    },
    {"NAME": "django.contrib.auth.password_validation.MinimumLengthValidator"},
    {"NAME": "django.contrib.auth.password_validation.CommonPasswordValidator"},
    {"NAME": "django.contrib.auth.password_validation.NumericPasswordValidator"},
]

REST_FRAMEWORK = {
    "DEFAULT_AUTHENTICATION_CLASSES": ["accounts.authentication.BearerAuthentication"],
    "DEFAULT_PERMISSION_CLASSES": ["rest_framework.permissions.IsAuthenticated"],
    "DEFAULT_RENDERER_CLASSES": ["rest_framework.renderers.JSONRenderer"],
    "DEFAULT_PARSER_CLASSES": ["rest_framework.parsers.JSONParser"],
    "TEST_REQUEST_DEFAULT_FORMAT": "json",
    "DEFAULT_THROTTLE_RATES": {
        "login_ip": os.environ.get("LOGIN_RATE_PER_IP", "30/min"),
        "login_email": os.environ.get("LOGIN_RATE_PER_EMAIL", "10/hour"),
        "register_ip": os.environ.get("REGISTER_RATE_PER_IP", "20/hour"),
        "medical_file": os.environ.get("MEDICAL_FILE_RATE_PER_USER", "20/day"),
    },
    # How many proxies in front of the server set X-Forwarded-For. With 0 the
    # header is ignored; trusting it by default would let a client pick its own IP.
    "NUM_PROXIES": int(os.environ.get("NUM_PROXIES", "0")),
}

REST_KNOX = {
    "AUTH_HEADER_PREFIX": "Bearer",
    "TOKEN_TTL": timedelta(days=int(os.environ.get("TOKEN_TTL_DAYS", "30"))),
}

DEFAULT_AUTO_FIELD = "django.db.models.BigAutoField"

LANGUAGE_CODE = "en-us"
TIME_ZONE = "UTC"
USE_I18N = True
USE_TZ = True

STATIC_URL = "static/"
STATIC_ROOT = BASE_DIR / "staticfiles"

if not DEBUG:
    SECURE_SSL_REDIRECT = True
    SESSION_COOKIE_SECURE = True
    CSRF_COOKIE_SECURE = True
    SECURE_HSTS_SECONDS = int(os.environ.get("HSTS_SECONDS", "31536000"))
    # Only when a proxy sets X-Forwarded-Proto itself; otherwise clients can fake it.
    if env_flag("TRUST_PROXY_SSL_HEADER"):
        SECURE_PROXY_SSL_HEADER = ("HTTP_X_FORWARDED_PROTO", "https")
    # Django's default sends errors by email only, so they would be lost.
    LOGGING = {
        "version": 1,
        "disable_existing_loggers": False,
        "handlers": {"console": {"class": "logging.StreamHandler"}},
        "root": {"handlers": ["console"], "level": "WARNING"},
    }
