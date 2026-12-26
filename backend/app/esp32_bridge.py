import json
import threading
import time
from datetime import datetime, timezone
from typing import Any
from urllib.error import HTTPError, URLError
from urllib.request import Request, urlopen

from .store import Store

RELAY_ENDPOINTS: dict[str, str] = {
    'load-motor-1': '/api/relay1',
    'load-led-1': '/api/relay2',
    'load-led-2': '/api/room3/led',
    'load-motor-2': '/api/room3/motor',
    'load-led-4': '/api/room4/led',
}


def _to_float(value: Any) -> float:
    if isinstance(value, (int, float)) and not isinstance(value, bool):
        return float(value)
    try:
        return float(str(value).strip())
    except (TypeError, ValueError):
        return 0.0


def _to_relay_state(value: Any) -> str | None:
    if value is None:
        return None
    if isinstance(value, bool):
        return 'on' if value else 'off'
    if isinstance(value, (int, float)):
        return 'on' if value != 0 else 'off'
    text = str(value).strip().lower()
    if text in {'on', 'true', '1', 'high'}:
        return 'on'
    if text in {'off', 'false', '0', 'low'}:
        return 'off'
    return None


def _is_online(value: Any) -> bool:
    if isinstance(value, bool):
        return value
    return str(value).strip().lower() in {'online', 'true', '1'}


