"""Photos of a clinic, as patients see them."""

from io import BytesIO

from django.db import transaction
from django.db.models import Max
from PIL import Image, ImageOps

from .models import Provider

MAX_PHOTOS = 8
MAX_SIDE = 1600
MAX_PIXELS = 52_000_000  # A 50 megapixel phone photo. More would fill the memory.


class TooManyPhotos(Exception):
    pass


def to_jpeg(data):
    """A new JPEG with nothing of the original but the picture, or ValueError."""
    try:
        with Image.open(BytesIO(data), formats=["JPEG", "PNG", "WEBP"]) as image:
            # Only the header is read so far.
            if image.width * image.height > MAX_PIXELS:
                raise ValueError("Too many pixels.")
            image.draft("RGB", (MAX_SIDE, MAX_SIDE))
            image = ImageOps.exif_transpose(image)
            transparent = image.has_transparency_data
            image = image.convert("RGBA" if transparent else "RGB")
            image.thumbnail((MAX_SIDE, MAX_SIDE))
            # A new picture, because the old one still carries its comments.
            clean = Image.new("RGB", image.size, "white")
            clean.paste(image, mask=image if transparent else None)
            jpeg = BytesIO()
            clean.save(jpeg, "JPEG", quality=85)
            return jpeg.getvalue()
    except Exception as error:
        # Pillow raises almost anything for a damaged file.
        raise ValueError("This is not a photo.") from error


def add_photo(provider, data, source, external_id=""):
    """Adds it after the others. Raises ValueError or TooManyPhotos."""
    jpeg = to_jpeg(data)
    with transaction.atomic():
        # Locked, so that two at once cannot both take the last place.
        Provider.objects.select_for_update(of=("self",)).get(pk=provider.pk)
        photos = provider.photos.defer("jpeg")
        if external_id and (known := photos.filter(external_id=external_id).first()):
            return known
        if photos.count() >= MAX_PHOTOS:
            raise TooManyPhotos
        last = photos.aggregate(last=Max("position"))["last"]
        return provider.photos.create(
            jpeg=jpeg,
            source=source,
            external_id=external_id,
            position=0 if last is None else last + 1,
        )
