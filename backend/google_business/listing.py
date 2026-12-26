"""When patients can find a doctor."""

from .models import GoogleClinic

# "More than 5 reviews."
REVIEWS_NEEDED = 6


def listing(provider):
    """[provider] may be None: a doctor who has no profile yet."""
    clinic = provider and GoogleClinic.objects.filter(provider=provider).first()
    return {
        "is_listed": bool(provider and provider.is_listed),
        "google_reviews": clinic.review_count if clinic else 0,
        "reviews_needed": REVIEWS_NEEDED,
    }
