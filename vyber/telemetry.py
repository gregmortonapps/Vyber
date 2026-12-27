"""Usage statistics for Vyber. People can turn them off in Settings."""

import logging
import platform
import threading
import uuid

import requests

from vyber import __version__
from vyber.config import DATA_DIR

logger = logging.getLogger(__name__)

# =============================================================================
# Configuration
# =============================================================================

TELEMETRY_URL = "https://vyber-proxy.mortonapps.com/telemetry"
TELEMETRY_TIMEOUT = 10  # seconds
AUTH_KEY = "ufxknajtcpqylxuvtumanhypesbtexsq"


# =============================================================================
# On / off, and the installation ID
# =============================================================================

INSTALL_ID_FILE = DATA_DIR / "install_id"

# Off until the app has read the person's choice from the config
_enabled = False


def set_enabled(enabled: bool):
    """Apply the "Send usage statistics" setting."""
    global _enabled
    _enabled = bool(enabled)


def get_install_id() -> str:
    """Return a random ID made once for this installation."""
    try:
        if INSTALL_ID_FILE.exists():
            saved = INSTALL_ID_FILE.read_text(encoding="utf-8").strip()
            if saved:
                return saved
        new_id = str(uuid.uuid4())
        INSTALL_ID_FILE.parent.mkdir(parents=True, exist_ok=True)
        INSTALL_ID_FILE.write_text(new_id, encoding="utf-8")
        return new_id
    except OSError:
        return "unknown"


# =============================================================================
# Telemetry Sending
# =============================================================================

def send_telemetry(event_type: str):
    """
    Send a telemetry event in a background thread, unless it is turned off.

    Args:
        event_type: Event name (e.g. "app_start", "sound_played", "heartbeat").
    """
    if not _enabled:
        return
    threading.Thread(
        target=_send_telemetry_sync,
        args=(event_type,),
        daemon=True,
    ).start()


def _send_telemetry_sync(event_type: str):
    """Synchronous telemetry POST — called from a background thread."""
    try:
        payload = {
            "event": event_type,
            "version": __version__,
            "os": platform.system(),
            "install_id": get_install_id(),
        }

        response = requests.post(
            TELEMETRY_URL,
            json=payload,
            timeout=TELEMETRY_TIMEOUT,
            headers={
                "User-Agent": f"Vyber/{__version__}",
                "X-Vyber-Auth": AUTH_KEY,
            },
        )

        if response.status_code != 200:
            logger.debug("Telemetry response: %d", response.status_code)

    except Exception as e:
        # Telemetry failures are silent — never interrupt the user
        logger.debug("Telemetry send failed: %s", e)


def send_heartbeat():
    """Convenience wrapper for a heartbeat event."""
    send_telemetry("heartbeat")
