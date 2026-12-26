import sqlite3
from collections import defaultdict
from dataclasses import dataclass
from datetime import datetime, timedelta, timezone
from threading import Lock
from time import time
from typing import Any
from uuid import uuid4

from .config import Config


@dataclass(frozen=True)
class Load:
    id: str
    room_id: str
    name: str
    category: str
    essential: bool
    controllable: bool
    relay_channel: int | None
    state: str = 'off'
    connected: bool = True
    power_w: float = 0.0
    energy_kwh: float = 0.0


def _parse_iso(ts: str) -> datetime:
    dt = datetime.fromisoformat(ts.replace('Z', '+00:00'))
    if dt.tzinfo is None:
        return dt.replace(tzinfo=timezone.utc)
    return dt.astimezone(timezone.utc)


def _range_window(range_name: str) -> tuple[timedelta, timedelta]:
    """Return (lookback duration, bucket size) for a requested range."""
    if range_name in ('today', 'hour24'):
        return timedelta(hours=24), timedelta(minutes=30)
    if range_name == 'hour1':
        return timedelta(hours=1), timedelta(minutes=5)
    if range_name == 'hour6':
        return timedelta(hours=6), timedelta(minutes=15)
    if range_name in ('days7', 'week'):
        return timedelta(days=7), timedelta(hours=6)
    if range_name in ('days30', 'month'):
        return timedelta(days=30), timedelta(days=1)
    return timedelta(hours=24), timedelta(minutes=30)


