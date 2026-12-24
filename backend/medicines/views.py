from datetime import timedelta

from django.db import transaction
from django.utils import timezone
from rest_framework import status
from rest_framework.exceptions import NotFound, ValidationError
from rest_framework.response import Response
from rest_framework.views import APIView

from accounts.models import User
from care.views import Conflict, results, validated

from .models import DoseLog
from .serializers import (
    DoseLogSerializer,
    DoseQuerySerializer,
    DoseSerializer,
    MedicineSerializer,
)

MAX_MEDICINES = 100
ONE_DAY = timedelta(days=1)


def lock_medicine(request, medicine_id):
    """The caller's own medicine, locked so that changes to it run one at a time."""
    medicine = request.user.medicines.select_for_update().filter(pk=medicine_id).first()
    if medicine is None:
        raise NotFound("This medicine could not be found.")
    return medicine


class MedicineListView(APIView):
    def get(self, request):
        return results(MedicineSerializer, request.user.medicines.all())

    @transaction.atomic
    def post(self, request):
        serializer = MedicineSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        # Locked, so that two requests at once cannot both take the last place.
        User.objects.select_for_update().get(pk=request.user.pk)
        if request.user.medicines.count() >= MAX_MEDICINES:
            raise ValidationError(
                {"non_field_errors": [f"You can keep at most {MAX_MEDICINES} medicines."]}
            )
        serializer.save(patient=request.user, started_at=timezone.now())
        return Response(serializer.data, status=status.HTTP_201_CREATED)


class MedicineView(APIView):
    @transaction.atomic
    def delete(self, request, medicine_id):
        lock_medicine(request, medicine_id).delete()
        return Response(status=status.HTTP_204_NO_CONTENT)


class MedicineStopView(APIView):
    @transaction.atomic
    def post(self, request, medicine_id):
        medicine = lock_medicine(request, medicine_id)
        if medicine.stopped_at:
            raise Conflict("This medicine is already stopped.")
        medicine.stopped_at = timezone.now()
        medicine.save(update_fields=["stopped_at"])
        return Response(MedicineSerializer(medicine).data)


class DoseListView(APIView):
    def get(self, request):
        query = validated(DoseQuerySerializer, request.query_params)
        doses = DoseLog.objects.filter(medicine__patient=request.user, day__gte=query["since"])
        return results(DoseLogSerializer, doses)


class DoseView(APIView):
    @transaction.atomic
    def put(self, request, medicine_id, day, time):
        medicine = lock_medicine(request, medicine_id)
        if time not in medicine.times:
            raise NotFound("This medicine is not taken at that time.")
        dose = validated(DoseSerializer, request.data)
        # `day` is the patient's own date, which can be one off from the UTC date.
        if day > timezone.now().date() + ONE_DAY:
            raise ValidationError({"day": ["This day is in the future."]})
        if day < medicine.started_at.date() - ONE_DAY:
            raise ValidationError({"day": ["This is before you started the medicine."]})
        if medicine.stopped_at and day > medicine.stopped_at.date() + ONE_DAY:
            raise ValidationError({"day": ["This is after you stopped the medicine."]})
        log, _ = medicine.doses.update_or_create(
            day=day, time=time, defaults={**dose, "logged_at": timezone.now()}
        )
        return Response(DoseLogSerializer(log).data)

    @transaction.atomic
    def delete(self, request, medicine_id, day, time):
        lock_medicine(request, medicine_id).doses.filter(day=day, time=time).delete()
        return Response(status=status.HTTP_204_NO_CONTENT)
