"""The Gospel Coalition's Concise Theology essays (thegospelcoalition.org/essays) as one book in
books.sqlite3: the essays under the thirteen headings the essays' index groups them in (The Bible,
The Christian Life, … Biblical Theology), each essay a section opening with its byline ("An Essay
By Kevin DeYoung"), its definition and summary, its text and its further reading.

Each essay page says: "This essay is freely available under Creative Commons License with
Attribution-ShareAlike … This work is licensed under CC BY-SA 4.0", and that line is kept at each
essay's end. Only the pages that say so are read: TGC's Biblical Studies essays (Pentateuch, Minor
Prophets…) carry no such line, only the site's "All Rights Reserved", and are left out. A
footnote's mark is written "[1]"; the page's pictures and buttons aren't kept. Changes (for
CC BY-SA's "indication of changes"): the essays gathered into one book, their pages' layout dropped.

Downloaded into `TGC/essays/` of the downloads folder: the index (`index.html`) and a page an essay
(`pages/<slug>.html`).
"""
import html
import re
from pathlib import Path

INDEX = 'TGC/essays/index.html'
PAGES = 'TGC/essays/pages'
SITE = 'https://www.thegospelcoalition.org/essay/'
OTHER = 'More essays'
# The essays that carry the CC BY-SA 4.0 line (2026-11-21: 256 of the 275 the index and the site's map list;
# two more answer with the home page).
ESSAYS = [
    'a-biblical-theology-of-creation', 'adoption', 'analytic-theology', 'anglican-theology',
    'answering-quests-historical-jesus', 'apostasy-can-christian-become-apostate', 'applying-scripture',
    'approaching-biblical-problems', 'ascension-of-christ', 'assurance', 'authority-inerrancy-scripture',
    'baptism-indwelling-spirit', 'baptist-theology', 'barthian-theology', 'battle-will-part-1-pelagius-augustine',
    'battle-will-part-2-luther-erasmus', 'battle-will-part-3-arminianism-synod-dort',
    'battle-will-part-4-john-wesley-jonathan-edwards', 'between-the-testaments',
    'biblical-authority-and-the-christian-tradition', 'biblical-evangelism', 'biblical-theology', 'biblical-view-marriage',
    'bodily-resurrection-jesus', 'christ-in-the-old-testament', 'christ-mediator-offices', 'christian-ethics',
    'christological-controversies-in-the-early-church', 'christs-descent-dead', 'christus-victor', 'church-discipline',
    'confession-of-sin', 'contemporary-challenges-eternal-punishment', 'contemporary-challenges-to-inerrancy',
    'conversion', 'covenant-theology', 'created-body-soul', 'cultivating-practical-godliness', 'deacons',
    'death-and-the-afterlife', 'degrees-of-sin', 'degrees-punishment-hell', 'demon-possession', 'dispensational-theology',
    'divine-incomprehensibility-and-the-knowledge-of-god', 'divine-revelation-god-making-known', 'divine-simplicity',
    'divine-sovereignty-human-freedom', 'divine-transcendence-immanence', 'doctrine-of-reprobation',
    'doctrine-saving-faith', 'effectual-calling', 'election-and-foreknowledge', 'election', 'enjoying-god',
    'eternality-aseity-god', 'evangelical-interpretations-genesis-1-2', 'evangelical-theology', 'faith-and-work',
    'faith-and-works', 'faithfulness-of-god', 'feminist-theology', 'for-whom-did-christ-die', 'free-offer-gospel',
    'gender-and-sexuality', 'gift-holy-spirit', 'glorification-eternal-state-redeemed', 'god-as-father', 'god-the-creator',
    'god-the-perfect-being', 'goodness-god-common-grace', 'harmony-of-the-gospels', 'hell-as-endless-punishment',
    'historical-adam-and-eve', 'historical-theology', 'history-theories-atonement', 'humanity-male-female',
    'immutability-impassibility-god', 'inclusivism-v-exclusivism-is-jesus-the-only-way', 'intercessory-work-christ',
    'interpreting-scripture-a-general-introduction', 'introduction-old-testament', 'introduction-to-the-gospels-and-acts',
    'introduction-to-the-new-testament', 'introduction-to-the-parables', 'jesus-as-messiah', 'jesus-as-the-son-of-god',
    'jesus-christ-last-adam', 'jesus-christ-son-man', 'jesus-resurrection-our-justification', 'jesuss-view-old-testament',
    'justification-and-the-protestant-reformation', 'justification-new-perspective-paul', 'kingdom-and-cross',
    'lapsarian-views', 'liberal-theology-assessment', 'liberal-theology', 'liberation-theology', 'lutheran-theology',
    'man-as-the-image-of-god', 'medieval-theology', 'methodist-theology', 'miracles',
    'miraculous-gifts-question-cessationism', 'models-of-sanctification', 'must-jesus-lord',
    'mysticism-rationalism-and-divine-revelation', 'narrative-theology', 'nature-sources-theology', 'new-heaven-new-earth',
    'obedience-sinlessness-christ', 'omnipotence-omniscience-omnipresence-god', 'openness-theology-divine-omniscience',
    'origin-nature-church', 'original-sin', 'overcoming-temptation', 'patristic-theology', 'pauls-theology',
    'pentecostal-theology', 'personhood-and-the-challenge-of-naturalism', 'postmodern-theology', 'preaching',
    'predestination-divine-decree', 'presbyterian-theology', 'preservation-and-perseverance',
    'preterism-prophecy-fulfilled', 'process-theology', 'progressive-covenantalism-and-new-covenant-theology',
    'propitiation', 'providence', 'quests-historical-jesus', 'redemption', 'reformed-theology', 'regeneration',
    'reliability-new-testament', 'repentance', 'resurrection-christ-salvation', 'righteousness-god-justification',
    'roman-catholic-theology', 'salvation-an-overview', 'satan-and-demons', 'saving-grace', 'scholastic-theology',
    'scripture-as-a-divine-and-human-book', 'scripture-divine-revelation',
    'self-attestation-scripture-internal-witness-holy-spirit', 'serving-god', 'sin-as-guilt', 'sin-as-idolatry',
    'sin-unto-death', 'substitutionary-atonement', 'systematic-theology', 'the-apocrypha',
    'the-apostolic-foundation-of-the-church', 'the-attributes-of-god', 'the-baptism-of-jesus', 'the-bible-and-science',
    'the-bible-in-translation', 'the-biblical-canon', 'the-biblical-covenants', 'the-christian-and-repentance',
    'the-christian-life', 'the-church-gathered', 'the-church-universal-and-local', 'the-clarity-of-scripture',
    'the-creation-mandate', 'the-day-of-the-lord', 'the-death-of-christ', 'the-deity-of-christ',
    'the-doctrine-of-creation', 'the-doctrine-of-humanity', 'the-doctrine-of-imputation', 'the-doctrine-of-justification',
    'the-doctrine-of-prayer', 'the-doctrine-of-sanctification', 'the-doctrine-of-vocation', 'the-existence-of-god',
    'the-federal-vision', 'the-final-judgment', 'the-five-solas', 'the-forgiveness-of-sin',
    'the-freedom-and-bondage-of-the-will', 'the-future-of-ethnic-israel', 'the-gift-of-prophecy',
    'the-gifts-of-the-spirit', 'the-glory-of-god', 'the-gospel', 'the-holiness-of-god',
    'the-holy-spirit-agent-of-salvation', 'the-humanity-of-christ',
    'the-importance-of-theology-and-theological-understanding', 'the-incarnation-and-two-natures-of-christ',
    'the-jealousy-of-god', 'the-kingdom-of-god', 'the-law-of-god', 'the-life-of-christ', 'the-lords-supper',
    'the-love-of-god', 'the-membership-of-the-church', 'the-messianic-hope', 'the-miracles-of-christ',
    'the-mission-of-the-church', 'the-mortification-of-sin', 'the-names-and-titles-of-jesus', 'the-names-of-god',
    'the-nature-of-sin', 'the-necessity-of-scripture', 'the-ordinances-of-the-church', 'the-organization-of-the-church',
    'the-origin-of-sin', 'the-priesthood-of-all-believers', 'the-problem-of-evil', 'the-rapture-question',
    'the-relation-of-the-old-and-new-testaments', 'the-relationship-between-israel-and-the-church',
    'the-relationship-of-church-and-state', 'the-reliability-of-the-old-testament',
    'the-resurrection-of-christ-and-the-age-to-come', 'the-resurrection', 'the-return-of-christ',
    'the-righteousness-of-god', 'the-rise-of-biblical-criticism-in-the-enlightenment',
    'the-role-of-the-elder-bishop-pastor', 'the-roles-of-men-and-women', 'the-self-assessment-of-jesus',
    'the-sovereignty-of-god', 'the-spirit-world-angels', 'the-spirituality-of-god', 'the-story-and-message-of-the-bible',
    'the-sufficiency-of-scripture', 'the-teachings-of-jesus-2', 'the-theology-of-sacrifice',
    'the-theology-of-the-reformers', 'the-tribulation-and-the-antichrist', 'the-trinity', 'the-two-ages',
    'the-unity-of-the-church', 'the-unpardonable-sin', 'the-value-and-role-of-creeds-and-confessions', 'the-wisdom-of-god',
    'the-witness-of-the-holy-spirit-to-our-sonship', 'the-wrath-of-god', 'theological-interpretation-of-scripture',
    'theological-method', 'theophany', 'trinitarianism-in-the-early-church', 'trinity-christian-devotion', 'trusting-god',
    'truth-error-and-knowing', 'union-with-christ', 'universalism-will-everyone-finally-be-saved',
    'views-of-the-millennium', 'virgin-birth-jesus-christ', 'visible-things-their-origin-nature-and-purpose',
    'water-baptism', 'world-mission',
]
DOWNLOADS = {INDEX: 'https://www.thegospelcoalition.org/essays/', **{f'{PAGES}/{s}.html': f'{SITE}{s}/' for s in ESSAYS}}
PATHS = (INDEX,) + tuple(f'{PAGES}/{s}.html' for s in ESSAYS)


