"""Third Millennium Ministries' (Thirdmill's) seminary courses as books in books.sqlite3: a book a
course, each lesson's manuscript and its faculty forum a section, the lesson's outline (its
contents' headings) the sections within it, a forum's questions likewise.

Thirdmill's permission (thirdmill.org/promote/networking.asp): "All Thirdmill curriculum is
available for free download … You may freely download all of our lessons and make copies to share
with others"; each manuscript: "No part of this publication may be reproduced in any form or by
any means for profit". The English manuscripts (PDF) are listed in the site's Index of Downloadable
Files (thirdmill.org/seminary/download.asp) and downloaded into `Thirdmill/manuscripts/`, the
newest version of each.

Read with poppler's `pdftotext`: the front matter (the cover, the copyright and About Thirdmill
pages, the contents: pages numbered in roman numerals) left out but for the lesson's own title, its
running heads and footers dropped, lines joined into paragraphs (a paragraph ends on a short line
closing a sentence, or before a speaker's name in a forum: "Dr. Pratt:").
"""
import re
import shutil
import subprocess
from pathlib import Path

SITE = 'https://thirdmill.org/seminary/manuscripts/'
FOLDER = 'Thirdmill/manuscripts'
LICENCE = ('© {years} Third Millennium Ministries (thirdmill.org): “All Thirdmill curriculum is available for free download … '
           'You may freely download all of our lessons and make copies to share with others”; “No part of this publication '
           'may be reproduced in any form or by any means for profit.” Its English lesson manuscripts, unchanged')
