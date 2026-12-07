"""Google OIDC entry point; authorization remains a backend decision."""

import streamlit as st

from panel.config import Settings


def current_token(settings: Settings) -> str | None:
    """Keep the panel closed until Google supplies an ID token for server-side API calls."""
    if not settings.auth_configured:
        st.info("Skonfiguruj logowanie Google, aby otworzyć panel.")
        st.code(
            "GOOGLE_ADMIN_CLIENT_ID\nGOOGLE_ADMIN_CLIENT_SECRET\nADMIN_COOKIE_SECRET\nADMIN_REDIRECT_URI",
            language=None,
        )
        st.caption(
            "Lokalny callback: http://localhost:8501/oauth2callback. "
            "Instrukcja jest w admin/README.md."
        )
        return None
    if not st.user.get("is_logged_in", False):
        st.write("Zaloguj się kontem Google z uprawnieniami administratora.")
        if st.button("Zaloguj z Google", type="primary"):
            st.login()
        return None
    with st.sidebar:
        st.caption("Zalogowano przez Google")
        if st.button("Wyloguj", key="logout"):
            st.logout()
    token = st.user.tokens.get("id")
    if not isinstance(token, str) or not token:
        st.warning("Sesja wymaga ponownego logowania.")
        if st.button("Zaloguj ponownie", key="missing_token_logout"):
            st.logout()
        return None
    return token
