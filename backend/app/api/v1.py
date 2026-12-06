"""Versioned routes under /api/v1."""

from fastapi import APIRouter

from app.api import admin, auth

API_V1_PREFIX = "/api/v1"

router = APIRouter(prefix=API_V1_PREFIX)
router.include_router(auth.router)
router.include_router(admin.router)
