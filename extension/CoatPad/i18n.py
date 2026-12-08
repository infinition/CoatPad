"""Externalized localization loader for CoatPad (EN / FR)."""

from __future__ import annotations

import json
import locale
import os
from pathlib import Path
from typing import Dict

SUPPORTED_LANGUAGES = ("en", "fr")
DEFAULT_LANGUAGE = "en"


class Translator:
    """Loads external JSON locale catalogs and formats localized strings."""

    def __init__(self, locales_dir: Path | None = None, language: str | None = None) -> None:
        if locales_dir is None:
            locales_dir = Path(__file__).resolve().parent / "locales"
        self.locales_dir = Path(locales_dir)
        self._catalogs: Dict[str, Dict[str, str]] = {}
        for lang in SUPPORTED_LANGUAGES:
            self._catalogs[lang] = self._load_catalog(lang)
        self.language = self._normalize_language(language or self.detect_system_language())

    def _load_catalog(self, lang: str) -> Dict[str, str]:
        path = self.locales_dir / f"{lang}.json"
        if not path.is_file():
            return {}
        with path.open("r", encoding="utf-8") as fh:
            data = json.load(fh)
        return {str(k): str(v) for k, v in data.items()}

    @staticmethod
    def _normalize_language(lang: str | None) -> str:
        if not lang:
            return DEFAULT_LANGUAGE
        lowered = lang.strip().lower()
        if lowered.startswith("fr"):
            return "fr"
        return "en"

    @staticmethod
    def detect_system_language() -> str:
        for env_key in ("LC_ALL", "LC_MESSAGES", "LANG"):
            val = os.environ.get(env_key, "")
            if val.lower().startswith("fr"):
                return "fr"
        try:
            sys_locale = locale.getlocale()[0] or ""
            if sys_locale.lower().startswith("fr"):
                return "fr"
        except Exception:
            pass
        return DEFAULT_LANGUAGE

    def set_language(self, lang: str) -> None:
        self.language = self._normalize_language(lang)

    def language_index(self) -> int:
        return 1 if self.language == "fr" else 0

    @staticmethod
    def language_from_index(index: int) -> str:
        return "fr" if index == 1 else "en"

    def catalog(self) -> Dict[str, str]:
        base = dict(self._catalogs.get(DEFAULT_LANGUAGE, {}))
        base.update(self._catalogs.get(self.language, {}))
        return base

    def catalog_json(self) -> str:
        return json.dumps(self.catalog(), ensure_ascii=False)

    def t(self, key: str, **kwargs: object) -> str:
        table = self._catalogs.get(self.language, {})
        text = table.get(key)
        if text is None:
            text = self._catalogs.get(DEFAULT_LANGUAGE, {}).get(key, key)
        if kwargs:
            try:
                return text.format(**kwargs)
            except Exception:
                return text
        return text