FOOTER = re.compile(r'^-?[ivxlc\d]+-?\s*For videos, (?:lesson|study) guides and other resources,?(?: visit .*)?$', re.I)
FOOTER_END = re.compile(r'^(?:For videos, (?:lesson|study) guides and other resources,? )?visit Thirdmill at thirdmill\.org\.?$', re.I)
DOTS = re.compile(r'\s*\.{3,}\s*\d+\s*$|\s+\d+\s*$')
SPEAKER = re.compile(r"^(?:Dr\.|Rev\.|Prof\.|Mr\.|Mrs\.|Ms\.|Student|Question|Host|Narrator)[\w.,' -]{0,40}:\s")
CAPITALS = re.compile(r"(?=.*[A-Z]{3})[A-Z0-9 ,:;&'’\-–—?!()]{3,80}")
ENDS = re.compile(r'[.?!:”"’)\]]$')
# The courses with English manuscripts in the index (2026-11-21), each lesson's manuscript and its forum in
# order: (course, title, years of its manuscripts, books.py group, files). The Pentateuch's lessons 2–8 aren't
# in the index; He Gave Us Scripture's forum 3 answered 403.
COURSES = [
    ('BuildingBiblicalTheology', 'Building Biblical Theology', '2009', 'Theology',
     ('BuildingBiblicalTheology.Lesson1.Manuscript.English_v1.0.pdf',
      'BuildingBiblicalTheology.Forum1.Manuscript.English_v1.0.pdf',
      'BuildingBiblicalTheology.Lesson2.Manuscript.English_v1.0.pdf',
      'BuildingBiblicalTheology.Forum2.Manuscript.English_v1.0.pdf',
      'BuildingBiblicalTheology.Lesson3.Manuscript.English_v1.0.pdf',
      'BuildingBiblicalTheology.Forum3.Manuscript.English_v1.0.pdf',
      'BuildingBiblicalTheology.Lesson4.Manuscript.English_v1.0.pdf',
      'BuildingBiblicalTheology.Forum4.Manuscript.English_v1.0.pdf')),
    ('BuildingSystematicTheology', 'Building Systematic Theology', '2007–2009', 'Theology',
     ('BuildingSystematicTheology.Lesson1.Manuscript.English_v1.0.pdf',
      'BuildingSystematicTheology.Forum1.Manuscript.English_v1.0.pdf',
      'BuildingSystematicTheology.Lesson2.Manuscript.English_v1.0.pdf',
      'BuildingSystematicTheology.Forum2.Manuscript.English_v1.0.pdf',
      'BuildingSystematicTheology.Lesson3.Manuscript.English_v1.0.pdf',
      'BuildingSystematicTheology.Forum3.Manuscript.English_v1.0.pdf',
      'BuildingSystematicTheology.Lesson4.Manuscript.English_v1.0.pdf',
      'BuildingSystematicTheology.Forum4.Manuscript.English_v1.0.pdf')),
    ('BuildingYourTheology', 'Building Your Theology', '2004–2012', 'Theology',
     ('BuildingYourTheology.Lesson1.Manuscript.English.pdf',
      'BuildingYourTheology.Forum1.Manuscript.English.pdf',
      'BuildingYourTheology.Lesson2.Manuscript.English.pdf',
      'BuildingYourTheology.Forum2.Manuscript.English.pdf',
      'BuildingYourTheology.Lesson3.Manuscript.English.pdf',
      'BuildingYourTheology.Forum3.Manuscript.English.pdf',
      'BuildingYourTheology.Lesson4.Manuscript.English.pdf',
      'BuildingYourTheology.Forum4.Manuscript.English.pdf')),
    ('ChurchHistorySEBTS', 'Church History: Faculty Forums', '2014', 'History and the fathers',
     ('ChurchHistorySEBTS.Forum1.Manuscript.English_v1.0.pdf',
      'ChurchHistorySEBTS.Forum2.Manuscript.English_v1.0.pdf',
      'ChurchHistorySEBTS.Forum3.Manuscript.English_v1.0.pdf',
      'ChurchHistorySEBTS.Forum4.Manuscript.English_v1.0.pdf',
      'ChurchHistorySEBTS.Forum5.Manuscript.English_v1.0.pdf',
      'ChurchHistorySEBTS.Forum6.Manuscript.English_v1.0.pdf',
      'ChurchHistorySEBTS.Forum7.Manuscript.English_v1.0.pdf')),
    ('FatherAbraham', 'Father Abraham', '2007', 'Theology',
     ('FatherAbraham.Lesson1.Manuscript.English_v1.0.pdf',
      'FatherAbraham.Lesson2.Manuscript.English_v1.0.pdf',
      'FatherAbraham.Lesson3.Manuscript.English_v1.0.pdf')),
    ('HeGaveUsProphets', 'He Gave Us Prophets', '2018', 'Theology',
     ('HeGaveUsProphets.Lesson1.Manuscript.English_v1.0.pdf',
      'HeGaveUsProphets.Forum1.Manuscript.English_v1.0.pdf',
      'HeGaveUsProphets.Lesson2.Manuscript.English_v1.0.pdf',
      'HeGaveUsProphets.Forum2.Manuscript.English_v1.0.pdf',
      'HeGaveUsProphets.Lesson3.Manuscript.English_v1.0.pdf',
      'HeGaveUsProphets.Forum3.Manuscript.English_v1.0.pdf',
      'HeGaveUsProphets.Lesson4.Manuscript.English_v1.0.pdf',
      'HeGaveUsProphets.Forum4.Manuscript.English_v1.0.pdf',
      'HeGaveUsProphets.Lesson5.Manuscript.English_v1.0.pdf',
      'HeGaveUsProphets.Forum5.Manuscript.English_v1.0.pdf',
      'HeGaveUsProphets.Lesson6.Manuscript.English_v1.0.pdf',
      'HeGaveUsProphets.Forum6.Manuscript.English_v1.0.pdf',
      'HeGaveUsProphets.Lesson7.Manuscript.English_v1.0.pdf',
      'HeGaveUsProphets.Forum7.Manuscript.English_v1.0.pdf',
      'HeGaveUsProphets.Lesson8.Manuscript.English_v1.0.pdf',
      'HeGaveUsProphets.Forum8.Manuscript.English_v1.0.pdf')),
    ('HeGaveUsScriptureFoundationsOfInterpretation', 'He Gave Us Scripture: Foundations of Interpretation', '2012–2013', 'Theology',
     ('HeGaveUsScriptureFoundationsOfInterpretation.Lesson1.Manuscript.English_v2.0.pdf',
      'HeGaveUsScriptureFoundationsOfInterpretation.Forum1.Manuscript.English_v1.0.pdf',
      'HeGaveUsScriptureFoundationsOfInterpretation.Lesson2.Manuscript.English_v2.0.pdf',
      'HeGaveUsScriptureFoundationsOfInterpretation.Forum2.Manuscript.English_v1.0.pdf',
      'HeGaveUsScriptureFoundationsOfInterpretation.Lesson3.Manuscript.English_v2.0.pdf',
      'HeGaveUsScriptureFoundationsOfInterpretation.Lesson4.Manuscript.English_v2.0.pdf',
      'HeGaveUsScriptureFoundationsOfInterpretation.Forum4.Manuscript.English_v1.0.pdf',
      'HeGaveUsScriptureFoundationsOfInterpretation.Lesson5.Manuscript.English_v2.0.pdf',
      'HeGaveUsScriptureFoundationsOfInterpretation.Forum5.Manuscript.English_v1.0.pdf',
      'HeGaveUsScriptureFoundationsOfInterpretation.Lesson6.Manuscript.English_v2.0.pdf',
      'HeGaveUsScriptureFoundationsOfInterpretation.Forum6.Manuscript.English_v1.0.pdf',
      'HeGaveUsScriptureFoundationsOfInterpretation.Lesson7.Manuscript.English_v2.0.pdf',
      'HeGaveUsScriptureFoundationsOfInterpretation.Forum7.Manuscript.English_v1.0.pdf',
      'HeGaveUsScriptureFoundationsOfInterpretation.Lesson8.Manuscript.English_v2.0.pdf',
      'HeGaveUsScriptureFoundationsOfInterpretation.Forum8.Manuscript.English_v1.0.pdf',
      'HeGaveUsScriptureFoundationsOfInterpretation.Lesson9.Manuscript.English_v2.0.pdf',
      'HeGaveUsScriptureFoundationsOfInterpretation.Forum9.Manuscript.English_v1.0.pdf',
      'HeGaveUsScriptureFoundationsOfInterpretation.Lesson10.Manuscript.English_v2.0.pdf',
      'HeGaveUsScriptureFoundationsOfInterpretation.Forum10.Manuscript.English_v1.0.pdf',
      'HeGaveUsScriptureFoundationsOfInterpretation.Lesson11.Manuscript.English_v2.0.pdf',
      'HeGaveUsScriptureFoundationsOfInterpretation.Forum11.Manuscript.English_v1.0.pdf')),
    ('KingdomAndCovenantInTheNewTestament', 'Kingdom & Covenant in the New Testament', '2014', 'Theology',
     ('KingdomAndCovenantInTheNewTestament.Lesson1.Manuscript.English_v1.0.pdf',
      'KingdomAndCovenantInTheNewTestament.Forum1.Manuscript.English_v1.0.pdf',
      'KingdomAndCovenantInTheNewTestament.Lesson2.Manuscript.English_v1.0.pdf',
      'KingdomAndCovenantInTheNewTestament.Forum2.Manuscript.English_v1.0.pdf',
      'KingdomAndCovenantInTheNewTestament.Lesson3.Manuscript.English_v1.0.pdf',
      'KingdomAndCovenantInTheNewTestament.Forum3.Manuscript.English_v1.0.pdf')),
    ('KingdomCovenantsAndCanonOfTheOldTestament', 'Kingdom, Covenants & Canon of the Old Testament', '', 'Theology',
     ('KingdomCovenantsAndCanonOfTheOldTestament.Lesson1.Manuscript.English_v2.0.pdf',
      'KingdomCovenantsAndCanonOfTheOldTestament.Lesson2.Manuscript.English_v2.0.pdf',
      'KingdomCovenantsAndCanonOfTheOldTestament.Lesson3.Manuscript.English_v2.0.pdf',
      'KingdomCovenantsAndCanonOfTheOldTestament.Lesson4.Manuscript.English_v2.0.pdf')),
    ('MakingBiblicalDecisions', 'Making Biblical Decisions', '', 'Theology',
     ('MakingBiblicalDecisions.Lesson1.Manuscript.English_v2.0.pdf',
      'MakingBiblicalDecisions.Lesson2.Manuscript.English.pdf',
      'MakingBiblicalDecisions.Lesson3.Manuscript.English.pdf',
      'MakingBiblicalDecisions.Lesson4.Manuscript.English.pdf',
      'MakingBiblicalDecisions.Lesson5.Manuscript.English.pdf',
      'MakingBiblicalDecisions.Lesson6.Manuscript.English.pdf',
      'MakingBiblicalDecisions.Lesson7.Manuscript.English.pdf',
      'MakingBiblicalDecisions.Lesson8.Manuscript.English.pdf',
      'MakingBiblicalDecisions.Lesson9.Manuscript.English.pdf',
      'MakingBiblicalDecisions.Lesson10.Manuscript.English.pdf')),
    ('PaulsPrisonEpistles', 'Paul’s Prison Epistles', '2006', 'Theology',
     ('PaulsPrisonEpistles.Lesson1.Manuscript.English_v2.0.pdf',
      'PaulsPrisonEpistles.Forum1.Manuscript.English_v1.0.pdf',
      'PaulsPrisonEpistles.Lesson2.Manuscript.English_v2.0.pdf',
      'PaulsPrisonEpistles.Forum2.Manuscript.English_v1.0.pdf',
      'PaulsPrisonEpistles.Lesson3.Manuscript.English_v2.0.pdf',
      'PaulsPrisonEpistles.Forum3.Manuscript.English_v1.0.pdf',
      'PaulsPrisonEpistles.Lesson4.Manuscript.English_v2.0.pdf',
      'PaulsPrisonEpistles.Forum4.Manuscript.English_v1.0.pdf',
      'PaulsPrisonEpistles.Lesson5.Manuscript.English_v2.0.pdf',
      'PaulsPrisonEpistles.Forum5.Manuscript.English_v1.0.pdf')),
    ('TheApostlesCreed', 'The Apostles’ Creed', '2010', 'Theology',
     ('TheApostlesCreed.Lesson1.Manuscript.English_v1.0.pdf',
      'TheApostlesCreed.Forum1.Manuscript.English_v1.0.pdf',
      'TheApostlesCreed.Lesson2.Manuscript.English_v1.0.pdf',
      'TheApostlesCreed.Forum2.Manuscript.English_v1.0.pdf',
      'TheApostlesCreed.Lesson3.Manuscript.English_v1.0.pdf',
      'TheApostlesCreed.Forum3.Manuscript.English_v1.0.pdf',
      'TheApostlesCreed.Lesson4.Manuscript.English_v1.0.pdf',
      'TheApostlesCreed.Forum4.Manuscript.English_v1.0.pdf',
      'TheApostlesCreed.Lesson5.Manuscript.English_v1.0.pdf',
      'TheApostlesCreed.Forum5.Manuscript.English_v1.0.pdf',
      'TheApostlesCreed.Lesson6.Manuscript.English_v1.0.pdf',
      'TheApostlesCreed.Forum6.Manuscript.English_v1.0.pdf')),
    ('TheBiblicalDoctrineOfTheTrinity', 'The Biblical Doctrine of the Trinity', '2017', 'Theology',
     ('TheBiblicalDoctrineOfTheTrinity.Lesson1.Forum.Manuscript.English_v1.0.pdf',
      'TheBiblicalDoctrineOfTheTrinity.Lesson2.Forum.Manuscript.English_v1.0.pdf',
      'TheBiblicalDoctrineOfTheTrinity.Lesson3.Forum.Manuscript.English_v1.0.pdf')),
    ('TheBookOfActs', 'The Book of Acts', '2009', 'Theology',
     ('TheBookOfActs.Lesson1.Manuscript.English_v2.0.pdf',
      'TheBookOfActs.Forum1.Manuscript.English_v1.0.pdf',
      'TheBookOfActs.Lesson2.Manuscript.English_v2.0.pdf',
      'TheBookOfActs.Forum2.Manuscript.English_v1.0.pdf',
      'TheBookOfActs.Lesson3.Manuscript.English_v2.0.pdf',
      'TheBookOfActs.Forum3.Manuscript.English_v1.0.pdf')),
    ('TheBookOfHebrews', 'The Book of Hebrews', '2014', 'Theology',
     ('TheBookOfHebrews.Lesson1.Manuscript.English_v1.0.pdf',
      'TheBookOfHebrews.Forum1.Manuscript.English_v1.0.pdf',
      'TheBookOfHebrews.Lesson2.Manuscript.English_v1.0.pdf',
      'TheBookOfHebrews.Forum2.Manuscript.English_v1.0.pdf')),
    ('TheBookOfJoshua', 'The Book of Joshua', '2012–2017', 'Theology',
     ('TheBookOfJoshua.Lesson1.Manuscript.English_v1.0.pdf',
      'TheBookOfJoshua.Forum1.Manuscript.English_v1.0.pdf',
      'TheBookOfJoshua.Lesson2.Manuscript.English_v1.0.pdf',
      'TheBookOfJoshua.Forum2.Manuscript.English_v1.0.pdf',
      'TheBookOfJoshua.Lesson3.Manuscript.English_v1.0.pdf',
      'TheBookOfJoshua.Forum3.Manuscript.English_v1.0.pdf',
      'TheBookOfJoshua.Lesson4.Manuscript.English_v1.0.pdf',
      'TheBookOfJoshua.Forum4.Manuscript.English_v1.0.pdf')),
    ('TheBookOfRevelation', 'The Book of Revelation', '2012', 'Theology',
     ('TheBookOfRevelation.Lesson1.Manuscript.English_v1.0.pdf',
      'TheBookOfRevelation.Forum1.Manuscript.English_v1.0.pdf',
      'TheBookOfRevelation.Lesson2.Manuscript.English_v1.0.pdf',
      'TheBookOfRevelation.Forum2.Manuscript.English_v1.0.pdf',
      'TheBookOfRevelation.Lesson3.Manuscript.English_v1.0.pdf',
      'TheBookOfRevelation.Forum3.Manuscript.English_v1.0.pdf')),
    ('TheBookOfSamuel', 'The Book of Samuel', '2019', 'Theology',
     ('TheBookOfSamuel.Lesson1.Manuscript.English_v1.0.pdf',
      'TheBookOfSamuel.Lesson2.Manuscript.English_v1.0.pdf',
      'TheBookOfSamuel.Lesson3.Manuscript.English_v1.0.pdf')),
    ('TheEpistleOfJames', 'The Epistle of James', '2015–2018', 'Theology',
     ('TheEpistleOfJames.Lesson1.Manuscript.English_v1.0.pdf',
      'TheEpistleOfJames.Forum1.Manuscript.English_v1.0.pdf',
      'TheEpistleOfJames.Lesson2.Manuscript.English_v1.0.pdf',
      'TheEpistleOfJames.Forum2.Manuscript.English_v1.0.pdf')),
    ('TheGospels', 'The Gospels', '2011', 'Christ and the Gospels',
     ('TheGospels.Lesson1.Manuscript.English_v1.0.pdf',
      'TheGospels.Forum1.Manuscript.English_v1.0.pdf',
      'TheGospels.Lesson2.Manuscript.English_v1.0.pdf',
      'TheGospels.Forum2.Manuscript.English_v1.0.pdf',
      'TheGospels.Lesson3.Manuscript.English_v1.0.pdf',
      'TheGospels.Forum3.Manuscript.English_v1.0.pdf',
      'TheGospels.Lesson4.Manuscript.English_v1.0.pdf',
      'TheGospels.Forum4.Manuscript.English_v1.0.pdf',
      'TheGospels.Lesson5.Manuscript.English_v1.0.pdf',
      'TheGospels.Forum5.Manuscript.English_v1.0.pdf')),
    ('TheHeartOfPaulsTheology', 'The Heart of Paul’s Theology', '2005–2012', 'Theology',
     ('TheHeartOfPaulsTheology.Lesson1.Manuscript.English.pdf',
      'TheHeartOfPaulsTheology.Forum1.Manuscript.English.pdf',
      'TheHeartOfPaulsTheology.Lesson2.Manuscript.English.pdf',
      'TheHeartOfPaulsTheology.Forum2.Manuscript.English.pdf',
      'TheHeartOfPaulsTheology.Lesson3.Manuscript.English.pdf',
      'TheHeartOfPaulsTheology.Forum3.Manuscript.English.pdf',
      'TheHeartOfPaulsTheology.Lesson4.Manuscript.English.pdf',
      'TheHeartOfPaulsTheology.Forum4.Manuscript.English.pdf')),
    ('ThePentateuch', 'The Pentateuch', '2012–2014', 'Theology',
     ('ThePentateuch.Lesson1.Manuscript.English_v1.0.pdf',
      'ThePentateuch.Forum1.Manuscript.English_v1.0.pdf',
      'ThePentateuch.Lesson9.Manuscript.English_v1.0.pdf',
      'ThePentateuch.Forum9.Manuscript.English_v1.0.pdf',
      'ThePentateuch.Lesson10.Manuscript.English_v1.0.pdf',
      'ThePentateuch.Forum10.Manuscript.English_v1.0.pdf',
      'ThePentateuch.Lesson11.Manuscript.English_v1.0.pdf',
      'ThePentateuch.Forum11.Manuscript.English_v1.0.pdf')),
    ('ThePrimevalHistory', 'The Primeval History', '2012', 'Theology',
     ('ThePrimevalHistory.Lesson1.Manuscript.English_v1.0.pdf',
      'ThePrimevalHistory.Lesson2.Manuscript.English_v1.0.pdf',
      'ThePrimevalHistory.Lesson3.Manuscript.English_v1.0.pdf',
      'ThePrimevalHistory.Lesson4.Manuscript.English_v1.0.pdf')),
    ('ThePropheticWisdomOfHosea', 'The Prophetic Wisdom of Hosea', '2017–2018', 'Theology',
     ('ThePropheticWisdomOfHosea.Lesson1.Manuscript.English_v1.0.pdf',
      'ThePropheticWisdomOfHosea.Forum1.Manuscript.English_v1.0.pdf',
      'ThePropheticWisdomOfHosea.Lesson2.Manuscript.English_v1.0.pdf',
      'ThePropheticWisdomOfHosea.Forum2.Manuscript.English_v1.0.pdf')),
    ('WeBelieveInGod', 'We Believe in God', '2015', 'Theology',
     ('WeBelieveInGod.Lesson1.Manuscript.English_v1.0.pdf',
      'WeBelieveInGod.Forum1.Manuscript.English_v1.0.pdf',
      'WeBelieveInGod.Lesson2.Manuscript.English_v1.0.pdf',
      'WeBelieveInGod.Forum2.Manuscript.English_v1.0.pdf',
      'WeBelieveInGod.Lesson3.Manuscript.English_v1.0.pdf',
      'WeBelieveInGod.Forum3.Manuscript.English_v1.0.pdf',
      'WeBelieveInGod.Lesson4.Manuscript.English_v1.0.pdf',
      'WeBelieveInGod.Forum4.Manuscript.English_v1.0.pdf')),
    ('WeBelieveInJesus', 'We Believe in Jesus', '2012', 'Theology',
     ('WeBelieveInJesus.Lesson1.Manuscript.English_v1.0.pdf',
      'WeBelieveInJesus.Forum1.Manuscript.English_v1.0.pdf',
      'WeBelieveInJesus.Lesson2.Manuscript.English_v1.0.pdf',
      'WeBelieveInJesus.Forum2.Manuscript.English_v1.0.pdf',
      'WeBelieveInJesus.Lesson3.Manuscript.English_v1.0.pdf',
      'WeBelieveInJesus.Forum3.Manuscript.English_v1.0.pdf',
      'WeBelieveInJesus.Lesson4.Manuscript.English_v1.0.pdf',
      'WeBelieveInJesus.Forum4.Manuscript.English_v1.0.pdf',
      'WeBelieveInJesus.Lesson5.Manuscript.English_v1.0.pdf',
      'WeBelieveInJesus.Forum5.Manuscript.English_v1.0.pdf')),
    ('WeBelieveInTheHolySpirit', 'We Believe in the Holy Spirit', '2012–2016', 'Theology',
     ('WeBelieveInTheHolySpirit.Lesson1.Manuscript.English_v1.0.pdf',
      'WeBelieveInTheHolySpirit.Forum1.Manuscript.English_v1.0.pdf',
      'WeBelieveInTheHolySpirit.Lesson2.Manuscript.English_v1.0.pdf',
      'WeBelieveInTheHolySpirit.Forum2.Manuscript.English_v1.0.pdf',
      'WeBelieveInTheHolySpirit.Lesson3.Manuscript.English_v1.0.pdf',
      'WeBelieveInTheHolySpirit.Forum3.Manuscript.English_v1.0.pdf',
      'WeBelieveInTheHolySpirit.Lesson4.Manuscript.English_v1.0.pdf',
      'WeBelieveInTheHolySpirit.Forum4.Manuscript.English_v1.0.pdf')),
    ('WhatIsMan', 'What Is Man?', '2012–2016', 'Theology',
     ('WhatIsMan.Lesson1.Manuscript.English_v1.0.pdf',
      'WhatIsMan.Forum1.Manuscript.English_v1.0.pdf',
      'WhatIsMan.Lesson2.Manuscript.English_v1.0.pdf',
      'WhatIsMan.Forum2.Manuscript.English_v1.0.pdf',
      'WhatIsMan.Lesson3.Manuscript.English_v1.0.pdf',
      'WhatIsMan.Forum3.Manuscript.English_v1.0.pdf',
      'WhatIsMan.Lesson4.Manuscript.English_v1.0.pdf',
      'WhatIsMan.Forum4.Manuscript.English_v1.0.pdf')),
    ('YourKingdomComeTheDoctrineOfEschatology', 'Your Kingdom Come: The Doctrine of Eschatology', '2016', 'Theology',
     ('YourKingdomComeTheDoctrineOfEschatology.Lesson1.Manuscript.English_v1.0.pdf',
      'YourKingdomComeTheDoctrineOfEschatology.Forum1.Manuscript.English_v1.0.pdf',
      'YourKingdomComeTheDoctrineOfEschatology.Lesson2.Manuscript.English_v1.0.pdf',
      'YourKingdomComeTheDoctrineOfEschatology.Forum2.Manuscript.English_v1.0.pdf',
      'YourKingdomComeTheDoctrineOfEschatology.Lesson3.Manuscript.English_v1.0.pdf',
      'YourKingdomComeTheDoctrineOfEschatology.Forum3.Manuscript.English_v1.0.pdf',
      'YourKingdomComeTheDoctrineOfEschatology.Lesson4.Manuscript.English_v1.0.pdf',
      'YourKingdomComeTheDoctrineOfEschatology.Forum4.Manuscript.English_v1.0.pdf')),
]
DOWNLOADS = {f'{FOLDER}/{name}': SITE + name for *_, files in COURSES for name in files}


