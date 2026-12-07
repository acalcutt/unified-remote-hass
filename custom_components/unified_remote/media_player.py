"""Media Player platform for Unified Remote."""
from __future__ import annotations

import logging
from datetime import datetime
from typing import Any

from homeassistant.components.media_player import (
    MediaPlayerDeviceClass,
    MediaPlayerEntity,
    MediaPlayerEntityFeature,
    MediaPlayerState,
)
from homeassistant.config_entries import ConfigEntry
from homeassistant.core import HomeAssistant, callback
from homeassistant.exceptions import HomeAssistantError
from homeassistant.helpers.entity_platform import AddEntitiesCallback
from homeassistant.helpers.device_registry import DeviceInfo
from homeassistant.util import dt as dt_util

from .client import REMOTE_MEDIA, REMOTE_NOW_PLAYING, UnifiedRemoteClient
from .const import DOMAIN, CONF_UR_HOST, CONF_NAME

_LOGGER = logging.getLogger(__name__)

# how long a command waits for the client to reconnect before it fails
COMMAND_CONNECT_WAIT = 5.0

# HA Now Playing's np_state label (Windows' playback status) → entity state
NOW_PLAYING_STATES: dict[str, MediaPlayerState] = {
    "Playing": MediaPlayerState.PLAYING,
    "Paused": MediaPlayerState.PAUSED,
    "Changing": MediaPlayerState.BUFFERING,
    "Stopped": MediaPlayerState.IDLE,
    "Opened": MediaPlayerState.IDLE,
    "Closed": MediaPlayerState.IDLE,
    "Nothing playing": MediaPlayerState.IDLE,
}

# a position this far from where it should be by now counts as a seek
SEEK_SECONDS = 3.0


def _parse_time(text: str) -> tuple[float, float] | None:
    """'1:23 / 1:02:03' → (83, 3723); None for anything else."""
    try:
        position, duration = (part.strip() for part in text.split("/"))

        def seconds(clock: str) -> float:
            total = 0.0
            for piece in clock.split(":"):
                total = total * 60 + int(piece)
            return total

        return seconds(position), seconds(duration)
    except ValueError:
        return None


async def async_setup_entry(
    hass: HomeAssistant,
    entry: ConfigEntry,
    async_add_entities: AddEntitiesCallback,
) -> None:
    """Set up the Unified Remote media player from a config entry."""
    client: UnifiedRemoteClient = hass.data[DOMAIN][entry.entry_id]
    name = entry.data.get(CONF_NAME) or entry.title or f"Unified Remote {entry.data.get(CONF_UR_HOST)}"

    async_add_entities([UnifiedRemoteMediaPlayer(client, name, entry.entry_id)])


