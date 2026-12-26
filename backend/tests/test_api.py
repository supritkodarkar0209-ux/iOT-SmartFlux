import sys
from datetime import datetime, timedelta, timezone
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parents[1]))
from app.main import create_app


def make_client(tmp_path=None):
    db_path = str(tmp_path / 'test.db') if tmp_path else ':memory:'
    app = create_app(db_path=db_path)
    app.testing = True
    return app.test_client(), app


def test_unknown_relay_is_rejected():
    c, _ = make_client()
    r = c.post('/api/loads/load-led-2/control', json={'state': 'off'})
    assert r.status_code == 409


def test_invalid_payload_is_rejected():
    c, _ = make_client()
    r = c.post('/api/loads/load-motor-1/control', json={'state': 'gpio15'})
    assert r.status_code == 400


def test_unknown_device_telemetry_rejected():
    c, _ = make_client()
    r = c.post(
        '/api/telemetry',
        json={
            'device_id': 'unknown',
            'room_id': 'room-1',
            'voltage_v': 230,
            'current_a': 1,
            'power_w': 230,
            'energy_kwh': 1,
            'timestamp': '2026-10-02T10:00:00+00:00',
        },
    )
    assert r.status_code == 403


def test_malformed_sensor_value_rejected():
    c, _ = make_client()
    r = c.post(
        '/api/telemetry',
        json={
            'device_id': 'demo-device',
            'room_id': 'room-1',
            'voltage_v': 9999,
            'current_a': 1,
            'power_w': 230,
            'energy_kwh': 1,
            'timestamp': '2026-10-02T10:00:00+00:00',
        },
    )
    assert r.status_code == 400


def test_room_and_load_edits_persist_across_restart(tmp_path):
    db_path = str(tmp_path / 'persist.db')
    app1 = create_app(db_path=db_path)
    c1 = app1.test_client()

    # Edit room 1 name and type
    r = c1.put('/api/rooms/room-1', json={'name': 'Workshop', 'type': 'Motor'})
    assert r.status_code == 200
    assert r.get_json()['name'] == 'Workshop'
    assert r.get_json()['id'] == 'room-1'
    assert r.get_json()['connected'] is True

    # Reject changing protected room fields
    bad = c1.put('/api/rooms/room-1', json={'name': 'X', 'connected': False})
    assert bad.status_code == 400

    # Add appliance to reserved Room 4
    created = c1.post(
        '/api/rooms/room-4/loads',
        json={'name': 'Ceiling Fan', 'category': 'fan', 'essential': False, 'controllable': False},
    )
    assert created.status_code == 201
    new_load_id = created.get_json()['id']
    assert created.get_json()['category'] == 'fan'

    # Edit existing appliance
    upd = c1.put(
        '/api/loads/load-motor-1',
        json={'name': 'Pump Motor', 'category': 'motor', 'essential': True},
    )
    assert upd.status_code == 200
    assert upd.get_json()['name'] == 'Pump Motor'
    assert upd.get_json()['essential'] is True

    # Reopen store against the same SQLite database file
    app1.extensions['smartflux_store'].close()
    app2 = create_app(db_path=db_path)
    c2 = app2.test_client()

    rooms = c2.get('/api/rooms').get_json()
    room1 = next(rm for rm in rooms if rm['id'] == 'room-1')
    room4 = next(rm for rm in rooms if rm['id'] == 'room-4')
    assert room1['name'] == 'Workshop'
    assert room1['type'] == 'Motor'
    assert new_load_id in room4['load_ids']

    loads = c2.get('/api/loads').get_json()
    assert any(l['id'] == 'load-motor-1' and l['name'] == 'Pump Motor' for l in loads)
    assert any(l['id'] == new_load_id and l['name'] == 'Ceiling Fan' for l in loads)

    # Delete added load and verify removal persists
    d = c2.delete(f'/api/loads/{new_load_id}')
    assert d.status_code == 200
    loads_after = c2.get('/api/loads').get_json()
    assert all(l['id'] != new_load_id for l in loads_after)
    app2.extensions['smartflux_store'].close()


def test_control_does_not_fabricate_power(tmp_path):
    c, app = make_client(tmp_path)
    r = c.post('/api/loads/load-motor-1/control', json={'state': 'on'})
    assert r.status_code == 202
    loads = c.get('/api/loads').get_json()
    motor = next(l for l in loads if l['id'] == 'load-motor-1')
    assert motor['state'] == 'on'
    assert motor['power_w'] == 0.0
    assert motor['energy_kwh'] == 0.0
    app.extensions['smartflux_store'].close()


def test_analytics_empty_state_has_no_fake_data(tmp_path):
    c, app = make_client(tmp_path)
    assert c.get('/api/history?metric=power&range=today').get_json() == []
    assert c.get('/api/history?metric=energy&range=days7').get_json() == []
    analytics = c.get('/api/analytics?range=today').get_json()
    assert analytics['has_data'] is False
    assert analytics['peak_demand_w'] is None
    assert analytics['average_demand_w'] is None
    assert analytics['total_energy_kwh'] is None
    assert analytics['energy_saved_kwh'] is None
    assert analytics['baseline_available'] is False
    app.extensions['smartflux_store'].close()


def test_telemetry_history_and_analytics_calculations(tmp_path):
    c, app = make_client(tmp_path)
    now = datetime.now(timezone.utc)
    samples = [
        ('room-1', now - timedelta(hours=3), 230.0, 1.0, 230.0, 1.0),
        ('room-1', now - timedelta(hours=1), 230.0, 2.0, 460.0, 1.46),
        ('room-2', now - timedelta(hours=1), 230.0, 0.5, 115.0, 0.2),
        ('room-2', now - timedelta(minutes=20), 230.0, 0.5, 115.0, 0.28),
        ('room-1', now - timedelta(days=3), 230.0, 0.5, 115.0, 0.5),
        ('room-1', now - timedelta(days=15), 230.0, 1.0, 230.0, 0.2),
    ]
    for room_id, ts, v, a, p, e in samples:
        r = c.post(
            '/api/telemetry',
            json={
                'device_id': 'demo-device',
                'room_id': room_id,
                'voltage_v': v,
                'current_a': a,
                'power_w': p,
                'energy_kwh': e,
                'timestamp': ts.isoformat(),
            },
        )
        assert r.status_code == 202

    today = c.get('/api/analytics?range=today').get_json()
    assert today['has_data'] is True
    assert today['sample_count'] == 4
    assert today['peak_demand_w'] == 575.0  # 460 + 115 in the same bucket
    assert today['total_energy_kwh'] == round((1.46 - 1.0) + (0.28 - 0.2), 6)
    assert today['baseline_available'] is False
    assert today['energy_saved_kwh'] is None

    # Filter by room-1
    r1 = c.get('/api/analytics?range=today&room_id=room-1').get_json()
    assert r1['peak_demand_w'] == 460.0
    assert r1['average_demand_w'] == 345.0

    # 7 days vs 30 days include older samples
    d7 = c.get('/api/analytics?range=days7&room_id=room-1').get_json()
    d30 = c.get('/api/analytics?range=days30&room_id=room-1').get_json()
    assert d7['sample_count'] == 3
    assert d30['sample_count'] == 4

    # History endpoint returns real points
    hist_power = c.get('/api/history?metric=power&range=today').get_json()
    assert len(hist_power) >= 2
    app.extensions['smartflux_store'].close()
