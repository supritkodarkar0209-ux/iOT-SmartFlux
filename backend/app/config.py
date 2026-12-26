import os
from pathlib import Path


class Config:
    HIGH_DEMAND_W = float(os.getenv('SMARTFLUX_HIGH_DEMAND_W', '1800'))
    OVERLOAD_W = float(os.getenv('SMARTFLUX_OVERLOAD_W', '2400'))
    RATE_LIMIT = int(os.getenv('SMARTFLUX_RATE_LIMIT', '120'))
    RATE_WINDOW_SECONDS = int(os.getenv('SMARTFLUX_RATE_WINDOW_SECONDS', '60'))
    REQUIRE_DEVICE_ID = os.getenv('SMARTFLUX_REQUIRE_DEVICE_ID', 'false').lower() == 'true'
    ALLOWED_DEVICES = {
        x.strip()
        for x in os.getenv('SMARTFLUX_ALLOWED_DEVICES', 'demo-device,esp32').split(',')
        if x.strip()
    }
    DB_PATH = os.getenv(
        'SMARTFLUX_DB_PATH',
        str(Path(__file__).resolve().parents[1] / 'smartflux.db'),
    )
    CORS_ORIGINS = os.getenv('SMARTFLUX_CORS_ORIGINS', '*')
    ESP32_URL = os.getenv('SMARTFLUX_ESP32_URL', 'http://192.168.238.144').strip()
    ESP32_POLL_SECONDS = float(os.getenv('SMARTFLUX_ESP32_POLL_SECONDS', '5'))
    ALLOWED_CATEGORIES = {
        'essential',
        'nonEssential',
        'lighting',
        'motor',
        'fan',
        'appliance',
        'hvac',
        'other',
    }
