"""Derive exact UI anchors inside disposable runner, never commit private localized tables."""
from pathlib import Path
import json
import sys

source, version, output=Path(sys.argv[1]),sys.argv[2],Path(sys.argv[3])
LOCALES = {'en-us': ('en', 'en-US'), 'ar-sa': ('ar', 'ar-SA'), 'zh-hans-cn': ('zh-Hans', 'zh-CN'), 'zh-hant-tw': ('zh-Hant', 'zh-TW'), 'nl-nl': ('nl', 'nl-NL'), 'fr-fr': ('fr', 'fr-FR'), 'de-de': ('de', 'de-DE'), 'he-il': ('he', 'he-IL'), 'hi-in': ('hi', 'hi-IN'), 'id-id': ('id', 'id-ID'), 'it-it': ('it', 'it-IT'), 'ja-jp': ('ja', 'ja-JP'), 'ko-kr': ('ko', 'ko-KR'), 'pl-pl': ('pl', 'pl-PL'), 'pt-br': ('pt-BR', 'pt-BR'), 'es-mx': ('es-MX', 'es-MX'), 'es-es': ('es', 'es-ES'), 'sv-se': ('sv', 'sv-SE'), 'th-th': ('th', 'th-TH'), 'tr-tr': ('tr', 'tr-TR'), 'vi-vn': ('vi', 'vi-VN'), 'cs-cz': ('cs', 'cs-CZ'), 'el-gr': ('el', 'el-GR'), 'ru-ru': ('ru', 'ru-RU'), 'uk-ua': ('uk', 'uk-UA')}
KEYS = ['Today', 'Progress', 'Money Saved', 'Cravings', 'Start 3-minute timer', 'This usually passes in a few minutes.', 'Settings', 'Your baseline', 'Nicotine pouches', 'Please leave a Microsoft Store Review', 'Unlock', 'I’m feeling a craving', 'Won back', 'What your habit costs', 'The craving passed']
results = {}
for tag,(app,java) in LOCALES.items():
    path = source/'android/format/src/main/resources/i18n'/f'{app}.txt'
    table = dict(line.split('\t',1) for line in path.read_text(encoding='utf-8').splitlines() if '\t' in line)
    labels = {}
    for key in KEYS:
        value = table.get(key, key if app == 'en' else None)
        if not value or (app != 'en' and value == key):
            raise ValueError(f'Missing explicit exact anchor in {tag}')
        labels[key] = value
    results[tag] = {'app':app,'java':java,'labels':labels}
assert len(results)==25
output.write_text(json.dumps({'source':version,'locales':results},ensure_ascii=False,indent=2),encoding='utf-8')