class UnifiedRemoteMediaPlayer(MediaPlayerEntity):
    """Representation of a Unified Remote Media Player.

    With the HA Now Playing remote installed on the server, it reports what Windows is playing
    and sends real play and pause. Without it, it uses Unified.Media's media keys and, since
    those can't report anything, shows "playing" whenever the server is connected.
    """

    _attr_has_entity_name = True
    _attr_name = None  # Use device name
    _attr_device_class = MediaPlayerDeviceClass.SPEAKER
    # the client reports connection changes and label updates itself
    _attr_should_poll = False
    _attr_supported_features = (
        MediaPlayerEntityFeature.PLAY
        | MediaPlayerEntityFeature.PAUSE
        | MediaPlayerEntityFeature.STOP
        | MediaPlayerEntityFeature.PREVIOUS_TRACK
        | MediaPlayerEntityFeature.NEXT_TRACK
        | MediaPlayerEntityFeature.VOLUME_STEP
        | MediaPlayerEntityFeature.VOLUME_MUTE
    )

    def __init__(self, client: UnifiedRemoteClient, name: str, entry_id: str) -> None:
        """Initialize the media player."""
        self._client = client
        self._attr_unique_id = f"{entry_id}_media"
        self._attr_device_info = DeviceInfo(
            identifiers={(DOMAIN, entry_id)},
            name=name,
            manufacturer="Unified Intents",
            model="Unified Remote Server",
        )
        self._labels: dict[str, str] = {}  # HA Now Playing's np_* labels
        self._position: float | None = None
        self._duration: float | None = None
        self._position_at: datetime | None = None

    # ── State ──────────────────────────────────────────────────────────────────

    @property
    def _now_playing(self) -> bool:
        return self._client.now_playing

    @property
    def state(self) -> MediaPlayerState | None:
        """Off while the server is unreachable; else what HA Now Playing reports, or playing."""
        if not self._client.is_connected():
            return MediaPlayerState.OFF
        if self._now_playing:
            known = NOW_PLAYING_STATES.get(self._labels.get("np_state", ""))
            if known is not None:
                return known
        # Unified.Media, or a player Windows doesn't report on (VLC 3): keep every control usable
        return MediaPlayerState.PLAYING

    @property
    def assumed_state(self) -> bool:
        """True when the state is a guess, so the UI offers both play and pause."""
        return not (self._now_playing and self._labels.get("np_state") in NOW_PLAYING_STATES)

    @property
    def media_title(self) -> str | None:
        return self._labels.get("np_title") or None if self._now_playing else None

    @property
    def media_artist(self) -> str | None:
        return self._labels.get("np_artist") or None if self._now_playing else None

    @property
    def app_name(self) -> str | None:
        return self._labels.get("np_app") or None if self._now_playing else None

    @property
    def media_duration(self) -> float | None:
        return self._duration if self._now_playing else None

    @property
    def media_position(self) -> float | None:
        return self._position if self._now_playing else None

    @property
    def media_position_updated_at(self) -> datetime | None:
        return self._position_at if self._now_playing else None

    async def async_added_to_hass(self) -> None:
        """Follow the connection and HA Now Playing's label updates."""
        self.async_on_remove(self._client.add_listener(self._from_client_thread(self._connection_changed)))
        self.async_on_remove(self._client.add_message_listener(self._from_client_thread(self._message)))

    def _from_client_thread(self, handler):
        """Run handler(arg) on HA's event loop; the client calls from its own thread."""
        def call(arg: Any) -> None:
            try:
                self.hass.loop.call_soon_threadsafe(handler, arg)
            except RuntimeError:  # the loop is closing
                pass
        return call

    @callback
    def _connection_changed(self, connected: bool) -> None:
        if not connected:
            self._labels.clear()
            self._position = self._duration = self._position_at = None
        self.async_write_ha_state()

    @callback
    def _message(self, message: dict) -> None:
        if message.get("ID") != REMOTE_NOW_PLAYING:
            return
        layout = message.get("Layout")
        controls = layout.get("Controls") if isinstance(layout, dict) else None
        if not isinstance(controls, list):
            return
        changed = False
        for control in controls:
            if not isinstance(control, dict):
                continue
            label, text = control.get("ID"), control.get("Text")
            if not isinstance(label, str) or not label.startswith("np_") or not isinstance(text, str):
                continue
            before = self._labels.get(label)
            self._labels[label] = text
            if label == "np_time":
                changed |= self._time_changed(text)
            elif text != before:
                changed = True
        if changed:
            self.async_write_ha_state()

    def _time_changed(self, text: str) -> bool:
        """Take a new position; True when HA should hear about it.

        The label ticks every second while playing. HA's frontend moves the position on by
        itself, so only a seek, a new duration or a pause needs a state write."""
        parsed = _parse_time(text)
        now = dt_util.utcnow()
        if parsed is None:
            if self._duration is None:
                return False
            self._position = self._duration = self._position_at = None
            return True
        position, duration = parsed
        expected = self._position
        if expected is not None and self._position_at is not None and self.state == MediaPlayerState.PLAYING:
            expected += (now - self._position_at).total_seconds()
        if (expected is None or duration != self._duration
                or abs(position - expected) > SEEK_SECONDS):
            self._position, self._duration, self._position_at = position, duration, now
            return True
        return False

    # ── Commands ───────────────────────────────────────────────────────────────

    def _execute_command(self, action: str, fallback: str | None = None) -> None:
        """Run an action on HA Now Playing, or `fallback` (default: the same) on Unified.Media.

        Raises when it can't be sent, so a voice assistant or automation hears that it failed."""
        if self._now_playing:
            remote, button = REMOTE_NOW_PLAYING, action
        else:
            remote, button = REMOTE_MEDIA, fallback or action
        if not self._client.run_action(remote, button, wait=COMMAND_CONNECT_WAIT):
            raise HomeAssistantError(
                f"Couldn't send {button} to the Unified Remote server at {self._client.host}: not connected"
            )

    def media_play(self) -> None:
        """Play. Unified.Media only has a toggle."""
        self._execute_command("play", "play_pause")

    def media_pause(self) -> None:
        """Pause. Unified.Media only has a toggle."""
        self._execute_command("pause", "play_pause")

    def media_play_pause(self) -> None:
        """Toggle play/pause."""
        self._execute_command("play_pause")

    def media_stop(self) -> None:
        """Stop."""
        self._execute_command("stop")

    def media_previous_track(self) -> None:
        """Previous track."""
        self._execute_command("previous")

    def media_next_track(self) -> None:
        """Next track."""
        self._execute_command("next")

    def volume_up(self) -> None:
        """Raise the PC's volume."""
        self._execute_command("volume_up")

    def volume_down(self) -> None:
        """Lower the PC's volume."""
        self._execute_command("volume_down")

    def mute_volume(self, mute: bool) -> None:
        """Unified Remote only toggles mute, so the mute argument can't be honoured."""
        self._execute_command("volume_mute")
