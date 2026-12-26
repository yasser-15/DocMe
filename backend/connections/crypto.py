"""Keeps tokens and secret links unreadable in a copy of the database."""

import base64
import hashlib

from cryptography.fernet import Fernet
from django.conf import settings


def _fernet():
    key = hashlib.sha256(b"docme.connections:" + settings.SECRET_KEY.encode()).digest()
    return Fernet(base64.urlsafe_b64encode(key))


def encrypt(text):
    return _fernet().encrypt(text.encode()).decode()


def decrypt(text):
    """Raises cryptography.fernet.InvalidToken when SECRET_KEY has changed."""
    return _fernet().decrypt(text.encode()).decode()
