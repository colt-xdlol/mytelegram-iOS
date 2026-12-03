from pathlib import Path
import re
root=Path(__file__).resolve().parents[1]
schema=(root/'submodules/TelegramApi/swift_scheme.tl').read_text()
for signature in ['feed.feedMessages#dcf754b9','feed.getForYou#33b8e5eb','feed.getFeed#7e76d7d3','channels.editChannelNews#d704f985','in_news:flags2.21?true']:
    assert schema.count(signature)==1, signature
assert not any(line.lstrip().startswith("//") for line in schema.splitlines()), "SwiftTL schema parser does not accept comments"
core=(root/'submodules/TelegramCore/BUILD').read_text()
assert core.count('"-DTELEGRAM_NEWS_FEED_API"')==2
package=(root/'submodules/TelegramCore/Package.swift').read_text()
assert package.count('.define("TELEGRAM_NEWS_FEED_API")')==2
assert 'AstraGram' in (root/'Telegram/Telegram-iOS/en.lproj/Localizable.strings').read_text()
print('News API, module flags and AstraGram branding checks passed')
