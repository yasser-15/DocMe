from datetime import timedelta

from django.utils import timezone
from rest_framework import serializers

from .models import DoseLog, Medicine


class MedicineSerializer(serializers.ModelSerializer):
    class Meta:
        model = Medicine
        fields = [
            "id",
            "name",
            "strength",
            "dosage",
            "times",
            "started_at",
            "stopped_at",
            "created_at",
        ]
        read_only_fields = ["id", "started_at", "stopped_at", "created_at"]

    def validate_times(self, times):
        return sorted(times)


class DoseLogSerializer(serializers.ModelSerializer):
    class Meta:
        model = DoseLog
        fields = ["medicine_id", "day", "time", "skipped", "logged_at"]


class DoseSerializer(serializers.Serializer):
    skipped = serializers.BooleanField()


def days_ago(days):
    return timezone.now().date() - timedelta(days=days)


class DoseQuerySerializer(serializers.Serializer):
    since = serializers.DateField(default=lambda: days_ago(30))

    def validate_since(self, since):
        if since < days_ago(366):
            raise serializers.ValidationError("Choose a day in the last 366 days.")
        return since