class Esp32Bridge:
    """Polls a real ESP32 HTTP API and forwards relay commands safely."""

    def __init__(self, base_url: str, store: Store, poll_seconds: float = 5.0):
        self.base_url = base_url.rstrip('/')
        self.store = store
        self.poll_seconds = max(1.0, poll_seconds)
        self._stop = threading.Event()
        self._thread: threading.Thread | None = None
        self._poll_lock = threading.Lock()
        self._cmd_event = threading.Event()
        self._last_power: dict[str, float] = {}
        self._last_time: dict[str, datetime] = {}
        self._energy_kwh: dict[str, float] = {}
        self.online: bool = False
        self.last_error: str | None = None
        self.last_rssi: int | None = None
        self.ads1115_online: bool = False
        self.last_poll_iso: str | None = None

    def ensure_hardware_loads(self) -> None:
        """Enable real ESP32 relay mappings on startup without overwriting user renames."""
        self.store.enable_hardware_mapping(
            load_id='load-led-2',
            relay_channel=3,
        )
        self.store.enable_hardware_mapping(
            load_id='load-motor-2',
            relay_channel=4,
        )
        self.store.ensure_load_if_missing(
            load_id='load-led-4',
            room_id='room-4',
            name='Room 4 LED',
            category='lighting',
            essential=False,
            controllable=True,
            relay_channel=5,
            connected=True,
            shared_circuit=False,
        )

    def start(self) -> None:
        if self._thread is not None and self._thread.is_alive():
            return
        self.ensure_hardware_loads()
        self._stop.clear()
        self._thread = threading.Thread(target=self._loop, daemon=True, name='esp32-bridge')
        self._thread.start()

    def stop(self) -> None:
        self._stop.set()

    def _loop(self) -> None:
        while not self._stop.is_set():
            self.poll_once()
            self._stop.wait(self.poll_seconds)

    def _http_get_json(self, path: str, timeout: float = 5.0) -> dict[str, Any]:
        url = f'{self.base_url}{path}'
        req = Request(url, headers={'Accept': 'application/json'})
        try:
            with urlopen(req, timeout=timeout) as resp:
                raw = resp.read().decode('utf-8', errors='replace')
                data = json.loads(raw) if raw.strip() else {}
                return data if isinstance(data, dict) else {'raw': data}
        except (HTTPError, URLError, TimeoutError, json.JSONDecodeError, OSError) as exc:
            raise RuntimeError(f'ESP32 request failed ({path}): {exc}') from exc

    def _integrate_energy(self, room_id: str, power_w: float, now: datetime) -> float:
        prev_time = self._last_time.get(room_id)
        prev_power = self._last_power.get(room_id)
        total = self._energy_kwh.get(room_id, 0.0)
        if prev_time is not None and prev_power is not None:
            elapsed_h = (now - prev_time).total_seconds() / 3600.0
            if 0 < elapsed_h < 1.0:
                total += ((prev_power + power_w) / 2.0) * elapsed_h / 1000.0
        self._last_time[room_id] = now
        self._last_power[room_id] = power_w
        self._energy_kwh[room_id] = total
        return total

    def poll_once(self) -> bool:
        if self._cmd_event.is_set() or not self._poll_lock.acquire(blocking=False):
            return self.online
        try:
            data = self._http_get_json('/api/status', timeout=3.0)
            if str(data.get('status', '')).lower() != 'online':
                raise RuntimeError('ESP32 reported offline status.')

            now = datetime.now(timezone.utc)
            self.online = True
            self.last_error = None
            self.last_poll_iso = now.isoformat()
            self.last_rssi = int(data['rssi']) if isinstance(data.get('rssi'), (int, float)) else None
            self.ads1115_online = _is_online(data.get('ads1115'))

            room_specs = [
                ('room-1', 'room1Voltage', 'room1Current', 'ZMPT101B / ACS712', 'room1Voltage' in data),
                ('room-2', 'room2Voltage', 'room2Current', 'ZMPT101B / ACS712', 'room2Voltage' in data),
                ('room-3', 'room3Voltage', 'room3Current', 'ZMPT101B / ACS712 (Shared)', 'room3Voltage' in data),
                (
                    'room-4',
                    'room4Voltage',
                    'room4Current',
                    'ADS1115 (online)' if self.ads1115_online else 'ADS1115 (offline)',
                    self.ads1115_online,
                ),
            ]

            for room_id, v_key, a_key, hint, sensor_online in room_specs:
                v = _to_float(data.get(v_key))
                a = _to_float(data.get(a_key))
                p = v * a
                if sensor_online:
                    e = self._integrate_energy(room_id, p, now)
                    self.store.record_telemetry(
                        {
                            'device_id': 'esp32',
                            'room_id': room_id,
                            'load_id': None,
                            'voltage_v': max(0.0, min(300.0, v)),
                            'current_a': max(0.0, min(100.0, a)),
                            'power_w': max(0.0, min(20000.0, p)),
                            'energy_kwh': max(0.0, e),
                            'timestamp': now.isoformat(),
                        }
                    )
                    self.store.update_room_hardware(room_id, connected=True, sensor_hint=hint)
                else:
                    # Keep honest offline sensor state without inventing readings.
                    self.store.update_room_hardware(
                        room_id,
                        connected=False,
                        sensor_hint=hint,
                        voltage_v=0.0,
                        current_a=0.0,
                        power_w=0.0,
                    )

            relay_specs = [
                ('load-motor-1', 'room1Relay', 'room1Voltage' in data),
                ('load-led-1', 'room2Relay', 'room2Voltage' in data),
                ('load-led-2', 'room3LedRelay', 'room3Voltage' in data),
                ('load-motor-2', 'room3MotorRelay', 'room3Voltage' in data),
                ('load-led-4', 'room4LedRelay', 'room4LedRelay' in data),
            ]
            for load_id, key, present in relay_specs:
                relay_state = _to_relay_state(data.get(key))
                if relay_state is not None:
                    self.store.sync_load_hardware(
                        load_id,
                        state=relay_state,
                        connected=present,
                    )
            return True
        except Exception as exc:
            self.online = False
            self.last_error = str(exc)
            return False
        finally:
            self._poll_lock.release()

    def send_relay_command(self, load_id: str, state: str) -> dict[str, Any]:
        endpoint = RELAY_ENDPOINTS.get(load_id)
        if not endpoint:
            raise KeyError(f'No ESP32 relay endpoint mapped for {load_id}.')
        self._cmd_event.set()
        try:
            # Single fast HTTP call to ESP32; do not block waiting on a second /api/status poll.
            result = self._http_get_json(f'{endpoint}?state={state}', timeout=2.5)
            self.online = True
            self.last_error = None
            return result
        finally:
            self._cmd_event.clear()
