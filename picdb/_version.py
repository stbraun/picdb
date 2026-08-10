import configparser
from pathlib import Path


def _read_version():
    """Read the current version from the bumpversion configuration."""
    config_path = Path(__file__).resolve().parents[1] / '.bumpversion.cfg'
    if config_path.exists():
        config = configparser.ConfigParser()
        config.read(config_path)
        version = config.get('bumpversion', 'current_version', fallback=None)
        if version:
            return version
    return '0.0.0'


__version__ = _read_version()
