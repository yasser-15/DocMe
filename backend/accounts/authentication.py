from knox.auth import TokenAuthentication
from rest_framework.exceptions import AuthenticationFailed


class BearerAuthentication(TokenAuthentication):
    def authenticate_credentials(self, token):
        # knox decodes the token as UTF-8 and crashes on anything else.
        if not token.isalnum():
            raise AuthenticationFailed("Your session has ended. Please sign in again.")
        try:
            return super().authenticate_credentials(token)
        except AuthenticationFailed:
            raise AuthenticationFailed("Your session has ended. Please sign in again.")
