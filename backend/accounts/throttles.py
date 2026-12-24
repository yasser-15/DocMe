import hashlib

from rest_framework.throttling import SimpleRateThrottle


class IPThrottle(SimpleRateThrottle):
    def get_cache_key(self, request, view):
        return self.cache_format % {"scope": self.scope, "ident": self.get_ident(request)}


class LoginIPThrottle(IPThrottle):
    scope = "login_ip"


class RegisterIPThrottle(IPThrottle):
    scope = "register_ip"


class LoginEmailThrottle(SimpleRateThrottle):
    scope = "login_email"

    def get_cache_key(self, request, view):
        email = request.data.get("email") if isinstance(request.data, dict) else None
        if not isinstance(email, str):
            return None
        # Hashed so the cache never holds an address.
        ident = hashlib.sha256(
            email.strip().lower().encode(errors="replace")
        ).hexdigest()
        return self.cache_format % {"scope": self.scope, "ident": ident}
