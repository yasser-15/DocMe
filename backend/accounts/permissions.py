from rest_framework.permissions import IsAuthenticated

from .models import User


class IsProvider(IsAuthenticated):
    """An account for the doctors' app. It may not have a profile yet."""

    message = "This is a patient account. Create an account for doctors to use this app."

    def has_permission(self, request, view):
        return super().has_permission(request, view) and request.user.role == User.Role.PROVIDER
