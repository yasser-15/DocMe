from django.db import IntegrityError, transaction
from rest_framework import status
from rest_framework.exceptions import NotFound, ValidationError
from rest_framework.response import Response
from rest_framework.throttling import UserRateThrottle
from rest_framework.views import APIView

from accounts.models import User
from care.views import Conflict

from .models import MedicalFile
from .serializers import HistoryEntrySerializer, MedicalFileSerializer

MAX_HISTORY = 300


class MedicalFileThrottle(UserRateThrottle):
    """The answer tells whether a number has a file, so nobody may try many."""

    scope = "medical_file"


class RecordView(APIView):
    """The patient's file and history. `file` is null until they added their card."""

    def get(self, request):
        file = MedicalFile.objects.filter(patient=request.user).first()
        return Response(
            {
                "file": file and MedicalFileSerializer(file).data,
                "history": HistoryEntrySerializer(
                    request.user.medical_history.all(), many=True
                ).data,
            }
        )


class MedicalFileView(APIView):
    def get_throttles(self):
        return [MedicalFileThrottle()] if self.request.method == "PUT" else []

    def put(self, request):
        """Creates the file or replaces what is in it."""
        try:
            with transaction.atomic():
                # Locked, so that two requests at once cannot both create one.
                User.objects.select_for_update().get(pk=request.user.pk)
                file = MedicalFile.objects.filter(patient=request.user).first()
                serializer = MedicalFileSerializer(file, data=request.data)
                serializer.is_valid(raise_exception=True)
                serializer.save(patient=request.user)
        except IntegrityError:
            raise Conflict(
                "Another DocMe account already uses this identity number. Check that it "
                "is the number on your card."
            )
        return Response(
            serializer.data, status=status.HTTP_200_OK if file else status.HTTP_201_CREATED
        )

    def delete(self, request):
        """Forgets the identity. The history and the medicines stay."""
        MedicalFile.objects.filter(patient=request.user).delete()
        return Response(status=status.HTTP_204_NO_CONTENT)


class HistoryListView(APIView):
    @transaction.atomic
    def post(self, request):
        serializer = HistoryEntrySerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        # Locked, so that two requests at once cannot both take the last place.
        User.objects.select_for_update().get(pk=request.user.pk)
        if request.user.medical_history.count() >= MAX_HISTORY:
            raise ValidationError(
                {"non_field_errors": [f"You can keep at most {MAX_HISTORY} entries."]}
            )
        serializer.save(patient=request.user)
        return Response(serializer.data, status=status.HTTP_201_CREATED)


class HistoryEntryView(APIView):
    def delete(self, request, entry_id):
        deleted, _ = request.user.medical_history.filter(pk=entry_id).delete()
        if not deleted:
            raise NotFound("This entry could not be found.")
        return Response(status=status.HTTP_204_NO_CONTENT)
