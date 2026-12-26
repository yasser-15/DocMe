from django.contrib.auth.password_validation import validate_password
from django.core.exceptions import ValidationError
from rest_framework import serializers

from .models import User


class RegisterSerializer(serializers.Serializer):
    email = serializers.EmailField(max_length=254)
    password = serializers.CharField(max_length=128, trim_whitespace=False)
    full_name = serializers.CharField(max_length=150)
    country_code = serializers.RegexField(
        r"^[A-Za-z]{2}\Z",
        error_messages={"invalid": "Use a two-letter country code, such as UG."},
    )
    role = serializers.ChoiceField(
        [User.Role.PATIENT, User.Role.PROVIDER], default=User.Role.PATIENT
    )

    def validate_country_code(self, value):
        return value.upper()

    def validate(self, data):
        user = User(email=data["email"], full_name=data["full_name"])
        try:
            validate_password(data["password"], user)
        except ValidationError as error:
            raise serializers.ValidationError({"password": error.messages})
        return data


class LoginSerializer(serializers.Serializer):
    email = serializers.EmailField(max_length=254)
    password = serializers.CharField(max_length=128, trim_whitespace=False)


class ProfileSerializer(serializers.ModelSerializer):
    class Meta:
        model = User
        fields = [
            "id",
            "role",
            "full_name",
            "country_code",
            "locale",
            "phone",
            "city",
            "region",
            "created_at",
        ]
        read_only_fields = ["id", "role", "country_code", "locale", "created_at"]