def groups(index):
    """[(heading, [slug])] from the essays' index, in its order."""
    text = Path(index).read_text(encoding='utf-8', errors='replace')
    out, current = [], None
    for m in re.finditer(r'<h4\b[^>]*>(.*?)</h4>|href="https://www\.thegospelcoalition\.org/essay/([^"/]+)/"', text, re.S):
        if m[1] is not None:
            current = (' '.join(html.unescape(re.sub(r'<[^>]+>', '', m[1])).split()), [])
            out.append(current)
        elif current and m[2] not in current[1]:
            current[1].append(m[2])
    return [g for g in out if g[1]]


def licensed(page):
    return 'CC BY-SA 4.0' in page


def essay(page):
    """(title, markup) of one essay page."""
    title = re.search(r'<h1 class="entry-title">(.*?)</h1>', page, re.S)
    title = ' '.join(html.unescape(re.sub(r'<[^>]+>', '', title[1])).split()) if title else ''
    authors = [' '.join(html.unescape(a).split()) for a in re.findall(r"class='fn'>([^<]*)</a>", page)]
    start = page.find('id="essay_content"')
    stop = page.find('class="essay_print"', start)
    body = page[page.find('>', start) + 1:stop if stop > 0 else len(page)] if start > 0 else ''
    body = re.sub(r'<!--.*?-->', '', body, flags=re.S)
    body = re.sub(r'<(script|style|figure|iframe|button|select)\b.*?</\1>', '', body, flags=re.S | re.I)
    body = re.sub(r'<img\b[^>]*>', '', body, flags=re.I)

    def mark(m):
        inner = html.unescape(re.sub(r'<[^>]+>', '', m[0])).strip().strip('.')
        return f'[{inner}]' if re.fullmatch(r'\d{1,3}', inner) else inner
    body = re.sub(r'<a\b[^>]*>\s*<sup\b[^>]*>.*?</sup>\s*</a>|<sup\b[^>]*>.*?</sup>', mark, body, flags=re.S | re.I)
    body = re.sub(r'<h[1-6]\b[^>]*>(.*?)</h[1-6]>', lambda m: f'<h4>{re.sub(r"<[^>]+>", "", m[1]).strip()}</h4>', body,
                  flags=re.S | re.I)
    # Only the reader's own tags: paragraphs, headings, lists, quotations, emphasis.
    body = re.sub(r'<(?!/?(?:p|h4|ul|ol|li|blockquote|i|em|b|strong|br)\b)[^>]+>', '', body, flags=re.I)
    body = re.sub(r'<(p|h4|ul|ol|li|blockquote)\b[^>]*>', r'<\1>', body, flags=re.I)
    by = f'<p><i>An Essay By {" and ".join(dict.fromkeys(a for a in authors if a))}</i></p>' if authors else ''
    return title, by + body.strip()


def read_essays(paths):
    """[(depth, title, markup)]: the index's headings, each with its essays; essays the index
    doesn't list (found by the site's map) under "More essays"."""
    paths = [Path(p) for p in paths]
    by_slug = {p.stem: p for p in paths if p.suffix == '.html' and p.parent.name == 'pages'}
    index = next((p for p in paths if p.name == 'index.html'), None)
    order = groups(index) if index else []
    listed = {s for _, slugs in order for s in slugs}
    order.append((OTHER, sorted(s for s in by_slug if s not in listed)))
    nodes = []
    for heading, slugs in order:
        found = []
        for slug in slugs:
            path = by_slug.get(slug)
            if not path:
                continue
            page = path.read_text(encoding='utf-8', errors='replace')
            if licensed(page):
                found.append(essay(page))
        if found:
            nodes.append((0, heading, ''))
            nodes += [(1, t, m) for t, m in found if t]
    return nodes
