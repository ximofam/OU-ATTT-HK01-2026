#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#         http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.
"""
Contains JWT authentication helpers for crAPI workshop service.

LAB-05 Remediation (Defense-in-Depth):
- Keeps `@jwt_auth_required` decorator for view-level enforcement.
- Adds `CustomJWTAuthentication` (DRF BaseAuthentication) and
  `IsJWTAuthenticated` (DRF BasePermission) to support centralized
  Deny-by-Default authentication in `crapi_site/settings.py`.
"""
import logging
from functools import wraps

import jwt
import requests
import urllib3
from django.conf import settings
from rest_framework import status
from rest_framework.authentication import BaseAuthentication
from rest_framework.exceptions import AuthenticationFailed
from rest_framework.permissions import BasePermission
from rest_framework.response import Response

from crapi.user.models import User
from utils import messages

urllib3.disable_warnings(urllib3.exceptions.InsecureRequestWarning)

logger = logging.getLogger()


def _verify_bearer_token(token):
    """Verify JWT with identity service and return the corresponding User."""
    token_json = {"token": token}
    identity_url = settings.IDENTITY_VERIFY
    logger.debug(f"Identity url: {identity_url}, tokenJson: {token_json}")
    try:
        token_verify_response = requests.post(
            identity_url, json=token_json, verify=False, timeout=5
        )
    except requests.RequestException as exc:
        logger.debug(f"Identity service request failed: {exc}", exc_info=True)
        return None

    logger.debug(
        f"Identity url: {identity_url}, token_verify_response: {token_verify_response}"
    )
    if token_verify_response.status_code != status.HTTP_200_OK:
        logger.debug("JWT token verification failed")
        return None

    try:
        decoded = jwt.decode(token, options={"verify_signature": False})
        username = decoded["sub"]
        return User.objects.get(email=username)
    except (jwt.exceptions.DecodeError, KeyError, User.DoesNotExist) as exc:
        logger.debug(
            f"JWT token verification failed with exception: {exc}", exc_info=True
        )
        return None


class CustomJWTAuthentication(BaseAuthentication):
    """Centralized DRF authentication backend validating crAPI Bearer JWT tokens."""

    keyword = "Bearer"

    def authenticate(self, request):
        auth_header = request.META.get("HTTP_AUTHORIZATION")
        if not auth_header:
            return None

        if not auth_header.startswith("Bearer "):
            raise AuthenticationFailed(messages.INVALID_TOKEN)

        token = auth_header[7:].strip()
        if not token:
            raise AuthenticationFailed(messages.INVALID_TOKEN)

        user = _verify_bearer_token(token)
        if user is None:
            raise AuthenticationFailed(messages.INVALID_TOKEN)

        return (user, token)

    def authenticate_header(self, request):
        """Return WWW-Authenticate scheme so DRF responds with HTTP 401 (not 403)."""
        return self.keyword


class IsJWTAuthenticated(BasePermission):
    """Deny-by-Default permission compatible with crAPI's custom User model."""

    message = messages.JWT_REQUIRED

    def has_permission(self, request, view):
        return request.user is not None


def jwt_auth_required(func):
    """
    decorator for authorizing http requests
    :param func: view function of the api
    :return: a new view function which
        calls the actual view function if authorized
        returns error message if not authorized
    """

    @wraps(func)
    def new_func(*args, **kwargs):
        request = args[1]
        # Reuse user already authenticated by CustomJWTAuthentication when available
        if getattr(request, "user", None) is not None and isinstance(request.user, User):
            kwargs["user"] = request.user
            return func(*args, **kwargs)

        auth_header = request.META.get("HTTP_AUTHORIZATION")
        if auth_header and auth_header.startswith("Bearer "):
            token = auth_header[7:]
            user = _verify_bearer_token(token)
            if user is not None:
                kwargs["user"] = user
                return func(*args, **kwargs)
            return Response(
                {"message": messages.INVALID_TOKEN},
                status=status.HTTP_401_UNAUTHORIZED,
                content_type="application/json",
            )

        logger.debug("JWT token not found in request header")
        return Response(
            {"message": messages.JWT_REQUIRED},
            status=status.HTTP_401_UNAUTHORIZED,
            content_type="application/json",
        )

    return new_func
