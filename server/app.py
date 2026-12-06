import argparse
import json
import mimetypes
import os
import sqlite3
import threading
from http.server import BaseHTTPRequestHandler, HTTPServer, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import urlparse, parse_qs, unquote
from server.store import (connect, DEFAULT_HOME, DEFAULT_SOURCE, import_source, refresh_source, library, chapter_data,
                          save_note, highlight, export_study, restore_study, write_archive, rows, now, Conflict, search, save_style, remove_style, erase_highlights, undo_highlight)
from server.organization import (save_container, remove_container, restore_container, purge_container, organize, save_bookmark,
                                 remove_bookmark, record_visit, study_payload, save_filter, remove_filter)
from server.documents import study_document
from server.drafts import accept_draft, dismiss_draft
from server.drawings import load_drawing, render_svg, save_drawing
from server import backup, crossrefs, people, wordstudy
from server import library as open_library
from server import guide, meaning, nasbnotes, sermons, studies, vault, vault_import
from server.daily import (add_memory, change_plan, chapter_links, create_plan, log_reading, memory_list,
                          memory_review, memory_state, plans, reading_summary, remove_link, review_action,
                          save_description, save_link, today_payload)

ROOT = Path(__file__).resolve().parents[1]
VERSION = '0.67.0'


def note_state(db, data):
    with db:
        changed = db.execute('UPDATE notes SET deleted_at=? WHERE id=?', (None if data.get('restore') else now(), data['id'])).rowcount
    if not changed:
        raise ValueError('Note not found')
    return {'saved': True}


# POST routes. Reading position is not study content, so it skips the readable archive rewrite.
ROUTES = {
    '/api/notes': save_note, '/api/highlights': highlight, '/api/styles': save_style,
    '/api/style-remove': remove_style, '/api/highlight-erase': erase_highlights,
    '/api/highlight-undo': undo_highlight, '/api/note-state': note_state,
    '/api/notebooks': lambda db, d: save_container(db, 'notebook', d),
    '/api/notebook-remove': lambda db, d: remove_container(db, 'notebook', d),
    '/api/notebook-restore': lambda db, d: restore_container(db, 'notebook', d),
    '/api/tags': lambda db, d: save_container(db, 'tag', d),
    '/api/tag-remove': lambda db, d: remove_container(db, 'tag', d),
    '/api/tag-restore': lambda db, d: restore_container(db, 'tag', d),
    '/api/notebook-purge': lambda db, d: purge_container(db, 'notebook', d),
    '/api/tag-purge': lambda db, d: purge_container(db, 'tag', d),
    '/api/organize': organize, '/api/bookmarks': save_bookmark, '/api/bookmark-remove': remove_bookmark,
    '/api/visit': record_visit, '/api/document': study_document,
    '/api/draft-accept': accept_draft, '/api/draft-dismiss': dismiss_draft,
    '/api/filters': save_filter, '/api/filter-remove': remove_filter,
    '/api/drawings': save_drawing,
    '/api/review': review_action, '/api/reading': log_reading, '/api/plans': create_plan,
    '/api/plan-change': change_plan, '/api/memory': add_memory, '/api/memory-review': memory_review,
    '/api/memory-state': memory_state, '/api/links': save_link, '/api/link-remove': remove_link,
    '/api/description': save_description,
    '/api/topic-studies': studies.create, '/api/topic-study': studies.update,
    '/api/topic-study-remove': studies.remove, '/api/topic-study-restore': studies.restore,
}
# POST routes that also read the data home (the vault's database beside the study).
HOME_ROUTES = {'/api/vault-import': vault_import.bring_in}
# Building a document only reads (POST because its item list can be long). A drawing becomes
# study content when a note refers to it, and that note's save rewrites the archive.
NOT_ARCHIVED = {'/api/visit', '/api/document', '/api/drawings'}
# Daily practice (a review, a chapter read, a recall graded) is kept in the database and the
# day's copy in iCloud Drive; the readable archive picks it up with the next note or highlight.
ARCHIVE_LATER = {'/api/review', '/api/reading', '/api/memory-review'}


# Serialize mutations, archive exports, and daily backups under ThreadingHTTPServer so concurrent
# POST requests never race on study.json.tmp or overwrite newer snapshots with older ones, while
# concurrent GET reads still execute in parallel.
WRITE_LOCK = threading.RLock()


