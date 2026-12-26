from datetime import datetime
from typing import Any

from .config import Config

MAX_ID_LEN = 80
MAX_NAME_LEN = 80
VALID_STATES = {'on', 'off'}
VALID_RANGES = {'today', 'days7', 'days30', 'hour1', 'hour6', 'hour24', 'week', 'month'}
VALID_METRICS = {'power', 'energy', 'voltage', 'current'}


class ValidationError(ValueError):
    pass


def safe_id(value: Any, field: str) -> str:
    if (
        not isinstance(value, str)
        or not value
        or len(value) > MAX_ID_LEN
        or not value.replace('-', '').replace('_', '').isalnum()
    ):
        raise ValidationError(f'invalid {field}')
    return value


def safe_label(value: Any, field: str, *, allow_empty: bool = False) -> str:
    if not isinstance(value, str):
        raise ValidationError(f'invalid {field}')
    cleaned = value.strip()
    if (not cleaned and not allow_empty) or len(cleaned) > MAX_NAME_LEN:
        raise ValidationError(f'invalid {field}')
    return cleaned


def control_payload(data: Any) -> dict[str, str]:
    if not isinstance(data, dict) or set(data.keys()) - {'state'} or data.get('state') not in VALID_STATES:
        raise ValidationError('invalid control payload')
    return {'state': data['state']}


def telemetry_payload(data: Any) -> dict[str, Any]:
    if not isinstance(data, dict):
        raise ValidationError('invalid telemetry payload')
    required = {'device_id', 'room_id', 'voltage_v', 'current_a', 'power_w', 'energy_kwh', 'timestamp'}
    optional = {'load_id'}
    allowed = required | optional
    if set(data) - allowed or not required.issubset(data):
        raise ValidationError('invalid telemetry fields')
    device_id = safe_id(data['device_id'], 'device_id')
    room_id = safe_id(data['room_id'], 'room_id')
    out: dict[str, Any] = {'device_id': device_id, 'room_id': room_id}
    if 'load_id' in data and data['load_id'] is not None:
        out['load_id'] = safe_id(data['load_id'], 'load_id')
    else:
        out['load_id'] = None
    numbers = {
        'voltage_v': (0.0, 300.0),
        'current_a': (0.0, 100.0),
        'power_w': (0.0, 20000.0),
        'energy_kwh': (0.0, 1000000.0),
    }
    for key, (low, high) in numbers.items():
        value = data[key]
        if isinstance(value, bool) or not isinstance(value, (int, float)) or not low <= value <= high:
            raise ValidationError(f'invalid {key}')
        out[key] = float(value)
    try:
        parsed_ts = datetime.fromisoformat(str(data['timestamp']).replace('Z', '+00:00'))
    except ValueError as exc:
        raise ValidationError('invalid timestamp') from exc
    out['timestamp'] = parsed_ts.isoformat()
    return out


def room_update_payload(data: Any) -> dict[str, Any]:
    if not isinstance(data, dict) or not data:
        raise ValidationError('invalid room payload')
    allowed = {'name', 'type', 'enabled'}
    if set(data) - allowed:
        raise ValidationError('invalid room fields')
    out: dict[str, Any] = {}
    if 'name' in data:
        out['name'] = safe_label(data['name'], 'name')
    if 'type' in data:
        out['type'] = safe_label(data['type'], 'type', allow_empty=True)
    if 'enabled' in data:
        if not isinstance(data['enabled'], bool):
            raise ValidationError('invalid enabled')
        out['enabled'] = data['enabled']
    if not out:
        raise ValidationError('empty room update')
    return out


def load_create_payload(data: Any) -> dict[str, Any]:
    if not isinstance(data, dict):
        raise ValidationError('invalid load payload')
    allowed = {'name', 'category', 'essential', 'controllable', 'relay_channel'}
    if set(data) - allowed or 'name' not in data:
        raise ValidationError('invalid load fields')
    name = safe_label(data['name'], 'name')
    category = data.get('category', 'appliance')
    if not isinstance(category, str) or category not in Config.ALLOWED_CATEGORIES:
        raise ValidationError('invalid category')
    essential = data.get('essential', False)
    if not isinstance(essential, bool):
        raise ValidationError('invalid essential')
    controllable = data.get('controllable', False)
    if not isinstance(controllable, bool):
        raise ValidationError('invalid controllable')
    relay_channel = data.get('relay_channel')
    if relay_channel is not None:
        if isinstance(relay_channel, bool) or not isinstance(relay_channel, int) or not 1 <= relay_channel <= 16:
            raise ValidationError('invalid relay_channel')
    return {
        'name': name,
        'category': category,
        'essential': essential,
        'controllable': controllable and relay_channel is not None,
        'relay_channel': relay_channel,
    }


def load_update_payload(data: Any) -> dict[str, Any]:
    if not isinstance(data, dict) or not data:
        raise ValidationError('invalid load payload')
    allowed = {'name', 'category', 'essential', 'controllable'}
    if set(data) - allowed:
        raise ValidationError('invalid load fields')
    out: dict[str, Any] = {}
    if 'name' in data:
        out['name'] = safe_label(data['name'], 'name')
    if 'category' in data:
        category = data['category']
        if not isinstance(category, str) or category not in Config.ALLOWED_CATEGORIES:
            raise ValidationError('invalid category')
        out['category'] = category
    if 'essential' in data:
        if not isinstance(data['essential'], bool):
            raise ValidationError('invalid essential')
        out['essential'] = data['essential']
    if 'controllable' in data:
        if not isinstance(data['controllable'], bool):
            raise ValidationError('invalid controllable')
        out['controllable'] = data['controllable']
    if not out:
        raise ValidationError('empty load update')
    return out


def range_param(value: Any) -> str:
    if value is None or value == '':
        return 'today'
    if not isinstance(value, str) or value not in VALID_RANGES:
        raise ValidationError('invalid range')
    return value


def metric_param(value: Any) -> str:
    if value is None or value == '':
        return 'power'
    if not isinstance(value, str) or value not in VALID_METRICS:
        raise ValidationError('invalid metric')
    return value
