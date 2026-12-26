import requests
from rest_framework import serializers, status
from rest_framework.exceptions import APIException, NotFound, ValidationError
from rest_framework.response import Response
from rest_framework.views import APIView

from accounts.permissions import IsProvider
from calendars.sync import remove_visits
from care.views import Conflict, validated

from . import oauth
from .models import Service


class OutsideServiceDown(APIException):
    status_code = status.HTTP_502_BAD_GATEWAY
    default_detail = "The other service did not answer. Please try again later."


class StartSerializer(serializers.Serializer):
    service = serializers.ChoiceField(Service.choices)


class FinishSerializer(serializers.Serializer):
    state = serializers.CharField(max_length=64)
    code = serializers.CharField(max_length=4000)


class ConnectionListView(APIView):
    permission_classes = [IsProvider]

    def get(self, request):
        connected = {c.service: c for c in request.user.connections.all()}
        return Response(
            {
                "results": [
                    {
                        "service": service.value,
                        "is_configured": oauth.is_configured(service),
                        "is_connected": service in connected,
                        "needs_sign_in": service in connected
                        and connected[service].needs_sign_in,
                        "account": connected[service].account if service in connected else "",
                    }
                    for service in Service
                ]
            }
        )

    def post(self, request):
        service = validated(StartSerializer, request.data)["service"]
        if not oauth.is_configured(service):
            raise Conflict("This connection is not set up yet.")
        return Response({"url": oauth.start(request.user, service)})


class ConnectionFinishView(APIView):
    permission_classes = [IsProvider]

    def post(self, request):
        answer = validated(FinishSerializer, request.data)
        try:
            connection = oauth.finish(request.user, **answer)
        except oauth.SignInFailed as error:
            raise ValidationError({"detail": str(error)})
        except requests.RequestException:
            raise OutsideServiceDown
        return Response({"service": connection.service, "account": connection.account})


class ConnectionView(APIView):
    permission_classes = [IsProvider]

    def delete(self, request, service):
        connection = request.user.connections.filter(service=service).first()
        if connection is None:
            raise NotFound("This account is not connected.")
        # DocMe cannot reach its visits in there afterwards.
        remove_visits(connection.calendars.select_related("connection"))
        connection.delete()
        return Response(status=status.HTTP_204_NO_CONTENT)
