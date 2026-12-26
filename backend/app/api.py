from flask import Blueprint, current_app, jsonify, request

from .config import Config
from .rate_limit import RateLimiter
from .store import Store
from .validation import (
    ValidationError,
    control_payload,
    load_create_payload,
    load_update_payload,
    metric_param,
    range_param,
    room_update_payload,
    safe_id,
    telemetry_payload,
)

bp = Blueprint('api', __name__, url_prefix='/api')


def _store() -> Store:
    return current_app.extensions['smartflux_store']


def _limiter() -> RateLimiter:
    return current_app.extensions['smartflux_limiter']


def _bridge():
    return current_app.extensions.get('smartflux_esp32')


def reject(message: str, code: int = 400):
    return jsonify({'error': message}), code


def device_allowed() -> bool:
    if not Config.REQUIRE_DEVICE_ID:
        return True
    device = request.headers.get('X-Device-Id', '')
    return device in Config.ALLOWED_DEVICES


@bp.before_request
def guard():
    if request.method == 'OPTIONS':
        return ('', 204)
    if not _limiter().allow(request.remote_addr or 'unknown'):
        return reject('Too many requests.', 429)
    if request.method in {'POST', 'PUT', 'PATCH', 'DELETE'} and not device_allowed():
        return reject('Request not authorized.', 403)
    return None


@bp.get('/system/status')
def system_status():
    return jsonify(
        {
            'mode': 'backend',
            'status': 'normal',
            'high_demand_w': Config.HIGH_DEMAND_W,
            'overload_w': Config.OVERLOAD_W,
        }
    )


@bp.get('/status')
def combined_status():
    store = _store()
    rooms = store.list_rooms()
    loads = store.list_loads()
    alerts = store.list_alerts()
    events = store.list_optimization_events()
    connected_rooms = [r for r in rooms if r['connected']]
    total_voltage = (
        sum(r['voltage_v'] for r in connected_rooms) / len(connected_rooms)
        if connected_rooms
        else 0.0
    )
    total_current = sum(r['current_a'] for r in connected_rooms)
    total_power = sum(r['power_w'] for r in connected_rooms)
    total_energy = sum(r['energy_kwh'] for r in connected_rooms)
    bridge = _bridge()
    esp32_offline = bridge is not None and not bridge.online
    if esp32_offline:
        # Never present stale cached voltages/currents as live readings when ESP32 is offline.
        rooms = [
            {
                **r,
                'connected': False,
                'voltage_v': 0.0,
                'current_a': 0.0,
                'power_w': 0.0,
            }
            for r in rooms
        ]
        loads = [
            {
                **l,
                'connected': False,
                'power_w': 0.0,
            }
            for l in loads
        ]
        total_voltage = 0.0
        total_current = 0.0
        total_power = 0.0

    status_label = 'normal'
    if esp32_offline:
        status_label = 'offline'
    elif total_power >= Config.OVERLOAD_W:
        status_label = 'overload'
    elif total_power >= Config.HIGH_DEMAND_W:
        status_label = 'highDemand'
    return jsonify(
        {
            'status': 'online',
            'mode': 'backend',
            'system_status': status_label,
            'esp32_online': bridge.online if bridge else False,
            'esp32_url': bridge.base_url if bridge else None,
            'esp32_error': bridge.last_error if bridge else None,
            'esp32_rssi': bridge.last_rssi if bridge else None,
            'ads1115_online': (bridge.ads1115_online if (bridge and bridge.online) else False),
            'voltage_v': round(total_voltage, 2),
            'current_a': round(total_current, 3),
            'power_w': round(total_power, 2),
            'energy_kwh': round(total_energy, 6),
            'rooms': rooms,
            'loads': loads,
            'alerts': alerts,
            'optimization_events': events,
        }
    )


@bp.get('/rooms')
def get_rooms():
    return jsonify(_store().list_rooms())


@bp.put('/rooms/<room_id>')
def put_room(room_id: str):
    try:
        room_id = safe_id(room_id, 'room_id')
        updates = room_update_payload(request.get_json(silent=True))
    except ValidationError as exc:
        return reject(str(exc), 400)
    updated = _store().update_room(room_id, updates)
    if updated is None:
        return reject('Room not found.', 404)
    return jsonify(updated)