class Handler(BaseHTTPRequestHandler):
    def log_message(self, format, *args):
        pass

    def send_bytes(self, data, content_type='application/json', status=200, attachment=None, cache='no-store'):
        self.send_response(status)
        self.send_header('Content-Type',content_type)
        self.send_header('Content-Length',str(len(data)))
        self.send_header('X-Content-Type-Options','nosniff')
        self.send_header('Cache-Control',cache)
        self.send_header('Content-Security-Policy',"default-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data:; frame-ancestors 'none'")
        if attachment:
            self.send_header('Content-Disposition',f'attachment; filename="{attachment}"')
        self.end_headers()
        self.wfile.write(data)

    def json(self,data,status=200,attachment=None):
        self.send_bytes(json.dumps(data,ensure_ascii=False).encode(),'application/json',status,attachment)

    def setup(self):
        super().setup()
        self.request.settimeout(15)

    def check_host(self):
        allowed = {f'127.0.0.1:{self.server.server_port}',f'localhost:{self.server.server_port}'}
        if self.headers.get('Host') not in allowed:
            raise PermissionError('Invalid host')
        origin = self.headers.get('Origin')
        if origin and origin not in {'http://'+a for a in allowed}:
            raise PermissionError('Cross-origin access denied')

    def do_GET(self):
        try:
            self.check_host()
            url = urlparse(self.path)
            q = {k:v[0] for k,v in parse_qs(url.query).items()}
            if url.path.startswith('/api/'):
                db = connect(self.server.data_home)
                try:
                    if url.path == '/api/health':
                        return self.json({'application':'words-of-life','version':VERSION,
                                          'schema':db.execute('PRAGMA user_version').fetchone()[0]})
                    if url.path == '/api/library':
                        return self.json(library(db))
                    if url.path == '/api/chapter':
                        return self.json(chapter_data(db,q.get('resource','NASB95'),q['book'],int(q['chapter'])))
                    if url.path == '/api/search':
                        return self.json(search(db,q.get('q',''),int(q.get('offset',0))))
                    if url.path == '/api/study':
                        return self.json(study_payload(db))
                    if url.path == '/api/history':
                        return self.json(rows(db,'''SELECT r.*,d.author AS draft_author,d.model AS draft_model,d.edited AS draft_edited
                            FROM revisions r LEFT JOIN drafts d ON d.id=r.draft_id WHERE r.note_id=? ORDER BY r.created_at DESC''',(q['id'],)))
                    if url.path == '/api/drawing':
                        return self.json(load_drawing(db,q['id']))
                    if url.path == '/api/drawing.svg':
                        # A saved drawing never changes, so the browser may keep its picture.
                        svg = render_svg(load_drawing(db,q['id']),'dark' if q.get('theme')=='dark' else 'light')
                        return self.send_bytes(svg.encode(),'image/svg+xml',cache='private, max-age=31536000, immutable')
                    if url.path == '/api/today':
                        return self.json(today_payload(db,{**q,'more':int(q.get('more',0))}))
                    if url.path == '/api/reading':
                        return self.json(reading_summary(db,q))
                    if url.path == '/api/plans':
                        return self.json(plans(db,q))
                    if url.path == '/api/memory':
                        return self.json(memory_list(db,q))
                    if url.path == '/api/links':
                        return self.json(chapter_links(db,q))
                    if url.path == '/api/crossrefs':
                        return self.json(crossrefs.for_verses(db,self.server.data_home,q))
                    if url.path == '/api/words':
                        return self.json(wordstudy.verse_words(self.server.data_home,q))
                    if url.path == '/api/nasb-notes':
                        return self.json(nasbnotes.chapter_notes(db,self.server.data_home,q))
                    if url.path == '/api/chapter-words':
                        return self.json(wordstudy.chapter_words(self.server.data_home,q))
                    if url.path == '/api/greek-lexicon':
                        return self.json(wordstudy.greek_lexicon(self.server.data_home))
                    if url.path == '/api/word':
                        return self.json(wordstudy.word_study(db,self.server.data_home,q))
                    if url.path == '/api/people-here':
                        return self.json(people.in_chapter(self.server.data_home,q))
                    if url.path == '/api/places-in':
                        return self.json(people.in_box(self.server.data_home,q))
                    if url.path == '/api/entity':
                        return self.json(people.entity(db,self.server.data_home,q))
                    home = self.server.data_home
                    if url.path == '/api/resources':
                        return self.json(open_library.sources(home))
                    if url.path == '/api/resource-counts':
                        counts = open_library.counts(home,q)
                        found = vault.count_for(home,q)
                        if found is not None:
                            counts['vault'] = found
                        return self.json(sermons.add_counts(counts,home,q))
                    if url.path == '/api/compare':
                        return self.json(open_library.compare(db,home,q))
                    if url.path == '/api/translation':
                        return self.json(open_library.chapter_text(home,q))
                    if url.path == '/api/commentary':
                        # Spurgeon's expositions (sermons.sqlite3) as one more commentary.
                        return self.json(sermons.add_to_commentary(open_library.commentary(home,q),home,q))
                    if url.path == '/api/chapter-commentary':
                        result = open_library.chapter_commentary(home,q)
                        # Your Obsidian vault's sermons, notes and books, as more sources for the column.
                        sources, mine = vault.chapter_column(home,result.get('book') or q['book'],int(q['chapter']),q.get('source'))
                        result['sources'] = result.get('sources',[]) + sources
                        if mine:
                            result['commentary'] = mine
                        # Spurgeon's expositions and sermons, as two more.
                        return self.json(sermons.add_to_column(result,home,result.get('book') or q['book'],int(q['chapter']),q.get('source')))
                    if url.path == '/api/introduction':
                        return self.json(open_library.introduction(home,q))
                    if url.path == '/api/fathers':
                        return self.json(open_library.fathers(home,q))
                    if url.path == '/api/topics':
                        return self.json(open_library.topics_for(home,q,db))
                    if url.path == '/api/topic':
                        return self.json(open_library.topic(db,home,q))
                    if url.path == '/api/topic-search':
                        return self.json({'topics':open_library.find_topics(home,q.get('q',''))})
                    if url.path == '/api/confessions':
                        return self.json(open_library.confessions_for(home,q))
                    if url.path == '/api/creeds':
                        return self.json(open_library.creeds_list(home))
                    if url.path == '/api/creed':
                        return self.json(open_library.creed(db,home,q))
                    if url.path == '/api/devotional':
                        return self.json(open_library.devotional(db,home,q))
                    if url.path == '/api/vault-daily':
                        return self.json(vault.daily_books(db,home,q))
                    if url.path == '/api/vault-import':
                        return self.json(vault_import.candidates(db,home,q))
                    if url.path == '/api/parallels':
                        return self.json(open_library.parallels_for(db,home,q))
                    if url.path == '/api/articles':
                        return self.json(open_library.articles_for(db,home,q))
                    if url.path == '/api/article':
                        return self.json(open_library.article(db,home,q))
                    if url.path == '/api/article-search':
                        return self.json({'articles':open_library.find_articles(home,q.get('q',''),exact=q.get('exact')=='1')})
                    if url.path == '/api/atlas':
                        return self.json(open_library.atlas_view(home,q))
                    if url.path == '/api/routes':
                        return self.json(open_library.journeys(home,q))
                    if url.path == '/api/interlinear':
                        return self.json(open_library.interlinear(home,q))
                    if url.path == '/api/renderings':
                        return self.json(open_library.renderings(home,q))
                    if url.path == '/api/topic-guide':
                        result = guide.guide(db,home,q)
                        result['vault'] = vault.for_theme(home,result['query'])
                        return self.json(result)
                    if url.path == '/api/drafts-waiting':
                        # What the page checks now and then, so a draft from Claude shows without a reload.
                        row = db.execute("SELECT COUNT(*),MAX(created_at) FROM drafts WHERE status='pending'").fetchone()
                        return self.json({'pending':row[0],'latest':row[1]})
                    if url.path == '/api/vault-status':
                        return self.json({**vault.status(home,getattr(self.server,'vault',None)),
                                          'refreshing':getattr(self.server,'vault_busy',False),
                                          'indexing':_indexing.locked()})
                    if url.path == '/api/vault-for':
                        return self.json(vault.for_passage(home,q))
                    if url.path == '/api/vault-doc':
                        return self.json(vault.document(db,home,q))
                    if url.path == '/api/sermons':
                        return self.json(sermons.for_passage(db,home,q))
                    if url.path == '/api/sermon':
                        return self.json(sermons.sermon(db,home,q))
                    if url.path == '/api/sermon-search':
                        return self.json(sermons.search(home,q))
                    if url.path == '/api/sermons-status':
                        return self.json(sermons.status(home))
                    if url.path == '/api/vault-search':
                        return self.json(vault.search(home,q))
                    if url.path == '/api/vault-file':
                        if not getattr(self.server,'vault',None):
                            raise PermissionError('No vault configured')
                        data, kind = vault.image(self.server.vault,q.get('path',''))
                        return self.send_bytes(data,kind,cache='private, max-age=3600')
                    if url.path == '/api/topic-studies':
                        return self.json(studies.listing(db))
                    if url.path == '/api/topic-study':
                        return self.json(studies.resolve(db,home,q))
                    if url.path == '/api/topic-study.md':
                        study = studies.resolve(db,home,q)
                        name = studies.safe_filename(study['title']).encode('ascii','ignore').decode() or 'study'
                        return self.send_bytes(studies.markdown(study).encode(),'text/markdown; charset=utf-8',attachment=f'{name}.md')
                    if url.path == '/api/meaning':
                        result = meaning.search(db,home,q)
                        if result.get('available') and q.get('vault') != '0':
                            # The Obsidian vault's passages too, once they're indexed.
                            try:
                                found = vault.meaning_search(home,' '.join(str(q.get('q') or '').split()),most=int(q.get('limit') or 6))
                                result['vault'] = found['results']
                            except meaning.Unavailable:
                                pass
                        return self.json(result)
                    if url.path == '/api/senses':
                        return self.json(open_library.senses(home,q))
                    if url.path == '/api/domain':
                        return self.json(open_library.domain(home,q))
                    if url.path == '/api/backup':
                        return self.json(backup.status(getattr(self.server,'backup_folder',None)))
                    if url.path == '/api/export':
                        with WRITE_LOCK:
                            exported = export_study(db)
                        return self.json(exported,attachment='words-of-life-study.json')
                    return self.json({'error':'Not found'},404)
                finally:
                    db.close()
            path = (ROOT / 'dist' / unquote(url.path).lstrip('/')).resolve()
            if not path.is_relative_to(ROOT/'dist'):
                raise PermissionError('Invalid path')
            if url.path == '/':
                path = ROOT/'dist/index.html'
            if not path.is_file():
                return self.json({'error':'Page not found. Run npm run build first.'},404)
            return self.send_bytes(path.read_bytes(),mimetypes.guess_type(path)[0] or 'application/octet-stream')
        except PermissionError as e:
            self.json({'error':str(e)},403)
        except (ValueError,KeyError) as e:
            self.json({'error':str(e)},400)

    def do_POST(self):
        try:
            self.check_host()
            if self.headers.get('X-Words-Of-Life') != '1' or self.headers.get('Content-Type') != 'application/json':
                raise PermissionError('Missing application request header')
            length = int(self.headers.get('Content-Length','0'))
            if not 0 < length <= 4000000:
                raise ValueError('Invalid request size')
            data = json.loads(self.rfile.read(length))
            if self.path == '/api/vault-refresh':
                if not getattr(self.server,'vault',None):
                    raise ValueError('No Obsidian vault is set for this server')
                with WRITE_LOCK:
                    return self.json(refresh_vault(self.server,force=bool(data.get('force',True))))
            with WRITE_LOCK:
                db = connect(self.server.data_home)
                try:
                    if self.path not in ROUTES and self.path not in HOME_ROUTES:
                        return self.json({'error':'Not found'},404)
                    if not isinstance(data,dict):
                        raise ValueError('Invalid request')
                    if self.path in HOME_ROUTES:
                        result = HOME_ROUTES[self.path](db,self.server.data_home,data)
                    else:
                        result = ROUTES[self.path](db,data)
                    if self.path not in NOT_ARCHIVED:
                        try:
                            if self.path not in ARCHIVE_LATER:
                                write_archive(db,Path(self.server.data_home)/'Archive')
                        except OSError:
                            result['warning']='Saved in database, but the readable archive could not be updated. Export a backup.'
                        try:
                            backup.backup(db,getattr(self.server,'backup_folder',None))
                        except OSError:
                            result['warning']='Saved, but today’s copy in iCloud Drive could not be written. Export a backup.'
                    self.json(result)
                finally:
                    db.close()
        except PermissionError as e:
            self.json({'error':str(e)},403)
        except Conflict as e:
            self.json({'error':str(e)},409)
        except (ValueError,KeyError,TypeError) as e:
            self.json({'error':str(e)},400)
        except sqlite3.Error:
            self.json({'error':'Database save failed. Your draft is still in the editor; try again.'},500)


