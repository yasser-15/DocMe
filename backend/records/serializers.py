from rest_framework import serializers

from .models import HistoryEntry, MedicalFile, tidy_number


class MedicalFileSerializer(serializers.ModelSerializer):
    class Meta:
        model = MedicalFile
        fields = [
            "country",
            "id_number",
            "surname",
            "given_names",
            "birth_date",
            "sex",
            "birth_place",
            "address",
            "father_name",
            "mother_name",
            "card_expires_on",
            "created_at",
        ]
        read_only_fields = ["created_at"]
        # The view answers 409 instead.
        validators = []

    def to_internal_value(self, data):
        # Before the validators, so that "u 123-4567" is accepted.
        if isinstance(data, dict):
            data = {
                **data,
                **{
                    name: tidy_number(data[name])
                    for name in ("country", "id_number")
                    if isinstance(data.get(name), str)
                },
            }
        return super().to_internal_value(data)


class HistoryEntrySerializer(serializers.ModelSerializer):
    class Meta:
        model = HistoryEntry
        fields = ["id", "kind", "title", "notes", "year", "created_at"]
        read_only_fields = ["id", "created_at"]
