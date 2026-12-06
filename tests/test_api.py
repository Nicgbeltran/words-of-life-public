import json
import tempfile
import threading
import unittest
import urllib.error
import urllib.request
from pathlib import Path
from http.server import HTTPServer
from server.app import Handler
from server.store import SCHEMA_VERSION
from server.store import connect, import_source
from test_store import SOURCE


class ApiTests(unittest.TestCase):
    def setUp(self):
        self.temp=tempfile.TemporaryDirectory()
        self.root=Path(self.temp.name)
        source=self.root/'source'
        source.mkdir()
        (source/'Example.md').write_text(SOURCE)
        db=connect(self.root/'data')
        import_source(db,source)
        db.close()
        self.server=HTTPServer(('127.0.0.1',0),Handler)
        self.server.data_home=self.root/'data'
        self.thread=threading.Thread(target=self.server.serve_forever,daemon=True)
        self.thread.start()
        self.url=f'http://127.0.0.1:{self.server.server_port}'

    def tearDown(self):
        self.server.shutdown()
        self.server.server_close()
        self.thread.join()
        self.temp.cleanup()

    def request(self,path,data=None,headers=None):
        if headers is None:
            headers={'Content-Type':'application/json','X-Words-Of-Life':'1'}
        request=urllib.request.Request(self.url+'/api/'+path,
            data=json.dumps(data).encode() if data is not None else None,headers=headers)
        try:
            response=urllib.request.urlopen(request)
        except urllib.error.HTTPError as e:
            response=e
        with response:
            return response.status,json.load(response)

    def test_drafts_waiting_tells_the_page_when_claude_proposed_one(self):
        from server.drafts import propose_note
        self.assertEqual(self.request('drafts-waiting')[1], {'pending': 0, 'latest': None})
        c=self.request('chapter?book=Example&chapter=1')[1]
        db=connect(self.root/'data')
        try:
            propose_note(db,{'resource':'NASB95','book':'Example','chapter':1,'start':1,'end':1,'source_hash':c['hash'],
                             'body':'A made-up draft','author':'Claude','model':'test-model','request':'a test'})
        finally:
            db.close()
        waiting=self.request('drafts-waiting')[1]
        self.assertEqual(waiting['pending'],1)
        self.assertTrue(waiting['latest'])

    def test_api_workflow_recoverable_delete(self):
        status,c=self.request('chapter?book=Example&chapter=1')
        self.assertEqual(status,200)
        anchor=dict(resource='NASB95',book='Example',chapter=1,start=1,end=1,source_hash=c['hash'])
        status,n=self.request('notes',{**anchor,'body':'API workflow note'})
        self.assertEqual(status,200)
        self.request('note-state',{'id':n['id']})
        self.assertEqual(self.request('chapter?book=Example&chapter=1')[1]['notes'],[])
        self.assertIsNotNone(self.request('study')[1]['notes'][0]['deleted_at'])
        self.request('note-state',{'id':n['id'],'restore':True})
        self.assertEqual(self.request('chapter?book=Example&chapter=1')[1]['notes'][0]['body'],'API workflow note')
        self.assertEqual(len(self.request('export')[1]['notes']),1)
        self.assertTrue((self.root/'data/Archive/Notes'/f"{n['id']}.md").exists())

    def test_selection_highlight_to_note_workflow(self):
        c=self.request('chapter?book=Example&chapter=1')[1]
        anchor=dict(resource='NASB95',book='Example',chapter=1,start=1,end=1,
                    start_offset=6,end_offset=12,quote='phrase',source_hash=c['hash'])
        status,mark=self.request('highlights',{**anchor,'color':'red','style':'box'})
        self.assertEqual(status,200)
        status,note=self.request('notes',{**anchor,'highlight_id':mark['id'],'body':'About the phrase'})
        self.assertEqual(status,200)
        study=self.request('study')[1]
        self.assertEqual(study['highlights'][0]['style'],'box')
        self.assertEqual(study['notes'][0]['quote'],'phrase')
        self.assertEqual(study['notes'][0]['highlight_id'],mark['id'])
        self.request('highlights',{**anchor,'id':mark['id'],'color':None})
        study=self.request('study')[1]
        self.assertEqual(study['highlights'],[])
        self.assertEqual(study['notes'][0]['id'],note['id'])
        self.assertIsNone(study['notes'][0]['highlight_id'])

    def test_palette_eraser_and_undo_http_flow(self):
        c=self.request('chapter?book=Example&chapter=1')[1]
        anchor=dict(resource='NASB95',book='Example',chapter=1,start=1,end=1,
                    start_offset=0,end_offset=12,source_hash=c['hash'])
        status,preset=self.request('styles',dict(name='Test theme',palette='Test palette',color='brown',style='brackets'))
        self.assertEqual(status,200)
        self.assertEqual(len(self.request('study')[1]['presets']),1)
        status,mark=self.request('highlights',{**anchor,'preset_id':preset['id'],'color':'brown'})
        self.assertEqual(status,200)
        status,action=self.request('highlight-erase',{**anchor,'start_offset':3,'end_offset':8})
        self.assertEqual(status,200)
        self.assertEqual(len(self.request('study')[1]['highlights']),2)
        status,_=self.request('highlight-undo',{'id':action['action_id']})
        self.assertEqual(status,200)
        self.assertEqual(self.request('study')[1]['highlights'][0]['id'],mark['id'])
        self.assertEqual(self.request('highlight-undo',{'id':action['action_id']})[0],400)
        self.request('style-remove',{'id':preset['id']})
        self.assertEqual(self.request('study')[1]['presets'],[])
        self.assertEqual(len(self.request('study')[1]['highlights']),1)

    def test_notebooks_tags_bookmarks_and_recent_http_flow(self):
        c=self.request('chapter?book=Example&chapter=1')[1]
        anchor=dict(resource='NASB95',book='Example',chapter=1,start=1,end=1,source_hash=c['hash'])
        self.assertEqual(self.request('health')[1]['schema'],SCHEMA_VERSION)
        status,book=self.request('notebooks',{'name':'Romans study'})
        self.assertEqual(status,200)
        self.assertEqual(self.request('notebooks',{'name':'romans STUDY'})[0],400)
        status,note=self.request('notes',{**anchor,'body':'Filed note','notebook_id':book['id'],'tags':['hope']})
        self.assertEqual(status,200)
        status,mark=self.request('highlights',{**anchor,'color':'blue','notebook_id':book['id']})
        self.assertEqual(status,200)
        status,_=self.request('organize',{'items':[{'type':'highlight','id':mark['id']}],'add_tags':['hope','joy']})
        self.assertEqual(status,200)
        study=self.request('study')[1]
        self.assertEqual(study['notes'][0]['notebook_id'],book['id'])
        self.assertEqual(len(study['highlights'][0]['tag_ids']),2)
        self.assertEqual([t['name'] for t in study['tags']],['hope','joy'])
        archived=(self.root/'data/Archive/Notes'/f"{note['id']}.md").read_text()
        self.assertIn('notebook: "Romans study"',archived)
        status,result=self.request('notebook-remove',{'id':book['id']})
        self.assertEqual((status,result['items']),(200,2))
        study=self.request('study')[1]
        self.assertIsNone(study['notes'][0]['notebook_id'])
        self.assertEqual(study['notes'][0]['body'],'Filed note')
        self.assertEqual(self.request('notebook-restore',{'id':book['id']})[0],200)
        self.assertEqual(self.request('study')[1]['notes'][0]['notebook_id'],book['id'])
        status,bookmark=self.request('bookmarks',{'book':'Example','chapter':1,'start':2,'end':2})
        self.assertEqual(status,200)
        self.assertEqual(self.request('bookmarks',{'book':'Example','chapter':1,'start':5})[0],400)
        archive=self.root/'data/Archive/study.json'
        stamp=archive.stat().st_mtime_ns
        status,visit=self.request('visit',{'book':'Example','chapter':1,'verse':2})
        self.assertEqual((status,visit['recent'][0]['verse']),(200,2))
        self.assertEqual(archive.stat().st_mtime_ns,stamp)
        export=self.request('export')[1]
        self.assertEqual(export['bookmarks'][0]['id'],bookmark['id'])
        self.assertNotIn('recent',export)
        self.assertEqual(self.request('bookmark-remove',{'id':bookmark['id']})[0],200)
        self.assertEqual(self.request('study')[1]['bookmarks'],[])
        self.assertEqual(self.request('note-state',{'id':'missing'})[0],400)
        self.assertEqual(self.request('organize',[])[0],400)

    def test_study_document_is_read_only(self):
        c=self.request('chapter?book=Example&chapter=1')[1]
        anchor=dict(resource='NASB95',book='Example',chapter=1,start=1,end=1,source_hash=c['hash'])
        status,note=self.request('notes',{**anchor,'body':'For the study document'})
        archive=self.root/'data/Archive/study.json'
        stamp=archive.stat().st_mtime_ns
        status,doc=self.request('document',{'items':[{'type':'note','id':note['id']}],'title':'Handout'})
        self.assertEqual(status,200)
        self.assertTrue(doc['markdown'].startswith('# Handout'))
        self.assertEqual(doc['filename'],'Handout.md')
        self.assertEqual(archive.stat().st_mtime_ns,stamp)
        self.assertEqual(self.request('document',{'items':[{'type':'note','id':'gone'}]})[0],400)

    def test_drafts_are_reviewed_through_the_app(self):
        from server.store import connect
        from server.drafts import propose_note
        c=self.request('chapter?book=Example&chapter=1')[1]
        db=connect(self.root/'data')
        try:
            draft=propose_note(db,dict(resource='NASB95',book='Example',chapter=1,start=2,end=2,source_hash=c['hash'],
                                       body='Proposed by Claude',model='claude-test',request='Draft a note'))
        finally:
            db.close()
        study=self.request('study')[1]
        self.assertEqual([(d['id'],d['status']) for d in study['drafts']],[(draft['id'],'pending')])
        self.assertEqual(study['notes'],[])
        self.assertEqual(self.request('draft-dismiss',{'id':draft['id']})[0],200)
        self.assertEqual(self.request('draft-accept',{'id':draft['id']})[0],400)
        self.request('draft-dismiss',{'id':draft['id'],'restore':True})
        status,note=self.request('draft-accept',{'id':draft['id']})
        self.assertEqual(status,200)
        history=self.request('history?id='+note['id'])[1]
        self.assertEqual((history[0]['draft_id'],history[0]['draft_model'],history[0]['draft_edited']),(draft['id'],'claude-test',0))
        self.assertEqual(self.request('study')[1]['notes'][0]['revision_draft'],draft['id'])

    def test_chapter_words_without_word_data(self):
        # Before the STEPBible files are loaded the reader is told so, rather than given an error.
        self.assertEqual(self.request('chapter-words?book=Example&chapter=1'),(200,{'installed':False,'verses':[]}))
        self.assertEqual(self.request('greek-lexicon'),(200,{'installed':False,'entries':[],'forms':[]}))

    def test_no_cross_origin_or_untrusted_host(self):
        self.assertEqual(self.request('library',headers={'Origin':'https://example.com'})[0],403)
        self.assertEqual(self.request('library',headers={'Host':'attacker.example'})[0],403)
        self.assertEqual(self.request('notes',{},headers={'Content-Type':'application/json'})[0],403)

    def test_search_and_validation(self):
        self.assertEqual(self.request('search?q=grace')[1]['total'],2)
        self.assertEqual(self.request('notes',{'body':''})[0],400)
        self.assertEqual(self.request('chapter?book=Unknown&chapter=1')[0],400)

    def test_concurrent_export_and_writes_under_threading_server_always_restore(self):
        from http.server import ThreadingHTTPServer
        from server.store import connect, restore_study
        data_home = self.root / 'threaded_data'
        source_dir = self.root / 'source'
        db = connect(data_home)
        try:
            import_source(db, source_dir)
        finally:
            db.close()
        srv = ThreadingHTTPServer(('127.0.0.1', 0), Handler)
        srv.data_home = data_home
        port = srv.server_address[1]
        t = threading.Thread(target=srv.serve_forever, daemon=True)
        t.start()
        try:
            def call(path, body=None):
                headers = {'Host': f'127.0.0.1:{port}'}
                data = None
                if body is not None:
                    data = json.dumps(body).encode()
                    headers.update({'Content-Type': 'application/json', 'X-Words-Of-Life': '1'})
                req = urllib.request.Request(f'http://127.0.0.1:{port}/api/{path}', data=data, headers=headers)
                with urllib.request.urlopen(req) as resp:
                    return resp.status, json.loads(resp.read())

            chapter_hash = call('chapter?book=Example&chapter=1')[1]['hash']
            anchor = dict(resource='NASB95', book='Example', chapter=1, start=1, end=1, source_hash=chapter_hash)
            errors = []
            stop = threading.Event()
            exports = []

            def writer():
                try:
                    for i in range(15):
                        status, _ = call('notes', {**anchor, 'body': f'Concurrent note {i}'})
                        if status != 200:
                            errors.append(f'write status {status}')
                except Exception as exc:
                    errors.append(f'writer: {exc!r}')
                finally:
                    stop.set()

            def reader():
                try:
                    while not stop.is_set() or len(exports) < 5:
                        status, payload = call('export')
                        if status != 200:
                            errors.append(f'export status {status}')
                        exports.append(payload)
                        if len(exports) >= 25 and stop.is_set():
                            break
                except Exception as exc:
                    errors.append(f'reader: {exc!r}')

            wt = threading.Thread(target=writer)
            rt = threading.Thread(target=reader)
            wt.start(); rt.start()
            wt.join(timeout=15); rt.join(timeout=15)
            self.assertEqual(errors, [])
            self.assertGreaterEqual(len(exports), 5)

            for i, payload in enumerate(exports):
                check_home = self.root / f'restore_check_{i}'
                rdb = connect(check_home)
                try:
                    import_source(rdb, source_dir)
                    restore_study(rdb, payload)
                finally:
                    rdb.close()
        finally:
            srv.shutdown()
            srv.server_close()


if __name__=='__main__':
    unittest.main()