def verify_backup(path):
    """A restore test: the copy goes into a new temporary store (Scripture from the default source)
    and is checked the way `--restore` checks it. Nothing in the real store is touched."""
    import tempfile
    study = json.loads(Path(path).read_text())
    with tempfile.TemporaryDirectory() as temp:
        db = connect(Path(temp)/'data')
        try:
            import_source(db,DEFAULT_SOURCE)
            restore_study(db,study)
            counts = {t: db.execute(f'SELECT COUNT(*) FROM {t}').fetchone()[0]
                      for t in ['notes','revisions','marks','notebooks','tags','bookmarks','drawings']}
        finally:
            db.close()
    print(f'{Path(path).name} restores: ' + ', '.join(f'{v} {k}' for k,v in counts.items()))
    return counts


_vault_lock = threading.Lock()
_indexing = threading.Lock()


def refresh_vault(server, force=False):
    """Reads the Obsidian vault again (only when it changed, unless forced); one at a time. Then
    gives new passages their meaning vectors in the background, when Ollama runs."""
    with _vault_lock:
        server.vault_busy = True
        try:
            result = vault.refresh(server.data_home,server.vault,force=force)
        finally:
            server.vault_busy = False
    if getattr(server,'index_meaning',False):  # the app does; a test's server doesn't call Ollama
        threading.Thread(target=index_vault,args=(server.data_home,),daemon=True).start()
    return result


