import math

from django.contrib.auth import authenticate
from django.db import IntegrityError, transaction
from knox.models import AuthToken
from rest_framework import status
from rest_framework.exceptions import Throttled
from rest_framework.generics import RetrieveUpdateAPIView
from rest_framework.permissions import AllowAny
from rest_framework.response import Response
from rest_framework.serializers import DateTimeField
from rest_framework.views import APIView

from .models import User
from .serializers import LoginSerializer, ProfileSerializer, RegisterSerializer
from .throttles import LoginEmailThrottle, LoginIPThrottle, RegisterIPThrottle


def session_for(user):
    auth_token, token = AuthToken.objects.create(user)
    return {
        "user_id": user.pk,
        "email": user.email,
        "token": token,
        "expires_at": DateTimeField().to_representation(auth_token.expiry),
    }


class SignInView(APIView):
    # No authentication, so an old token in the header cannot block a new sign-in.
    authentication_classes = []
    permission_classes = [AllowAny]

    def throttled(self, request, wait):
        error = Throttled(wait)
        minutes = math.ceil((wait or 60) / 60)
        error.detail = f"Too many attempts. Please try again in {minutes} min."
        raise error


class RegisterView(SignInView):
    throttle_classes = [RegisterIPThrottle]

    def post(self, request):
        serializer = RegisterSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        try:
            with transaction.atomic():
                user = User.objects.create_user(**serializer.validated_data)
        except IntegrityError:
            return Response(
                {"detail": "This email is already registered."},
                status=status.HTTP_409_CONFLICT,
            )
        return Response(session_for(user), status=status.HTTP_201_CREATED)


class LoginView(SignInView):
    throttle_classes = [LoginIPThrottle, LoginEmailThrottle]

    def post(self, request):
        serializer = LoginSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        user = authenticate(request, **serializer.validated_data)
        if user is None:
            # Returned, not raised: DRF turns a raised 401 into a 403 on a view
            # that has no authentication classes.
            return Response(
                {"detail": "Wrong email or password."},
                status=status.HTTP_401_UNAUTHORIZED,
                headers={"WWW-Authenticate": "Bearer"},
            )
        return Response(session_for(user))


class LogoutView(APIView):
    def post(self, request):
        request.auth.delete()
        return Response(status=status.HTTP_204_NO_CONTENT)


class ProfileView(RetrieveUpdateAPIView):
    serializer_class = ProfileSerializer
    http_method_names = ["get", "patch", "head", "options"]

    def get_object(self):
        return self.request.user
