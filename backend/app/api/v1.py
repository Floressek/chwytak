"""Aggregates versioned routers. Feature routers get included here."""

from fastapi import APIRouter

API_V1_PREFIX = "/api/v1"

router = APIRouter(prefix=API_V1_PREFIX)
