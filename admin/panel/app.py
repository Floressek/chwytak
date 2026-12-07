"""Streamlit entry point; no panel screen is available before backend authorization."""

import logging

import streamlit as st
from pydantic import ValidationError

from panel import state
from panel.auth import current_token
from panel.client import AdminApi, ApiError
from panel.config import Settings
from panel.drafts import DraftError
from panel.views import boards, workouts

logger = logging.getLogger(__name__)


def main() -> None:
    """Authorize on every rerun, then render shared catalog and workout operations."""
    st.set_page_config(page_title="Chwytak · Panel admina", page_icon="🪵", layout="wide")
    st.title("Chwytak")
    st.caption("Panel administratora · katalog i treningi publiczne")
    try:
        settings = Settings()
    except ValidationError:
        st.error("Nieprawidłowa konfiguracja panelu. Sprawdź zmienne w admin/README.md.")
        return
    token = current_token(settings)
    if token is None:
        return
    api = AdminApi(settings.api_url, token)
    try:
        api.me()
        with st.sidebar:
            st.title("Pracownia treningów")
            page = st.radio("Sekcja", ["Katalog tablic", "Treningi publiczne"], key=state.PAGE)
            if st.button("Odśwież dane"):
                st.session_state.pop(state.PREVIEW_IMAGES, None)
                st.rerun()
            st.caption(
                "Szkice są prywatne dla tej sesji. Pobierz szkic JSON, jeśli "
                "chcesz go zachować po zamknięciu panelu."
            )
        flash = state.take_flash()
        if flash:
            st.success(flash)
        if page == "Katalog tablic":
            boards.page(api, settings)
        else:
            workouts.page(api, settings)
    except ApiError as exc:
        st.error(str(exc))
        if exc.status in {401, 403} and st.button("Zmień konto lub zaloguj ponownie"):
            st.logout()
    except DraftError as exc:
        st.error(str(exc))
    except (ValueError, KeyError, TypeError) as exc:
        # Pydantic geometry errors and unexpected data shapes; their text is not user-facing.
        logger.warning("Draft rejected error_type=%s", type(exc).__name__)
        st.error(
            "Sprawdź dane szkicu, wymagane pola i pozycje chwytów. Prostokąty "
            "muszą mieścić się w zdjęciu."
        )
    except OSError as exc:
        logger.warning("Draft unavailable error_type=%s", type(exc).__name__)
        st.error("Nie udało się odczytać szkicu lub zdjęcia.")
    finally:
        api.close()


if __name__ == "__main__":
    main()