def book_id(course):
    return 'thirdmill-' + re.sub(r'(?<=[a-z])(?=[A-Z])|(?<=[A-Z])(?=[A-Z][a-z])', '-', course).lower()


def books():
    """The courses as books.py entries: (id, files, title, author, written, group, licence)."""
    return [(book_id(c), tuple(f'{FOLDER}/{n}' for n in files), title, 'Third Millennium Ministries', when, group,
             LICENCE.format(years=when or 'n.d.')) for c, title, when, group, files in COURSES]


def pdf_lines(path):
    """[(page number or None for a roman one, [lines])] of a manuscript."""
    tool = shutil.which('pdftotext') or '/opt/homebrew/bin/pdftotext'
    text = subprocess.run([tool, '-enc', 'UTF-8', str(path), '-'], capture_output=True, check=True, text=True).stdout
    pages = []
    for page in text.split('\f'):
        lines = [line.rstrip() for line in page.split('\n')]
        folio = next((FOOTER.match(line.strip()) for line in lines if FOOTER.match(line.strip())), None)
        number = re.match(r'-?([ivxlc\d]+)', folio[0], re.I)[1] if folio else None
        pages.append((int(number) if number and number.isdigit() else ('front' if number else None),
                      [line for line in lines if not FOOTER.match(line.strip()) and not FOOTER_END.match(line.strip())]))
    return pages