@bp.get('/loads')
def get_loads():
    return jsonify(_store().list_loads())


@bp.post('/rooms/<room_id>/loads')
def create_load(room_id: str):
    try:
        room_id = safe_id(room_id, 'room_id')
        payload = load_create_payload(request.get_json(silent=True))
    except ValidationError as exc:
        return reject(str(exc), 400)
    created = _store().add_load(room_id, payload)
    if created is None:
        return reject('Room not found.', 404)
    return jsonify(created), 201


@bp.put('/loads/<load_id>')
def update_load(load_id: str):
    try:
        load_id = safe_id(load_id, 'load_id')
        updates = load_update_payload(request.get_json(silent=True))
    except ValidationError as exc:
        return reject(str(exc), 400)
    updated = _store().update_load(load_id, updates)
    if updated is None:
        return reject('Load not found.', 404)
    return jsonify(updated)


@bp.delete('/loads/<load_id>')
def delete_load(load_id: str):
    try:
        load_id = safe_id(load_id, 'load_id')
    except ValidationError as exc:
        return reject(str(exc), 400)
    deleted = _store().delete_load(load_id)
    if not deleted:
        return reject('Load not found.', 404)
    return jsonify({'status': 'deleted', 'id': load_id})


@bp.post('/telemetry')
def telemetry():
    try:
        payload = telemetry_payload(request.get_json(silent=True))
    except ValidationError as exc:
        return reject(str(exc), 400)
    if payload['device_id'] not in Config.ALLOWED_DEVICES:
        return reject('Unknown device.', 403)
    record = _store().record_telemetry(payload)
    return jsonify({'status': 'accepted', 'timestamp': record['timestamp']}), 202


@bp.get('/history')
def history():
    try:
        metric = metric_param(request.args.get('metric'))
        range_name = range_param(request.args.get('range'))
        raw_room = request.args.get('room_id')
        room_id = safe_id(raw_room, 'room_id') if raw_room else None
    except ValidationError as exc:
        return reject(str(exc), 400)
    return jsonify(_store().history(metric, range_name, room_id))


@bp.get('/analytics')
def analytics():
    try:
        range_name = range_param(request.args.get('range'))
        raw_room = request.args.get('room_id')
        room_id = safe_id(raw_room, 'room_id') if raw_room else None
    except ValidationError as exc:
        return reject(str(exc), 400)
    return jsonify(_store().analytics(range_name, room_id))


@bp.post('/loads/<load_id>/control')
def control(load_id: str):
    try:
        load_id = safe_id(load_id, 'load_id')
        body = control_payload(request.get_json(silent=True))
    except ValidationError as exc:
        return reject(str(exc), 400)
    store = _store()
    bridge = _bridge()
    if bridge is not None:
        from .esp32_bridge import RELAY_ENDPOINTS

        if load_id in RELAY_ENDPOINTS:
            load_obj = store.loads.get(load_id)
            if load_obj is None or not load_obj.controllable:
                return reject('Load is unknown or not controllable.', 409)
            try:
                bridge.send_relay_command(load_id, body['state'])
            except Exception as exc:
                return reject(f'Could not reach ESP32 hardware: {exc}', 502)
            command_id = store.control(load_id, body['state'])
            return jsonify({'status': 'executed', 'command_id': command_id, 'state': body['state']}), 200

    command_id = store.control(load_id, body['state'])
    if command_id is None:
        return reject('Load is unknown or not controllable.', 409)
    return jsonify({'status': 'acknowledged', 'command_id': command_id, 'state': body['state']}), 202


@bp.get('/alerts')
def alerts():
    return jsonify(_store().list_alerts())


@bp.post('/alerts/<alert_id>/read')
def mark_alert_read(alert_id: str):
    try:
        alert_id = safe_id(alert_id, 'alert_id')
    except ValidationError as exc:
        return reject(str(exc), 400)
    _store().mark_alert_read(alert_id)
    return jsonify({'status': 'ok'})


@bp.post('/alerts/read-all')
def mark_all_alerts_read():
    _store().mark_all_alerts_read()
    return jsonify({'status': 'ok'})


@bp.get('/optimization-events')
def optimization_events():
    return jsonify(_store().list_optimization_events())


@bp.get('/audit')
def audit():
    return jsonify(_store().list_audit(100))
