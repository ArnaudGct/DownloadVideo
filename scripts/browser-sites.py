"""Rebuild the browser host list offline with Homebrew yt-dlp's own Python."""
from pathlib import Path
from urllib.parse import urlsplit
import json
import re
from yt_dlp.extractor import gen_extractor_classes
from yt_dlp.version import __version__

root = Path(__file__).resolve().parents[1]
manifest_file = root / 'Extension/manifest.json'
manifest = json.loads(manifest_file.read_text())
entries = []
hosts = set()
for ie in gen_extractor_classes():
    domains = set()
    if ie.working() and not ie.IE_NAME.startswith('generic'):
        for example in ie.get_testcases(include_onlymatching=True):
            url = example.get('url', '')
            if not url.startswith(('https://', 'http://')) or not ie.suitable(url):
                continue
            # yt-dlp picks a random Nitter example on import. Keep the approved
            # extension host stable while this extractor still recognizes it.
            if ie.IE_NAME == 'Nitter':
                url = urlsplit(url)._replace(netloc='nitter.privacy.com.de').geturl()
                if not ie.suitable(url):
                    continue
            host = urlsplit(url).hostname
            if not host or not re.fullmatch(r'(?:[a-z0-9-]+\.)+[a-z]{2,63}', host):
                continue
            if host.endswith(('.local', '.onion', '.invalid', '.example', '.test')) or host in {
                'example.com', 'example.org', 'example.net', 'localhost'}:
                continue
            domains.add(host)
            # Include a bare/www variant only when the same extractor recognizes it.
            alias = host[4:] if host.startswith('www.') else 'www.' + host
            if (host.startswith('www.') or host.count('.') == 1) and ie.suitable(url.replace(host, alias, 1)):
                domains.add(alias)
    hosts.update(domains)
    entries.append((ie.IE_NAME, 'En panne' if not ie.working() else 'Disponible', ', '.join(sorted(domains)) or '—'))
hosts.update(['www.youtube.com', 'm.youtube.com', 'www.youtube-nocookie.com', 'youtube.com',
              'm.tiktok.com', 'www.dailymotion.com', 'geo.dailymotion.com', 'player.vimeo.com'])
icons = {str(size): f'icon{size}.png' for size in (16, 32, 64, 128)}
manifest.update(name='DownloadVideo', version='1.1.1', icons=icons,
                description='Ajoute les liens et vidéos à la file de DownloadVideo sur ce Mac.',
                permissions=['nativeMessaging', 'contextMenus', 'activeTab'],
                action={'default_icon': icons, 'default_title': 'Télécharger la vidéo avec DownloadVideo'})
manifest['content_scripts'] = [
    {'matches': ['https://www.youtube.com/*'], 'js': ['icon.js', 'youtube.js']},
    {'matches': ['*://' + h + '/*' for h in sorted(hosts)], 'js': ['icon.js', 'player.js'], 'all_frames': True}]
manifest_file.write_text(json.dumps(manifest, indent=2, ensure_ascii=False) + '\n')
report = root / 'Sites-yt-dlp.txt'
report.write_text(f'yt-dlp {__version__} — {len(entries)} extracteurs, dont {sum(e[1]=="En panne" for e in entries)} signalés en panne.\n'
    f'{len(hosts)} hôtes ciblés par le bouton. Les hôtes viennent des exemples d’URL reconnus localement.\n'
    'Disponible signifie que l’extracteur est présent et non signalé en panne. Le résultat dépend de la vidéo.\n'
    'Une ligne sans domaine peut fonctionner via le clic droit. Les extracteurs génériques peuvent reconnaître d’autres sites.\n\n'
    'Extracteur\tÉtat\tHôtes repérés\n' + ''.join('\t'.join(e) + '\n' for e in sorted(entries,key=lambda r:r[0].lower())))
print(report.read_text().splitlines()[:2])
