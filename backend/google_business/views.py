import requests
from rest_framework import serializers
from rest_framework.exceptions import ValidationError
from rest_framework.response import Response
from rest_framework.views import APIView

from accounts.permissions import IsProvider
from care.provider_views import own_provider
from care.views import Conflict, validated
from connections.models import Service
from connections.oauth import NeedsSignIn
from connections.views import OutsideServiceDown

from . import google, importing
from .models import GoogleClinic


class ClinicSerializer(serializers.ModelSerializer):
    id = serializers.CharField(source="location")

    class Meta:
        model = GoogleClinic
        fields = ["id", "name", "review_count", "average_rating", "imported_at", "problem"]


class ImportSerializer(serializers.Serializer):
    location = serializers.CharField(max_length=200)
    details = serializers.BooleanField(default=False)


def clinic_of(provider):
    clinic = GoogleClinic.objects.filter(provider=provider).first()
    return Response({"clinic": ClinicSerializer(clinic).data if clinic else None})


def connection_of(request):
    connection = request.user.connections.filter(service=Service.GOOGLE_BUSINESS).first()
    if connection is None:
        raise Conflict("Connect Google Business first.")
    return connection


def answered(action, *args):
    """Does it, or says in plain words why it could not be done."""
    try:
        return action(*args)
    except NeedsSignIn:
        raise Conflict("Sign in to Google Business again, and allow DocMe to see your clinic.")
    except google.GoogleProblem as problem:
        raise Conflict(str(problem))
    except requests.RequestException:
        raise OutsideServiceDown


class ClinicView(APIView):
    permission_classes = [IsProvider]

    def get(self, request):
        return clinic_of(own_provider(request))


class LocationListView(APIView):
    permission_classes = [IsProvider]

    def get(self, request):
        own_provider(request)
        found = answered(importing.ask, connection_of(request), google.locations)
        return Response({"results": found})


class ImportView(APIView):
    permission_classes = [IsProvider]

    def post(self, request):
        provider = own_provider(request)
        chosen = validated(ImportSerializer, request.data)
        connection = connection_of(request)
        try:
            answered(
                importing.import_clinic,
                provider,
                connection,
                chosen["location"],
                chosen["details"],
            )
        except importing.UnknownLocation:
            raise ValidationError({"location": ["Choose one of your own clinics on Google."]})
        except importing.Disconnected:
            raise Conflict("Connect Google Business first.")
        return clinic_of(provider)