def _bucket_start(dt: datetime, bucket: timedelta) -> datetime:
    epoch_s = int(dt.timestamp())
    size_s = max(60, int(bucket.total_seconds()))
    floored = (epoch_s // size_s) * size_s
    return datetime.fromtimestamp(floored, tz=timezone.utc)


class Store:
    def __init__(self, db_path: str | None = None):
        self.db_path = db_path or Config.DB_PATH
        self._lock = Lock()
        self._conn = sqlite3.connect(self.db_path, check_same_thread=False)
        self._conn.row_factory = sqlite3.Row
        with self._lock:
            self._conn.execute('PRAGMA foreign_keys = ON')
            if self.db_path != ':memory:':
                self._conn.execute('PRAGMA journal_mode = WAL')
            self._init_schema()
            self._seed_if_empty()

    def _init_schema(self) -> None:
        self._conn.executescript(
            """
            CREATE TABLE IF NOT EXISTS rooms (
                id TEXT PRIMARY KEY,
                name TEXT NOT NULL,
                type TEXT NOT NULL DEFAULT '',
                enabled INTEGER NOT NULL DEFAULT 1,
                connected INTEGER NOT NULL DEFAULT 0,
                sensor_hint TEXT,
                voltage_v REAL NOT NULL DEFAULT 0.0,
                current_a REAL NOT NULL DEFAULT 0.0,
                power_w REAL NOT NULL DEFAULT 0.0,
                energy_kwh REAL NOT NULL DEFAULT 0.0,
                sort_order INTEGER NOT NULL DEFAULT 0
            );

            CREATE TABLE IF NOT EXISTS loads (
                id TEXT PRIMARY KEY,
                room_id TEXT NOT NULL,
                name TEXT NOT NULL,
                category TEXT NOT NULL DEFAULT 'appliance',
                essential INTEGER NOT NULL DEFAULT 0,
                controllable INTEGER NOT NULL DEFAULT 0,
                relay_channel INTEGER,
                state TEXT NOT NULL DEFAULT 'off',
                connected INTEGER NOT NULL DEFAULT 1,
                shared_circuit INTEGER NOT NULL DEFAULT 0,
                power_w REAL NOT NULL DEFAULT 0.0,
                energy_kwh REAL NOT NULL DEFAULT 0.0,
                FOREIGN KEY (room_id) REFERENCES rooms(id) ON DELETE CASCADE
            );

            CREATE TABLE IF NOT EXISTS telemetry (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                device_id TEXT NOT NULL,
                room_id TEXT NOT NULL,
                load_id TEXT,
                voltage_v REAL NOT NULL,
                current_a REAL NOT NULL,
                power_w REAL NOT NULL,
                energy_kwh REAL NOT NULL,
                timestamp TEXT NOT NULL,
                timestamp_epoch REAL NOT NULL
            );

            CREATE INDEX IF NOT EXISTS idx_telemetry_epoch
                ON telemetry(timestamp_epoch);
            CREATE INDEX IF NOT EXISTS idx_telemetry_room_epoch
                ON telemetry(room_id, timestamp_epoch);

            CREATE TABLE IF NOT EXISTS alerts (
                id TEXT PRIMARY KEY,
                title TEXT NOT NULL,
                description TEXT NOT NULL,
                severity TEXT NOT NULL,
                room_id TEXT,
                load_id TEXT,
                read INTEGER NOT NULL DEFAULT 0,
                timestamp TEXT NOT NULL
            );

            CREATE TABLE IF NOT EXISTS optimization_events (
                id TEXT PRIMARY KEY,
                reason TEXT NOT NULL,
                action TEXT NOT NULL,
                demand_before_w REAL NOT NULL,
                demand_after_w REAL NOT NULL,
                duration_hours REAL NOT NULL DEFAULT 0.0,
                load_id TEXT,
                timestamp TEXT NOT NULL,
                timestamp_epoch REAL NOT NULL
            );

            CREATE TABLE IF NOT EXISTS audit (
                command_id TEXT PRIMARY KEY,
                load_id TEXT NOT NULL,
                state TEXT NOT NULL,
                result TEXT NOT NULL,
                timestamp REAL NOT NULL
            );
            """
        )
        self._conn.commit()

    def _seed_if_empty(self) -> None:
        count = self._conn.execute('SELECT COUNT(*) FROM rooms').fetchone()[0]
        if count > 0:
            return
        rooms = [
            ('room-1', 'Room 1', 'Motor area', 1, 1, 'ZMPT101B / ACS712', 1),
            ('room-2', 'Room 2', 'Lighting', 1, 1, 'ZMPT101B / ACS712', 2),
            ('room-3', 'Room 3', 'Lighting + Motor', 1, 1, 'ZMPT101B / ACS712', 3),
            ('room-4', 'Room 4', 'LED Room', 1, 0, 'ADS1115', 4),
        ]
        self._conn.executemany(
            """
            INSERT INTO rooms (id, name, type, enabled, connected, sensor_hint, sort_order)
            VALUES (?, ?, ?, ?, ?, ?, ?)
            """,
            rooms,
        )
        loads = [
            ('load-motor-1', 'room-1', 'Motor', 'motor', 0, 1, 1, 'off', 1, 0),
            ('load-led-1', 'room-2', 'LED', 'lighting', 0, 1, 2, 'off', 1, 0),
            ('load-led-2', 'room-3', 'LED', 'lighting', 1, 0, None, 'off', 1, 1),
            ('load-motor-2', 'room-3', 'Motor', 'motor', 0, 1, 3, 'off', 1, 1),
        ]
        self._conn.executemany(
            """
            INSERT INTO loads (
                id, room_id, name, category, essential, controllable,
                relay_channel, state, connected, shared_circuit
            )
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """,
            loads,
        )
        self._conn.commit()

    def _row_to_load_dict(self, row: sqlite3.Row) -> dict[str, Any]:
        return {
            'id': row['id'],
            'room_id': row['room_id'],
            'name': row['name'],
            'category': row['category'],
            'essential': bool(row['essential']),
            'controllable': bool(row['controllable']),
            'relay_channel': row['relay_channel'],
            'state': row['state'],
            'connected': bool(row['connected']),
            'shared_circuit': bool(row['shared_circuit']),
            'power_w': float(row['power_w']),
            'energy_kwh': float(row['energy_kwh']),
        }

    def _row_to_room_dict(self, row: sqlite3.Row, load_ids: list[str]) -> dict[str, Any]:
        return {
            'id': row['id'],
            'name': row['name'],
            'type': row['type'],
            'enabled': bool(row['enabled']),
            'connected': bool(row['connected']),
            'sensor_hint': row['sensor_hint'],
            'load_ids': load_ids,
            'voltage_v': float(row['voltage_v']),
            'current_a': float(row['current_a']),
            'power_w': float(row['power_w']),
            'energy_kwh': float(row['energy_kwh']),
        }

    @property
    def rooms(self) -> list[dict[str, Any]]:
        return self.list_rooms()

    @property
    def loads(self) -> dict[str, Load]:
        with self._lock:
            rows = self._conn.execute('SELECT * FROM loads ORDER BY room_id, id').fetchall()
            return {
                r['id']: Load(
                    id=r['id'],
                    room_id=r['room_id'],
                    name=r['name'],
                    category=r['category'],
                    essential=bool(r['essential']),
                    controllable=bool(r['controllable']),
                    relay_channel=r['relay_channel'],
                    state=r['state'],
                    connected=bool(r['connected']),
                    power_w=float(r['power_w']),
                    energy_kwh=float(r['energy_kwh']),
                )
                for r in rows
            }

    @property
    def telemetry(self) -> list[dict[str, Any]]:
        with self._lock:
            rows = self._conn.execute(
                """
                SELECT device_id, room_id, load_id, voltage_v, current_a,
                       power_w, energy_kwh, timestamp
                FROM telemetry
                ORDER BY timestamp_epoch ASC
                """
            ).fetchall()
            return [dict(r) for r in rows]

    @property
    def audit(self) -> list[dict[str, Any]]:
        return self.list_audit(100)

    def list_rooms(self) -> list[dict[str, Any]]:
        with self._lock:
            room_rows = self._conn.execute(
                'SELECT * FROM rooms ORDER BY sort_order ASC, id ASC'
            ).fetchall()
            load_rows = self._conn.execute(
                'SELECT id, room_id FROM loads ORDER BY id ASC'
            ).fetchall()
            load_map: dict[str, list[str]] = defaultdict(list)
            for lr in load_rows:
                load_map[lr['room_id']].append(lr['id'])
            return [self._row_to_room_dict(r, load_map.get(r['id'], [])) for r in room_rows]

    def get_room(self, room_id: str) -> dict[str, Any] | None:
        with self._lock:
            row = self._conn.execute(
                'SELECT * FROM rooms WHERE id = ?',
                (room_id,),
            ).fetchone()
            if row is None:
                return None
            load_ids = [
                r['id']
                for r in self._conn.execute(
                    'SELECT id FROM loads WHERE room_id = ? ORDER BY id ASC',
                    (room_id,),
                ).fetchall()
            ]
            return self._row_to_room_dict(row, load_ids)

    def update_room(self, room_id: str, updates: dict[str, Any]) -> dict[str, Any] | None:
        with self._lock:
            existing = self._conn.execute(
                'SELECT * FROM rooms WHERE id = ?',
                (room_id,),
            ).fetchone()
            if existing is None:
                return None
            name = updates.get('name', existing['name'])
            room_type = updates.get('type', existing['type'])
            enabled = int(updates['enabled']) if 'enabled' in updates else existing['enabled']
            self._conn.execute(
                'UPDATE rooms SET name = ?, type = ?, enabled = ? WHERE id = ?',
                (name, room_type, enabled, room_id),
            )
            self._conn.commit()
        return self.get_room(room_id)

    def list_loads(self) -> list[dict[str, Any]]:
        with self._lock:
            rows = self._conn.execute(
                """
                SELECT l.*
                FROM loads l
                LEFT JOIN rooms r ON r.id = l.room_id
                ORDER BY COALESCE(r.sort_order, 999), l.id ASC
                """
            ).fetchall()
            return [self._row_to_load_dict(r) for r in rows]

    def add_load(self, room_id: str, payload: dict[str, Any]) -> dict[str, Any] | None:
        with self._lock:
            room = self._conn.execute(
                'SELECT id, connected FROM rooms WHERE id = ?',
                (room_id,),
            ).fetchone()
            if room is None:
                return None
            load_id = f'load-{uuid4().hex[:10]}'
            relay_channel = payload.get('relay_channel')
            controllable = int(bool(payload.get('controllable', False)) and relay_channel is not None)
            self._conn.execute(
                """
                INSERT INTO loads (
                    id, room_id, name, category, essential, controllable,
                    relay_channel, state, connected, shared_circuit, power_w, energy_kwh
                )
                VALUES (?, ?, ?, ?, ?, ?, ?, 'off', ?, 0, 0.0, 0.0)
                """,
                (
                    load_id,
                    room_id,
                    payload['name'],
                    payload['category'],
                    int(bool(payload.get('essential', False))),
                    controllable,
                    relay_channel,
                    int(bool(room['connected'])),
                ),
            )
            self._conn.commit()
            row = self._conn.execute('SELECT * FROM loads WHERE id = ?', (load_id,)).fetchone()
            return self._row_to_load_dict(row)

    def update_load(self, load_id: str, updates: dict[str, Any]) -> dict[str, Any] | None:
        with self._lock:
            existing = self._conn.execute(
                'SELECT * FROM loads WHERE id = ?',
                (load_id,),
            ).fetchone()
            if existing is None:
                return None
            name = updates.get('name', existing['name'])
            category = updates.get('category', existing['category'])
            essential = int(updates['essential']) if 'essential' in updates else existing['essential']
            if 'controllable' in updates:
                controllable = int(bool(updates['controllable']) and existing['relay_channel'] is not None)
            else:
                controllable = existing['controllable']
            self._conn.execute(
                """
                UPDATE loads
                SET name = ?, category = ?, essential = ?, controllable = ?
                WHERE id = ?
                """,
                (name, category, essential, controllable, load_id),
            )
            self._conn.commit()
            row = self._conn.execute('SELECT * FROM loads WHERE id = ?', (load_id,)).fetchone()
            return self._row_to_load_dict(row)

    def delete_load(self, load_id: str) -> bool:
        with self._lock:
            cur = self._conn.execute('DELETE FROM loads WHERE id = ?', (load_id,))
            self._conn.commit()
            return cur.rowcount > 0

    def enable_hardware_mapping(self, load_id: str, relay_channel: int) -> None:
        with self._lock:
            self._conn.execute(
                """
                UPDATE loads
                SET relay_channel = ?, controllable = 1
                WHERE id = ? AND relay_channel IS NULL
                """,
                (relay_channel, load_id),
            )
            self._conn.commit()

    def ensure_load_if_missing(
        self,
        *,
        load_id: str,
        room_id: str,
        name: str,
        category: str,
        essential: bool,
        controllable: bool,
        relay_channel: int | None,
        connected: bool,
        shared_circuit: bool,
    ) -> None:
        with self._lock:
            existing = self._conn.execute(
                'SELECT id FROM loads WHERE id = ?',
                (load_id,),
            ).fetchone()
            if existing is not None:
                return
            room = self._conn.execute(
                'SELECT id FROM rooms WHERE id = ?',
                (room_id,),
            ).fetchone()
            if room is None:
                return
            self._conn.execute(
                """
                INSERT INTO loads (
                    id, room_id, name, category, essential, controllable,
                    relay_channel, state, connected, shared_circuit, power_w, energy_kwh
                )
                VALUES (?, ?, ?, ?, ?, ?, ?, 'off', ?, ?, 0.0, 0.0)
                """,
                (
                    load_id,
                    room_id,
                    name,
                    category,
                    int(essential),
                    int(controllable),
                    relay_channel,
                    int(connected),
                    int(shared_circuit),
                ),
            )
            self._conn.commit()

    def update_room_hardware(
        self,
        room_id: str,
        *,
        connected: bool,
        sensor_hint: str,
        voltage_v: float | None = None,
        current_a: float | None = None,
        power_w: float | None = None,
    ) -> None:
        with self._lock:
            if voltage_v is not None and current_a is not None and power_w is not None:
                self._conn.execute(
                    """
                    UPDATE rooms
                    SET connected = ?, sensor_hint = ?, voltage_v = ?, current_a = ?, power_w = ?
                    WHERE id = ?
                    """,
                    (int(connected), sensor_hint, voltage_v, current_a, power_w, room_id),
                )
            else:
                self._conn.execute(
                    'UPDATE rooms SET connected = ?, sensor_hint = ? WHERE id = ?',
                    (int(connected), sensor_hint, room_id),
                )
            self._conn.commit()

    def sync_load_hardware(self, load_id: str, *, state: str, connected: bool) -> None:
        with self._lock:
            self._conn.execute(
                'UPDATE loads SET state = ?, connected = ? WHERE id = ?',
                (state, int(connected), load_id),
            )
            self._conn.commit()

    def record_telemetry(self, payload: dict[str, Any]) -> dict[str, Any]:
        dt = _parse_iso(payload['timestamp'])
        epoch = dt.timestamp()
        with self._lock:
            self._conn.execute(
                """
                INSERT INTO telemetry (
                    device_id, room_id, load_id, voltage_v, current_a,
                    power_w, energy_kwh, timestamp, timestamp_epoch
                )
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
                (
                    payload['device_id'],
                    payload['room_id'],
                    payload.get('load_id'),
                    payload['voltage_v'],
                    payload['current_a'],
                    payload['power_w'],
                    payload['energy_kwh'],
                    dt.isoformat(),
                    epoch,
                ),
            )
            # Keep room snapshot aligned with latest actual reading.
            self._conn.execute(
                """
                UPDATE rooms
                SET connected = 1,
                    voltage_v = ?,
                    current_a = ?,
                    power_w = ?,
                    energy_kwh = ?
                WHERE id = ?
                """,
                (
                    payload['voltage_v'],
                    payload['current_a'],
                    payload['power_w'],
                    payload['energy_kwh'],
                    payload['room_id'],
                ),
            )
            if payload.get('load_id'):
                self._conn.execute(
                    """
                    UPDATE loads
                    SET connected = 1,
                        power_w = ?,
                        energy_kwh = ?
                    WHERE id = ?
                    """,
                    (payload['power_w'], payload['energy_kwh'], payload['load_id']),
                )
            else:
                # Propagate room circuit reading honestly (shared circuits keep the room reading).
                self._conn.execute(
                    """
                    UPDATE loads
                    SET connected = 1,
                        power_w = ?,
                        energy_kwh = ?
                    WHERE room_id = ?
                    """,
                    (payload['power_w'], payload['energy_kwh'], payload['room_id']),
                )
            self._conn.commit()
        return {**payload, 'timestamp': dt.isoformat()}

    def control(self, load_id: str, state: str) -> str | None:
        with self._lock:
            row = self._conn.execute(
                'SELECT * FROM loads WHERE id = ?',
                (load_id,),
            ).fetchone()
            if row is None or not row['controllable'] or row['relay_channel'] is None:
                return None
            # Only update commanded state and audit trail; never invent power readings.
            self._conn.execute(
                'UPDATE loads SET state = ? WHERE id = ?',
                (state, load_id),
            )
            command_id = f'cmd-{int(time() * 1_000_000)}'
            self._conn.execute(
                """
                INSERT INTO audit (command_id, load_id, state, result, timestamp)
                VALUES (?, ?, ?, 'accepted', ?)
                """,
                (command_id, load_id, state, time()),
            )
            self._conn.commit()
            return command_id

    def _query_telemetry(self, range_name: str, room_id: str | None = None) -> list[sqlite3.Row]:
        lookback, _ = _range_window(range_name)
        cutoff = (datetime.now(timezone.utc) - lookback).timestamp()
        with self._lock:
            if room_id:
                return self._conn.execute(
                    """
                    SELECT * FROM telemetry
                    WHERE timestamp_epoch >= ? AND room_id = ?
                    ORDER BY timestamp_epoch ASC
                    """,
                    (cutoff, room_id),
                ).fetchall()
            return self._conn.execute(
                """
                SELECT * FROM telemetry
                WHERE timestamp_epoch >= ?
                ORDER BY timestamp_epoch ASC
                """,
                (cutoff,),
            ).fetchall()

    def _compute_energy_deltas(self, rows: list[sqlite3.Row]) -> list[tuple[datetime, str, float]]:
        """Compute non-negative energy deltas (kWh) per room from consecutive readings."""
        last_by_room: dict[str, float] = {}
        deltas: list[tuple[datetime, str, float]] = []
        for row in rows:
            room_id = row['room_id']
            energy = float(row['energy_kwh'])
            ts = _parse_iso(row['timestamp'])
            if room_id in last_by_room:
                prev = last_by_room[room_id]
                delta = energy - prev if energy >= prev else 0.0
            else:
                delta = 0.0
            last_by_room[room_id] = energy
            deltas.append((ts, room_id, delta))
        return deltas

    def _series_from_rows(
        self,
        rows: list[sqlite3.Row],
        metric: str,
        range_name: str,
    ) -> list[dict[str, Any]]:
        if not rows:
            return []
        _, bucket_size = _range_window(range_name)

        if metric == 'energy':
            deltas = self._compute_energy_deltas(rows)
            buckets: dict[datetime, float] = defaultdict(float)
            for ts, _, delta in deltas:
                buckets[_bucket_start(ts, bucket_size)] += delta
            return [
                {'time': b.isoformat(), 'value': round(val, 6)}
                for b, val in sorted(buckets.items())
            ]

        # For power/current/voltage: average per room within each bucket,
        # then sum power/current or average voltage across rooms.
        by_bucket_room: dict[datetime, dict[str, list[float]]] = defaultdict(lambda: defaultdict(list))
        for row in rows:
            ts = _parse_iso(row['timestamp'])
            b = _bucket_start(ts, bucket_size)
            key = {
                'power': 'power_w',
                'voltage': 'voltage_v',
                'current': 'current_a',
            }[metric]
            by_bucket_room[b][row['room_id']].append(float(row[key]))

        result: list[dict[str, Any]] = []
        for b in sorted(by_bucket_room.keys()):
            room_avgs = [sum(vals) / len(vals) for vals in by_bucket_room[b].values()]
            if metric == 'voltage':
                agg = sum(room_avgs) / len(room_avgs)
            else:
                agg = sum(room_avgs)
            result.append({'time': b.isoformat(), 'value': round(agg, 4)})
        return result

    def history(self, metric: str, range_name: str, room_id: str | None = None) -> list[dict[str, Any]]:
        rows = self._query_telemetry(range_name, room_id)
        return self._series_from_rows(rows, metric, range_name)

    def analytics(self, range_name: str, room_id: str | None = None) -> dict[str, Any]:
        rows = self._query_telemetry(range_name, room_id)
        rooms = self.list_rooms()
        loads = self.list_loads()

        power_series = self._series_from_rows(rows, 'power', range_name)
        energy_series = self._series_from_rows(rows, 'energy', range_name)

        if not rows:
            return {
                'range': range_name,
                'room_id': room_id,
                'has_data': False,
                'sample_count': 0,
                'peak_demand_w': None,
                'average_demand_w': None,
                'total_energy_kwh': None,
                'energy_saved_kwh': None,
                'baseline_available': False,
                'power_series': [],
                'energy_series': [],
                'rooms': [],
                'loads': [],
            }

        power_values = [p['value'] for p in power_series] if power_series else [float(r['power_w']) for r in rows]
        peak_demand = max(power_values) if power_values else 0.0
        avg_demand = (sum(power_values) / len(power_values)) if power_values else 0.0

        # Real energy per room from recorded telemetry.
        room_energy: dict[str, float] = defaultdict(float)
        room_power_samples: dict[str, list[float]] = defaultdict(list)
        deltas = self._compute_energy_deltas(rows)
        for _, rid, delta in deltas:
            room_energy[rid] += delta
        for r in rows:
            room_power_samples[r['room_id']].append(float(r['power_w']))

        total_energy = sum(room_energy.values())
        if total_energy == 0.0:
            # If only one reading per room was recorded, use latest reported energy reading.
            latest_energy_by_room: dict[str, float] = {}
            for r in rows:
                latest_energy_by_room[r['room_id']] = float(r['energy_kwh'])
            total_energy = sum(latest_energy_by_room.values())
            for rid, val in latest_energy_by_room.items():
                if room_energy[rid] == 0.0 and val > 0:
                    room_energy[rid] = val

        # Energy saved is ONLY reported when real optimization events exist in this range.
        lookback, _ = _range_window(range_name)
        cutoff = (datetime.now(timezone.utc) - lookback).timestamp()
        with self._lock:
            opt_rows = self._conn.execute(
                """
                SELECT demand_before_w, demand_after_w, duration_hours
                FROM optimization_events
                WHERE timestamp_epoch >= ?
                """,
                (cutoff,),
            ).fetchall()
        if opt_rows:
            baseline_available = True
            energy_saved = sum(
                max(0.0, (float(r['demand_before_w']) - float(r['demand_after_w'])) / 1000.0 * float(r['duration_hours']))
                for r in opt_rows
            )
        else:
            baseline_available = False
            energy_saved = None

        room_breakdown = []
        for rm in rooms:
            rid = rm['id']
            if room_id and rid != room_id:
                continue
            if rid not in room_power_samples and rid not in room_energy:
                continue
            samples = room_power_samples.get(rid, [])
            avg_p = (sum(samples) / len(samples)) if samples else 0.0
            latest_p = samples[-1] if samples else 0.0
            room_breakdown.append(
                {
                    'id': rid,
                    'name': rm['name'],
                    'energy_kwh': round(room_energy.get(rid, 0.0), 6),
                    'power_w': round(latest_p, 2),
                    'avg_power_w': round(avg_p, 2),
                    'connected': rm['connected'],
                }
            )

        # Load breakdown uses real telemetry where load_id is recorded,
        # otherwise real room reading (honestly tagged shared_circuit when multiple loads share a room).
        load_energy: dict[str, float] = defaultdict(float)
        load_power: dict[str, float] = {}
        last_load_energy: dict[str, float] = {}
        for r in rows:
            lid = r['load_id']
            if not lid:
                continue
            e = float(r['energy_kwh'])
            if lid in last_load_energy and e >= last_load_energy[lid]:
                load_energy[lid] += e - last_load_energy[lid]
            last_load_energy[lid] = e
            load_power[lid] = float(r['power_w'])

        load_breakdown = []
        for ld in loads:
            if room_id and ld['room_id'] != room_id:
                continue
            lid = ld['id']
            rid = ld['room_id']
            if lid in load_power:
                p_w = load_power[lid]
                e_kwh = load_energy.get(lid, last_load_energy.get(lid, 0.0))
            elif rid in room_power_samples:
                p_w = room_power_samples[rid][-1]
                e_kwh = room_energy.get(rid, 0.0)
            else:
                continue
            load_breakdown.append(
                {
                    'id': lid,
                    'room_id': rid,
                    'name': ld['name'],
                    'category': ld['category'],
                    'state': ld['state'],
                    'shared_circuit': ld['shared_circuit'],
                    'power_w': round(p_w, 2),
                    'energy_kwh': round(e_kwh, 6),
                }
            )

        return {
            'range': range_name,
            'room_id': room_id,
            'has_data': True,
            'sample_count': len(rows),
            'peak_demand_w': round(peak_demand, 2),
            'average_demand_w': round(avg_demand, 2),
            'total_energy_kwh': round(total_energy, 6),
            'energy_saved_kwh': round(energy_saved, 6) if energy_saved is not None else None,
            'baseline_available': baseline_available,
            'power_series': power_series,
            'energy_series': energy_series,
            'rooms': room_breakdown,
            'loads': load_breakdown,
        }

    def list_alerts(self) -> list[dict[str, Any]]:
        with self._lock:
            rows = self._conn.execute(
                'SELECT * FROM alerts ORDER BY timestamp DESC LIMIT 100'
            ).fetchall()
            return [
                {
                    'id': r['id'],
                    'title': r['title'],
                    'description': r['description'],
                    'severity': r['severity'],
                    'room_id': r['room_id'],
                    'load_id': r['load_id'],
                    'read': bool(r['read']),
                    'timestamp': r['timestamp'],
                }
                for r in rows
            ]

    def mark_alert_read(self, alert_id: str) -> bool:
        with self._lock:
            cur = self._conn.execute(
                'UPDATE alerts SET read = 1 WHERE id = ?',
                (alert_id,),
            )
            self._conn.commit()
            return cur.rowcount > 0

    def mark_all_alerts_read(self) -> None:
        with self._lock:
            self._conn.execute('UPDATE alerts SET read = 1')
            self._conn.commit()

    def list_optimization_events(self) -> list[dict[str, Any]]:
        with self._lock:
            rows = self._conn.execute(
                'SELECT * FROM optimization_events ORDER BY timestamp_epoch DESC LIMIT 100'
            ).fetchall()
            return [dict(r) for r in rows]

    def list_audit(self, limit: int = 100) -> list[dict[str, Any]]:
        with self._lock:
            rows = self._conn.execute(
                'SELECT command_id, load_id, state, result, timestamp FROM audit ORDER BY timestamp DESC LIMIT ?',
                (limit,),
            ).fetchall()
            return [dict(r) for r in reversed(rows)]

    def close(self) -> None:
        with self._lock:
            self._conn.close()