def norm(text):
    return re.sub(r'\W+', ' ', text).strip().lower()


def contents(pages):
    """The contents' headings, joined when they run over lines: [(heading, top level?)]."""
    out, pending, inside = [], '', False
    for number, lines in pages:
        if number not in ('front', None):
            break
        for line in lines:
            if line.strip() == 'Contents':
                inside = True
                continue
            if not inside or not line.strip():
                continue
            pending = f'{pending} {line.strip()}'.strip()
            if re.search(r'\.{3,}\s*\d+\s*$|\s\d+\s*$', line):
                title = DOTS.sub('', pending).strip()
                if title:
                    out.append((title, title.upper() == title or bool(re.match(r'Question \d+:', title))))
                pending = ''
    return out


def running_heads(pages):
    """Lines at the top of three or more numbered pages: the running heads."""
    from collections import Counter
    counts = Counter()
    for number, lines in pages:
        if isinstance(number, int):
            counts.update({line.strip() for line in [l for l in lines if l.strip()][:3]})
    return {line for line, n in counts.items() if n >= 3 and len(line) < 100}


def read_manuscript(path):
    """(title, [(depth, title, markup)]) of one lesson or forum: its sections at depth 1."""
    pages = pdf_lines(path)
    heads = contents(pages)
    headers = running_heads(pages)
    first = next((i for i, (number, _) in enumerate(pages) if isinstance(number, int)), len(pages))
    body = [line for number, lines in pages[first:] if number != 'front' for line in lines if line.strip() not in headers]
    lesson = next((h for h in sorted(headers, key=len, reverse=True) if re.match(r'Lesson \w+:', h)), '')
    forum = 'forum' in path.name.lower()
    fallback = re.sub(r'(\D)(\d)', r'\1 \2', Path(path).name.split('.')[1]) + (' Faculty Forum' if forum else '')
    title = (lesson.replace(':', ' Faculty Forum:', 1) if forum else lesson) or fallback
    wanted = {norm(h): (h, top or forum) for h, top in heads}
    # No contents page (or none of its headings at the top): a line in capitals after a blank line
    # is a heading, and in a forum a question ("Question 3: … ?").
    capitals = not any(top for _, top in wanted.values())
    nodes, paragraphs, words, last = [], [], [], ''
    width = sorted(len(l) for l in body if l.strip())[int(0.9 * len([l for l in body if l.strip()]))] if body else 80

    def close_paragraph():
        if words:
            paragraphs.append(f'<p>{escape(" ".join(words))}</p>')
            words.clear()

    def close_section(new_title):
        close_paragraph()
        if paragraphs or not nodes:
            nodes.append([1, new_title, ''])
        else:
            nodes[-1][1] = new_title  # a heading straight after a heading
        paragraphs.clear()

    current = [1, '', '']
    nodes.append(current)
    i = 0
    while i < len(body):
        line = body[i].strip()
        if not line:
            close_paragraph()
            i += 1
            continue
        # A heading of the contents, on up to four lines.
        found = None
        for k in range(1, 5):
            joined = norm(' '.join(body[j].strip() for j in range(i, min(i + k, len(body)))))
            if joined in wanted and (k == 1 or body[i + k - 1].strip()):
                found = (wanted.pop(joined), k)
                break
        if found:
            (head, top), k = found
            close_paragraph()
            if top:
                nodes[-1][2] = ''.join(paragraphs) if paragraphs else nodes[-1][2]
                paragraphs.clear()
                nodes.append([1, nice(head), ''])
            else:
                paragraphs.append(f'<h4>{escape(nice(head))}</h4>')
            i += k
            continue
        if capitals and forum and re.match(r'Question \d+:', line):
            k = i
            while k + 1 < len(body) and body[k + 1].strip() and not body[k].rstrip().endswith('?') and k - i < 3:
                k += 1
            close_paragraph()
            nodes[-1][2] = ''.join(paragraphs) if paragraphs else nodes[-1][2]
            paragraphs.clear()
            nodes.append([1, ' '.join(body[j].strip() for j in range(i, k + 1)), ''])
            i = k + 1
            continue
        if capitals and not forum and (i == 0 or not body[i - 1].strip()) and CAPITALS.fullmatch(line) and i + 1 < len(body):
            close_paragraph()
            nodes[-1][2] = ''.join(paragraphs) if paragraphs else nodes[-1][2]
            paragraphs.clear()
            nodes.append([1, nice(line), ''])
            i += 1
            continue
        if words and (SPEAKER.match(line) or (ENDS.search(last) and len(last) < 0.85 * width)):
            close_paragraph()
        words.append(line)
        last = line
        i += 1
        if i == len(body) or not body[i].strip():
            close_paragraph()
    close_paragraph()
    nodes[-1][2] = ''.join(paragraphs) if paragraphs else nodes[-1][2]
    nodes = [(d, re.sub(r'\s*\.$', '', t) if t else t, m) for d, t, m in nodes if m]
    if nodes and not nodes[0][1]:
        # What comes before the first heading: the title page's lines (a forum's speakers, kept) or
        # the lesson's title alone (left out).
        if forum:
            nodes[0] = (1, 'The Forum', nodes[0][2])
        elif len(re.sub(r'<[^>]+>', ' ', nodes[0][2]).split()) < 30:
            nodes = nodes[1:]
        else:
            nodes[0] = (1, 'Opening', nodes[0][2])
    return title, nodes


def escape(text):
    import html
    return html.escape(text, quote=False)


def nice(head):
    """A heading in capitals in title case ("HISTORY AND REVELATION" → "History and Revelation")."""
    if head.upper() != head:
        return head
    small = {'a', 'an', 'and', 'as', 'at', 'but', 'by', 'for', 'in', 'of', 'on', 'or', 'the', 'to', 'with'}
    words = head.lower().split()
    return ' '.join(w if i and w in small else w[:1].upper() + w[1:] for i, w in enumerate(words))


def read_course(paths):
    """[(depth, title, markup)] of a course: each lesson (and its forum) a top-level section."""
    out = []
    for path in paths:
        title, nodes = read_manuscript(Path(path))
        if not nodes:
            continue
        out.append((0, title, ''))
        out += nodes
    return out
