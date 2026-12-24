from rest_framework.decorators import api_view
from rest_framework.exceptions import NotFound


@api_view(["GET", "POST", "PUT", "PATCH", "DELETE"])
def not_found(request):
    raise NotFound()
