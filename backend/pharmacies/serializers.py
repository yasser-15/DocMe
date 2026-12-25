import base64

from rest_framework import serializers

from .models import MedicineOrder, Pharmacy

MAX_PHOTO_BYTES = 3 * 1024 * 1024
PHOTO_TOO_LARGE = "This photo is too large. Send one of at most 3 MB."


class PharmacySerializer(serializers.ModelSerializer):
    class Meta:
        model = Pharmacy
        fields = [
            "id",
            "name",
            "address",
            "city",
            "phone",
            "latitude",
            "longitude",
            "delivers",
            "accepts_orders",
        ]


class MedicineOrderSerializer(serializers.ModelSerializer):
    pharmacy = PharmacySerializer()

    class Meta:
        model = MedicineOrder
        fields = [
            "id",
            "status",
            "items",
            "reason",
            "delivery",
            "address",
            "pharmacy_note",
            "created_at",
            "pharmacy",
        ]


class NewOrderSerializer(serializers.Serializer):
    request_id = serializers.UUIDField()
    pharmacy_id = serializers.UUIDField()
    # Base64 turns 3 bytes into 4 characters, so this also limits the decoded size.
    photo = serializers.CharField(
        max_length=MAX_PHOTO_BYTES // 3 * 4,
        trim_whitespace=False,
        error_messages={"max_length": PHOTO_TOO_LARGE},
    )
    items = serializers.ListField(
        child=serializers.CharField(max_length=150), max_length=20, default=list
    )
    # Optional. The pharmacy sees this and nothing from the medical file.
    reason = serializers.CharField(max_length=500, default="", allow_blank=True)
    delivery = serializers.BooleanField()
    address = serializers.CharField(max_length=300, default="", allow_blank=True)

    def validate_photo(self, photo):
        try:
            jpeg = base64.b64decode(photo, validate=True)
        except ValueError:
            raise serializers.ValidationError("This photo could not be read. Send it again.")
        # A cheap look at the structure: the start, then the picture, then the end marker.
        # Some phones add their own data after the end, so it need not come last.
        if not (
            jpeg.startswith(b"\xff\xd8\xff")
            and 0 < jpeg.find(b"\xff\xda") < jpeg.rfind(b"\xff\xd9")
        ):
            raise serializers.ValidationError("This is not a complete JPEG photo.")
        return jpeg

    def validate(self, data):
        if not data["delivery"]:
            data["address"] = ""
        elif not data["address"]:
            raise serializers.ValidationError({"address": ["Enter the address for the delivery."]})
        return data
