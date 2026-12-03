#!/usr/bin/env python3
# Собирает apps.json — каталог для AltStore. Ссылка на него постоянная:
# https://github.com/skipterr/autonote-ios/releases/latest/download/apps.json
# Запуск: make_source.py <версия> <тег релиза> <путь к AutoNote.ipa> <что нового> <куда записать>
import datetime
import hashlib
import json
import os
import sys

REPO = "https://github.com/skipterr/autonote-ios"

version, tag, ipa, notes, out = sys.argv[1:6]

with open(ipa, "rb") as f:
    sha256 = hashlib.sha256(f.read()).hexdigest()

source = {
    "name": "AutoNote",
    "identifier": "com.autonote.source",
    "subtitle": "Your car — your price",
    "description": "Учёт расходов на машину.",
    "website": REPO,
    "apps": [{
        "name": "AutoNote",
        "bundleIdentifier": "com.autonote.app",
        "developerName": "AutoNote",
        "subtitle": "Учёт расходов на машину",
        "localizedDescription": "Фоткай чеки или говори голосом — приложение само запишет расходы и посчитает, "
                                "сколько стоит каждый километр. Напоминания про ТО, TÜV и страховку, постоянные платежи. "
                                "Для чеков и голоса нужен свой бесплатный ключ Gemini.",
        "iconURL": f"{REPO}/releases/latest/download/icon.png",
        "tintColor": "#118C80",
        "versions": [{
            "version": version,
            "date": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%S+00:00"),
            "localizedDescription": notes,
            "downloadURL": f"{REPO}/releases/download/{tag}/AutoNote.ipa",
            "size": os.path.getsize(ipa),
            "sha256": sha256,
            "minOSVersion": "17.0",
        }],
        "appPermissions": {
            "entitlements": [],
            # те же разрешения, что в Info.plist — иначе AltStore предупреждает при установке
            "privacy": [
                {"name": "Camera", "usageDescription": "Чтобы сфотографировать чек и записать расход."},
                {"name": "Microphone", "usageDescription": "Чтобы записать расход голосом."},
                {"name": "SpeechRecognition", "usageDescription": "Чтобы превратить твой голос в запись расхода."},
                {"name": "PhotoLibrary", "usageDescription": "Чтобы выбрать фото чека из галереи."},
            ],
        },
    }],
    "news": [],
}

with open(out, "w", encoding="utf-8") as f:
    json.dump(source, f, ensure_ascii=False, indent=2)