def index_vault(home):
    """Meaning vectors for the vault passages that have none; quietly does nothing without Ollama."""
    if not _indexing.acquire(blocking=False):
        return  # already at it
    try:
        done = meaning.index_vault(home,log=lambda line: print(line,flush=True))
        if done:
            print(f'Obsidian vault: {done:,} passages indexed for search by meaning',flush=True)
    except meaning.Unavailable:
        pass
    except Exception as error:  # search by words still works
        print(f'Obsidian vault not indexed for meaning: {error}',flush=True)
    finally:
        _indexing.release()


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--data-home',type=Path,default=Path(os.environ.get('WORDS_OF_LIFE_HOME',DEFAULT_HOME)))
    parser.add_argument('--port',type=int,default=4317)
    parser.add_argument('--no-index',action='store_true',
                        help='don’t give new vault passages meaning vectors in the background (a QA copy)')
    parser.add_argument('--vault',type=Path,default=Path(os.environ.get('WORDS_OF_LIFE_VAULT',vault.DEFAULT_VAULT)),
                        help='the Obsidian vault whose Bible study layer is read in (read-only)')
    parser.add_argument('--import-source',type=Path)
    parser.add_argument('--refresh-source',nargs='?',const=DEFAULT_SOURCE,type=Path,metavar='FOLDER',
                        help='take in chapters whose source file changed (a repaired vault), where nothing is anchored')
    parser.add_argument('--restore',type=Path)
    parser.add_argument('--backup',type=Path)
    parser.add_argument('--no-serve',action='store_true')
    parser.add_argument('--verify-backup',type=Path,metavar='STUDY_JSON',
                        help='restore a study copy into a temporary store and report what it holds')
    args = parser.parse_args()
    if args.verify_backup:
        return verify_backup(args.verify_backup)
    db = connect(args.data_home)
    if args.import_source:
        print(f'Imported {import_source(db,args.import_source)} chapters.')
    elif not db.execute('SELECT 1 FROM resources').fetchone() and DEFAULT_SOURCE.exists():
        print(f'Imported {import_source(db,DEFAULT_SOURCE)} chapters.')
    if args.refresh_source:
        result = refresh_source(db,args.refresh_source)
        changed = [(b,c,v) for b,c,verses in result['refreshed'] for v in verses]
        print(f"Refreshed {len(result['refreshed'])} chapters ({len(changed)} verses changed) from {args.refresh_source}.")
        for b,c,verses in result['kept']:
            print(f'Kept {b} {c} as it was: notes or highlights are anchored to its words ({len(verses)} verses differ).')
        if changed:
            print(f"{meaning.forget_verses(args.data_home,changed)} meaning vectors dropped; "
                  'python3 -m server.meaning --verses makes them again.')
    if args.restore:
        restore_study(db,json.loads(args.restore.read_text()))
    write_archive(db,args.data_home/'Archive')
    backup_folder = backup.backup_folder()
    try:
        written = backup.backup(db,backup_folder,force=True)
        if written:
            print(f'Study copy: {written}',flush=True)
    except OSError as error:
        print(f'Study copy failed: {error}',flush=True)
    if args.backup:
        with sqlite3.connect(args.backup) as dest:
            db.backup(dest)
        print(f'Complete database backup: {args.backup}')
    db.close()
    if args.no_serve:
        return
    httpd = ThreadingHTTPServer(('127.0.0.1',args.port),Handler)
    httpd.data_home = args.data_home
    httpd.backup_folder = backup_folder
    httpd.vault = args.vault if args.vault.is_dir() else None
    httpd.index_meaning = not args.no_index
    if httpd.vault:
        # Read the vault again in the background when it has changed since last time.
        def read_vault():
            try:
                refresh_vault(httpd)
            except Exception as error:  # the app works without it
                print(f'Obsidian vault not read: {error}',flush=True)
        threading.Thread(target=read_vault,daemon=True).start()
    print(f'Words of Life: http://127.0.0.1:{args.port}',flush=True)
    try:
        httpd.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        httpd.server_close()


if __name__ == '__main__':
    main()
