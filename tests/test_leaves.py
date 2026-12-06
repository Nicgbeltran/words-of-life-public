import json
import tempfile
import unittest
from pathlib import Path
from server import native


class LeavesTests(unittest.TestCase):
    def test_frozen_coverage_explicitly_recognizes_proof_and_native_copy_rows(self):
        from copy import deepcopy
        from server import leaves
        data=self.completed_fixture()
        snapshots,_,_=leaves._move_snapshots(data['writing_pieces'])
        base=next(p for p in data['writing_pieces'] if p.get('page_id'))
        proof=dict(base,elements=[],replaces={'copied':['source']},place_id='leaf/'+leaves._uid(['n']))
        proof.pop('page_geometry')
        proof['id']=leaves._uid(['leaf-copy-proof','n',base['page_id'],leaves._canonical_json(proof['replaces'])])
        self.assertTrue(leaves._accepted_piece(proof,snapshots))
        proof['id']='unrecognized-proof'
        self.assertFalse(leaves._accepted_piece(proof,snapshots))
        copy=deepcopy(base);copy['place_id']='leaf/'+leaves._uid(['n'])
        copy.update(id='10000000-0000-0000-0000-000000000001',page_id='20000000-0000-0000-0000-000000000001')
        self.assertTrue(leaves._accepted_piece(copy,snapshots))
        copy['id']='unknown-migration'
        self.assertFalse(leaves._accepted_piece(copy,snapshots))

    def test_competing_sermon_moves_reject_unmapped_pages_in_both_orders_and_archive_restore(self):
        from copy import deepcopy
        from server import leaves
        x,y=[f'00000000-0000-0000-0000-{i:012d}' for i in (1,2)]
        note,session='competing-page','competing-sermon'
        place='leaf/'+leaves._uid([session])
        def link(d): return f'Words\n\n![Handwritten note](drawing:{d})'
        drawings={d:dict(v=1,width=w,height=500,paper='grid',strokes=[dict(tool='pen',color='ink',size=4,points=[[v,40,.5],[v+50,60,.7]])])
                  for d,v,w in ((x,1200,1300),(y,200,2600))}
        rows=[dict(id=r,note_id=note,parent=p,body=b,created_at=f'2026-01-01T00:00:0{i}Z')
              for i,(r,p,b) in enumerate((('empty',None,'Words'),('x','empty',link(x)),('y','empty',link(y)),('yx','y',link(x))),1)]
        def moved(sibling):
            own=[r for r in rows if sibling or r['id']!='x']
            roots={x:x if sibling else y,y:y}
            pieces=[]; pages={}; geometries={}
            for r in own:
                refs=leaves.LINK.findall(r['body']); pages[r['id']]=[roots[d] for d in refs]
                geometries[r['id']]={}
                for d in refs:
                    root=roots[d]; values=list(leaves._legacy_elements(drawings[d],note,root))
                    geometry={k:drawings[d][k] for k in ('width','height','paper')}
                    geometries[r['id']][root]=geometry
                    pieces.append(dict(id=leaves._uid(['leaf-piece',note,r['id'],root,*sorted(e['id'] for e in values)]),
                        note_id=note,session_id=session,place_id=place,place_kind='leaf',space='drawing-1000',
                        page_id=leaves._stored_page(note,root,True),source_record_id='leaf-revision/'+r['id'],
                        created_at=r['created_at'],elements=values,page_geometry=geometry))
            snapshot=dict(revisions={r['id']:leaves._uid([r['body'],*([r['parent']] if r['parent'] else [])]) for r in own},
                roots=roots,requiredPieces=[p['id'] for p in pieces],pages=pages,geometries=geometries,head='yx',firstPages={})
            marker=self.completion_marker(note,snapshot,place); marker['session_id']=session; pieces.append(marker)
            old=next(leaves._legacy_elements(drawings[y],note,y))['id']
            change=dict(id=leaves._uid(['leaf-drop',note,'yx',old]),place_id=place,action='remove',element_ids=[old],source_record_id='leaf-revision/yx')
            return dict(schema_version=8,notes=[],revisions=[],highlights=[],writing_leaves=[dict(id=place,session_id=session,resource='NASB95',book='',chapter=0,after_verse=0)],
                writing_pieces=pieces,writing_changes=[change],drawings=[],
                sermon_study=dict(sermons=[dict(id=session)],notes=[dict(id=note,resource='session:'+session,revision='yx')],revisions=own))
        expected=[dict(id=leaves._stored_page(note,y,True),width=1300,height=500,paper='grid',
                       elements=list(leaves._legacy_elements(drawings[x],note,y)),bounds=[1198,38,1252,62])]
        for loser_first in (False,True):
            with self.subTest(loser_first=loser_first):
                data,peer=moved(loser_first),moved(not loser_first)
                for key in ('writing_pieces','writing_changes'): data[key]+=deepcopy(peer[key])
                data['sermon_study']['revisions']=deepcopy(rows)
                live=lambda r:[p for row in r for p in row['pages'] if not p.get('legacy')]
                with self.subTest(stage='live'):
                    self.assertEqual(live(leaves.project(data,session=session)),expected)
                # Restore the actual native archive/cache path without any legacy Drawing assets.
                with tempfile.TemporaryDirectory() as folder:
                    folder=Path(folder); archive=folder/'study.json'; archive.write_text(json.dumps(data))
                    source=folder/'source'; source.mkdir()
                    from tests.test_store import SOURCE
                    (source/'Example 01.md').write_text(SOURCE)
                    home=native.native_home(archive=archive,cache=folder/'cache',source=source,inbox=folder/'inbox',reference=folder/'reference',library=folder/'Library.sqlite')
                    self.assertEqual(live(leaves.read(home,session=session)),expected)
                    stored=json.loads((home/leaves.FILE).read_text())
                    self.assertEqual(stored['writing_pieces'],data['writing_pieces'])

    def test_piece_dates_compare_fractional_precision_and_timezones_without_rounding(self):
        from server.leaves import time_key
        self.assertEqual(time_key('2026-10-05T10:01:00.123Z'), time_key('2026-10-05T10:01:00.123000000Z'))
        self.assertEqual(time_key('2026-10-05T10:01:00.123456789Z'), time_key('2026-10-05T03:01:00.123456789-07:00'))
        self.assertLess(time_key('2026-10-05T10:01:00.123456788Z'), time_key('2026-10-05T10:01:00.123456789Z'))
        self.assertLess(time_key('1'), time_key('2'), 'legacy opaque stamps retain their order')

    def completion_marker(self, note, snapshot, place):
        from server import leaves
        return dict(id=leaves._uid(['leaf-moved', note, leaves._canonical_json(snapshot)]),
                    note_id=note, place_id=place, place_kind='leaf', space='drawing-1000',
                    elements=[], source_record_id='leaf-moved/'+note, leaf_move_raw=json.dumps(snapshot))

    def frozen_marker(self, note, revisions, pieces, roots, place):
        """Explicit first-move fixture coverage; callers supply its frozen revision prefix."""
        from server import leaves
        own = [r for r in revisions if r['note_id'] == note]
        pages = {r['id']: [roots[d] for d in leaves.LINK.findall(r.get('body', ''))] for r in own}
        geometry = {p['page_id']: p['page_geometry'] for p in pieces
                    if p.get('note_id') == note and p.get('page_id') and p.get('page_geometry')}
        required = [p['id'] for p in pieces if p.get('note_id') == note and p.get('page_id')
                    and (p.get('source_record_id') or '').startswith('leaf-revision/')
                    and p['id'] == leaves._uid(['leaf-piece', note, p['source_record_id'][14:], p['page_id'],
                                               *sorted(e['id'] for e in p.get('elements', []))])]
        snapshot = dict(revisions={r['id']: leaves._uid([r.get('body', ''), *sorted(p for p in [r.get('parent'), *r.get('merges', [])] if p)]) for r in own},
                        roots=roots, requiredPieces=sorted(required), pages=pages,
                        geometries={r['id']: geometry for r in own}, head=own[-1]['id'] if own else None,
                        firstPages={d:r['id'] for r in own if not r.get('parent') and not r.get('merges') for d in leaves.LINK.findall(r.get('body', ''))})
        return self.completion_marker(note, snapshot, place)

    def test_only_current_snapshot_addresses_and_complete_coverage_finish_a_move(self):
        from server import leaves
        data = self.completed_fixture()
        marker = data['writing_pieces'][-1]
        snapshot = json.loads(marker['leaf_move_raw'])
        marker['id'] = leaves._uid(['leaf-moved', 'n', leaves._canonical_json(snapshot)])
        self.assertEqual(leaves._move_snapshots([marker])[1], {'n'})
        marker['id'] = leaves._uid(['leaf-moved', 'n'])
        self.assertEqual(leaves._move_snapshots([marker]), ({}, set(), []))
        del snapshot['firstPages']
        marker['leaf_move_raw'] = json.dumps(snapshot)
        marker['id'] = leaves._uid(['leaf-moved', 'n', leaves._canonical_json(snapshot)])
        self.assertEqual(leaves._move_snapshots([marker]), ({}, set(), []))
        del marker['leaf_move_raw']
        self.assertEqual(leaves._move_snapshots([marker]), ({}, set(), []))

    def completed_fixture(self, note='n', cutoff=1, alternate=False):
        from server import leaves
        def uid(parts): return leaves.hashlib.sha256(chr(1).join(parts).encode()).hexdigest()
        roots = [f'00000000-0000-0000-0000-{i:012d}' for i in (1,2,3)]
        def drawing(xs, width): return dict(v=1,width=width,height=500,paper='grid',strokes=[dict(tool='pen',color='ink',size=4,points=[[x,40,.5],[x+50,60,.7]]) for x in xs])
        values = [drawing([10,200],1300),drawing([200,700],2600),drawing([10,700],3900)]
        if alternate:
            roots.reverse();values.reverse()
        prefix = 'alternate' if alternate else note
        revisions = [dict(id=prefix+f'-r{i}',note_id=note,parent=prefix+f'-r{i-1}' if i>1 else None,body=f'![Handwritten note](drawing:{root})',created_at=f'2026-01-01T00:00:0{i}Z') for i,root in enumerate(roots,1)]
        elements = [list(leaves._legacy_elements(d,note,roots[0])) for d in values]
        pieces, changes, seen, previous, drops = [], [], set(), set(), {}
        place = 'leaf-'+note
        for r,d,es in zip(revisions[:cutoff],values,elements):
            ids = {e['id'] for e in es}; added = [e for e in es if e['id'] not in seen]
            pieces.append(dict(id=uid(['leaf-piece',note,r['id'],roots[0]]+sorted(e['id'] for e in added)),note_id=note,place_id=place,place_kind='leaf',space='drawing-1000',page_id=roots[0],source_record_id='leaf-revision/'+r['id'],created_at=r['created_at'],elements=added,page_geometry={k:d[k] for k in ('width','height','paper')}))
            for e in previous-ids:
                change=dict(id=uid(['leaf-drop',note,r['id'],e]),place_id=place,action='remove',element_ids=[e],source_record_id='leaf-revision/'+r['id']); changes.append(change);drops[e]=change['id']
            for e in ids & seen-previous:
                changes.append(dict(id=uid(['leaf-return',note,r['id'],drops[e]]),place_id=place,action='restore',undoes=drops[e],source_record_id='leaf-revision/'+r['id']))
            previous=ids;seen.update(ids)
        snapshot = dict(revisions={r['id']:uid([r['body']]+([r['parent']] if r['parent'] else [])) for r in revisions[:cutoff]},roots={r:roots[0] for r in roots[:cutoff]},requiredPieces=[p['id'] for p in pieces],pages={r['id']:[roots[0]] for r in revisions[:cutoff]},geometries={r['id']:{roots[0]:{k:d[k] for k in ('width','height','paper')}} for r,d in zip(revisions[:cutoff],values)},head=revisions[cutoff-1]['id'],firstPages={roots[0]:revisions[0]['id']})
        pieces.append(self.completion_marker(note,snapshot,place))
        return dict(notes=[dict(id=note,revision=revisions[cutoff-1]['id'])],revisions=revisions[:cutoff],drawings=[dict(id=r,data=d) for r,d in zip(roots,values)],writing_leaves=[dict(id=place,note_id=note,resource='NASB95',book='Example',chapter=1,after_verse=1)],writing_pieces=pieces,writing_changes=changes)

    def sermon_fixture(self, cutoffs):
        from copy import deepcopy
        from server import leaves
        session = 'session-one'
        place = 'leaf/' + leaves._uid([session])
        combined = dict(writing_leaves=[dict(id=place,session_id=session,resource='NASB95',book='',chapter=0,after_verse=0)],
                        writing_pieces=[],writing_changes=[],drawings=[],sermon_study=dict(sermons=[dict(id=session)],notes=[],revisions=[]))
        for note,cutoff in cutoffs.items():
            data = deepcopy(self.completed_fixture(note,cutoff))
            for n in data['notes']: n['resource']='session:'+session
            for p in data['writing_pieces']:
                p['session_id']=session; p['place_id']=place
                if p.get('page_id'): p['page_id']=leaves._stored_page(note,p['page_id'],True)
            for c in data['writing_changes']: c['place_id']=place
            for key in ('writing_pieces','writing_changes','drawings'): combined[key]+=data[key]
            for key in ('notes','revisions'): combined['sermon_study'][key]+=data[key]
        return combined

    def test_migrated_sermon_page_is_not_projected_onto_an_unrelated_verse_leaf(self):
        from server import leaves
        data=self.sermon_fixture({'legacy':1})
        unplaced=data['writing_leaves'][0]['id']
        verse='leaf/'+leaves._uid(['session-one','NASB95','Example','1','2'])
        data['writing_leaves'].append(dict(id=verse,session_id='session-one',resource='NASB95',book='Example',chapter=1,after_verse=2))
        stroke=dict(id='verse-stroke',kind='stroke',body=dict(tool='pen',color='blue',size=8,points=[[100,150,.5],[200,170,.7]]))
        data['writing_pieces'].append(dict(id='verse-piece',place_id=verse,place_kind='leaf',space='drawing-1000',session_id='session-one',page_id='drop-two',elements=[stroke],page_geometry=dict(width=1000,height=500,paper='lined')))
        rows=leaves.project(data,session='session-one')
        self.assertEqual(sum(len(row['pages']) for row in rows),2)
        by_id={row['id']:row for row in rows}
        self.assertEqual(len(by_id[unplaced]['pages']),1)
        self.assertEqual([p['id'] for p in by_id[verse]['pages']],['drop-two'])
        page=by_id[verse]['pages'][0]
        self.assertEqual(page['width'],1000);self.assertEqual(page['bounds'],[96,146,204,174])

    def test_sermon_snapshots_elect_per_note_and_keep_each_contributors_removals(self):
        from copy import deepcopy
        from server import leaves
        original=self.sermon_fixture({'a':2,'b':2})
        expected=[p for p in leaves.project(original,session='session-one')[0]['pages'] if not p.get('legacy')]
        self.assertEqual([p['width'] for p in expected],[2600,2600])
        self.assertEqual([len(p['elements']) for p in expected],[2,2])
        for reverse in (False,True):
            data=deepcopy(original);loser=self.sermon_fixture({'a':3,'b':3})
            for key in ('writing_pieces','writing_changes'): data[key]+=loser[key]
            data['sermon_study']['revisions']+=loser['sermon_study']['revisions']
            if reverse:
                for key in ('writing_pieces','writing_changes'): data[key].reverse()
            row=leaves.project(data,session='session-one')[0]
            self.assertEqual([p for p in row['pages'] if not p.get('legacy')],expected)
            self.assertTrue(row.get('older_device'))
            data['drawings']=[]
            self.assertEqual([p for p in leaves.project(data,session='session-one')[0]['pages'] if not p.get('legacy')],expected)

    def test_sermon_scroll_keeps_later_legacy_drawings_outside_its_live_stretches(self):
        from server import leaves,sermon_scroll
        data=self.sermon_fixture({'a':1})
        data['sermon_study']['revisions']+=self.sermon_fixture({'a':3})['sermon_study']['revisions'][1:]
        with tempfile.TemporaryDirectory() as folder:
            (Path(folder)/leaves.FILE).write_text(json.dumps(data))
            row=sermon_scroll.read(folder,dict(id='session-one'))
        pages=[p for stretch in row['stretches'] for p in stretch['pages']]
        self.assertEqual(len(pages),1)
        self.assertEqual(pages[0]['width'],1300)
        self.assertEqual(pages[0]['bounds'],[8.0,38.0,252.0,62.0])
        self.assertFalse(pages[0].get('legacy'))

    def test_trashed_sermon_contributor_keeps_native_geometry_and_copied_erase_ancestry(self):
        from copy import deepcopy
        from server import leaves
        data=self.sermon_fixture({'a':1,'b':1})
        a=next(p for p in data['writing_pieces'] if p.get('note_id')=='a' and p.get('page_id'))
        b=next(p for p in data['writing_pieces'] if p.get('note_id')=='b' and p.get('page_id'))
        moved=deepcopy(a['elements'][0]);moved['id']='native-moved';moved['body']['points']=[[1100,40,.5],[1150,60,.7]]
        native=dict(id='native-free',kind='stroke',body=dict(tool='pen',color='red',size=8,points=[[1200,100,.5],[1250,120,.7]]))
        data['writing_pieces'].append(dict(id='native-touchup',place_id=a['place_id'],place_kind='leaf',space='drawing-1000',session_id='session-one',page_id=a['page_id'],elements=[moved,native],replaces={moved['id']:[a['elements'][0]['id']]},created_at='2026-01-02T00:00:00Z'))
        data['writing_changes'].append(dict(id='foreign-erase',place_id=b['place_id'],action='remove',element_ids=[b['elements'][0]['id']]))
        next(n for n in data['sermon_study']['notes'] if n['id']=='a')['deleted_at']='2026-01-03T00:00:00Z'
        row=leaves.project(data,session='session-one')[0]
        page=next(p for p in row['pages'] if p['id']==a['page_id'])
        self.assertEqual([e['id'] for e in page['elements']],['native-free'])
        self.assertEqual(page['width'],1300);self.assertEqual(page['paper'],'grid')
        self.assertEqual(page['bounds'],[1196.0,96.0,1254.0,124.0])

    def test_sermon_completed_page_never_replays_a_later_old_device_drawing(self):
        from server import leaves
        data=self.sermon_fixture({'a':1})
        expected=leaves.project(data,session='session-one')[0]['pages'][0]
        later=self.sermon_fixture({'a':3})['sermon_study']['revisions'][1:]
        data['sermon_study']['revisions']+=later
        row=leaves.project(data,session='session-one')[0]
        self.assertEqual(row['pages'][0],expected)
        self.assertTrue(row.get('older_device'))
        self.assertEqual(len([p for p in row['pages'] if p.get('legacy')]),1)
        self.assertEqual(row['pages'][-1]['width'],3900)
        self.assertEqual(row['pages'][-1]['bounds'],[8.0,38.0,752.0,62.0])

    def test_competing_first_moves_elect_the_same_coverage_and_ignore_losing_ink_changes_and_geometry(self):
        from copy import deepcopy
        from itertools import permutations
        from server import leaves
        for cutoff in (1,2):
            original=self.completed_fixture(cutoff=cutoff);loser=self.completed_fixture(cutoff=3)
            expected=leaves.project(original)[0]['pages'][0]
            for order in permutations(('pieces','changes','revisions')):
                left,right=deepcopy(original),deepcopy(loser)
                for event in order:
                    key='writing_'+event if event!='revisions' else event
                    left[key].extend(deepcopy(loser[key]));right[key].extend(deepcopy(original[key]))
                    self.assertEqual(leaves.project(left)[0]['pages'][0],expected,(cutoff,order,event))
                    if event=='pieces' or len(right['writing_pieces'])>len(loser['writing_pieces']):
                        self.assertEqual(leaves.project(right)[0]['pages'][0],expected,(cutoff,order,event))
                for data in (left,right):
                    row=leaves.project(data)[0]
                    self.assertTrue(row.get('older_device'));self.assertEqual(row['pages'][0],expected)
                    with tempfile.TemporaryDirectory() as folder:
                        native.write_book_study(Path(folder),data)
                        self.assertEqual(leaves.read(Path(folder)),[row])

        # Equal-size incomparable coverage ties by canonical snapshot address.
        for reverse in (False,True):
            a,b=self.completed_fixture(),self.completed_fixture(alternate=True)
            expected=leaves.project(a if a['writing_pieces'][-1]['id']<b['writing_pieces'][-1]['id'] else b)[0]['pages'][0]
            a['writing_pieces']+=b['writing_pieces'];a['revisions']+=b['revisions']
            if reverse: a['writing_pieces'].reverse();a['revisions'].reverse()
            row=leaves.project(a)[0]
            self.assertEqual([p for p in row['pages'] if not p.get('legacy')],[expected])
            self.assertTrue(row.get('older_device'))

    def test_copy_first_gets_ancestry_from_completed_snapshots_without_legacy_assets(self):
        from server import leaves
        copy=self.completed_fixture('copy');source=self.completed_fixture('source',cutoff=3,alternate=True)
        seed=copy['writing_pieces'][0]['elements'][0];foreign=source['writing_pieces'][0]['elements'][0]
        moved=dict(id='moved',kind='stroke',body=dict(seed['body'],points=[[1100,40,.5],[1150,60,.7]]))
        copy['writing_pieces'].append(dict(id='N3',note_id='copy',place_id='leaf-copy',place_kind='leaf',space='drawing-1000',page_id=copy['writing_pieces'][0]['page_id'],elements=[moved],replaces={'moved':[seed['id']]}))
        copy['writing_changes']=[dict(id='lasso',action='remove',place_id='leaf-copy',element_ids=[seed['id']],by_piece='N3')]
        self.assertEqual(len(leaves.project(copy)[0]['pages'][0]['elements']),2)
        copy['writing_pieces']+=source['writing_pieces']
        copy['writing_changes'].append(dict(id='erase',action='remove',place_id='leaf-source',element_ids=[foreign['id']]))
        copy['drawings']=[];copy['revisions']=[]
        row=leaves.project(copy)[0];page=row['pages'][0]
        self.assertEqual([e['body']['points'][0][0] for e in page['elements']],[200])
        self.assertEqual(page['width'],1300);self.assertEqual(page['bounds'],[198,38,252,62])
        earlier=self.completed_fixture('source',alternate=True)
        copy['writing_pieces'].append(earlier['writing_pieces'][-1])
        self.assertEqual(leaves.project(copy)[0]['pages'][0],page,'earlier source coverage cannot revoke retained copy evidence')
        with tempfile.TemporaryDirectory() as folder:
            native.write_book_study(Path(folder),copy)
            self.assertEqual(leaves.read(Path(folder)),[row])

    def test_completed_leaf_reads_durable_ink_before_its_original_drawing_and_revision(self):
        from server import leaves
        data=self.completed_fixture();expected=leaves.project(data)[0]['pages'][0]
        data['drawings']=[];data['revisions']=[dict(id='typed',note_id='n',parent='n-r1',body='N3 words',leaf_version=1)]
        row=leaves.project(data)[0]
        self.assertFalse(row['held']);self.assertFalse(row['older_device'])
        self.assertEqual(row['pages'],[expected])
        self.assertEqual(row['pages'][0]['bounds'],[8,38,252,62]);self.assertEqual(row['pages'][0]['width'],1300)

    def test_completed_leaf_never_replays_later_legacy_edits_and_lists_older_device_page(self):
        from copy import deepcopy
        from unittest.mock import patch
        from server import leaves
        root, fresh = [f'00000000-0000-0000-0000-{i:012d}' for i in (1,2)]
        def uid(parts): return leaves.hashlib.sha256(chr(1).join(parts).encode()).hexdigest()
        def link(page): return f'![Handwritten note](drawing:{page})'
        def drawing(xs,width=1300): return dict(v=1,width=width,height=700,paper='grid',strokes=[dict(tool='pen',color='ink',size=4,points=[[x,10,.5],[x+40,60,.6]]) for x in xs])
        original=drawing([100]); legacy=drawing([100,900],2600)
        seed=list(leaves._legacy_elements(original,'n',root)); live=dict(id='N3',kind='stroke',body=drawing([500])['strokes'][0])
        geometry=dict(width=1300,height=700,paper='grid')
        snapshot=dict(revisions={'r1':uid([link(root)])},roots={root:root},requiredPieces=[uid(['leaf-piece','n','r1',root]+sorted(e['id'] for e in seed))],pages={'r1':[root]},geometries={'r1':{root:geometry}},head='r1',firstPages={root:'r1'})
        def piece(id,elements): return dict(id=uid(['leaf-piece','n','r1',root]+sorted(e['id'] for e in elements)) if id=='migrated' else id,note_id='n',place_id='leaf',place_kind='leaf',space='drawing-1000',page_id=root,elements=elements,page_geometry=geometry,source_record_id='leaf-revision/r1' if id=='migrated' else None)
        data=dict(notes=[dict(id='n',revision='r1')],revisions=[dict(id='r1',note_id='n',body=link(root))],drawings=[dict(id=root,data=original),dict(id=fresh,data=legacy)],
                  writing_leaves=[dict(id='leaf',note_id='n',resource='NASB95',book='Example',chapter=1,after_verse=1)],
                  writing_pieces=[piece('migrated',seed),piece('live',[live]),self.completion_marker('n',snapshot,'leaf')],
                  writing_changes=[dict(id='erase',place_id='leaf',action='remove',element_ids=[seed[0]['id']])])
        baseline=leaves.project(data)[0]
        self.assertFalse(baseline.get('older_device',False)); self.assertEqual(len(baseline['pages']),1)
        for body in [link(fresh),'Deleted',link(root),link(fresh)]:
            edited=deepcopy(data); edited['notes'][0]['revision']='r2'
            edited['revisions'].append(dict(id='r2',note_id='n',parent='r1',body=body))
            with patch.object(leaves,'_history',side_effect=AssertionError('completed leaves must never replay')):
                row=leaves.project(edited)[0]
            self.assertTrue(row.get('older_device')); self.assertEqual(row['pages'][0],baseline['pages'][0])
            pending=[p for p in row['pages'] if p.get('legacy')]
            self.assertEqual(len(pending),1 if 'drawing:' in body else 0)
            if fresh in body:
                self.assertEqual([e['body'] for e in pending[0]['elements']],legacy['strokes'])
                self.assertEqual(pending[0]['width'],2600); self.assertEqual(pending[0]['bounds'],[98,8,942,62])
            with tempfile.TemporaryDirectory() as folder:
                native.write_book_study(Path(folder),edited)
                self.assertEqual(leaves.read(Path(folder)),row and [row])

    def test_first_move_proof_seed_and_completion_do_not_cover_missing_real_ink(self):
        from server import leaves
        root='00000000-0000-0000-0000-000000000001'
        drawing=dict(v=1,width=1300,height=700,paper='grid',strokes=[dict(tool='pen',color='ink',size=4,points=[[x,10,.5],[x+40,60,.6]]) for x in (100,900)])
        values=list(leaves._legacy_elements(drawing,'n',root))
        def uid(parts): return leaves.hashlib.sha256(chr(1).join(parts).encode()).hexdigest()
        body=f'![Handwritten note](drawing:{root})'
        snapshot=dict(revisions={'r':uid([body])},roots={root:root},requiredPieces=[uid(['leaf-piece','n','r',root,values[1]['id']])],pages={'r':[root]},geometries={'r':{root:dict(width=1300,height=700,paper='grid')}},head='r',firstPages={root:'r'})
        data=dict(notes=[dict(id='n',revision='r')],revisions=[dict(id='r',note_id='n',body=body)],drawings=[dict(id=root,data=drawing)],writing_changes=[],
                  writing_leaves=[dict(id='leaf',note_id='n',resource='NASB95',book='Example',chapter=1,after_verse=1)],
                  writing_pieces=[self.completion_marker('n',snapshot,'leaf'),
                    dict(id='proof',place_id='leaf',place_kind='leaf',space='drawing-1000',page_id=root,note_id='n',elements=[],replaces={values[0]['id']:['foreign']},source_record_id='leaf-revision/r'),
                    dict(id='seed',place_id='leaf',place_kind='leaf',space='drawing-1000',note_id='n',elements=values,source_record_id='leaf-copy-seed/n')])
        row=leaves.project(data)[0]; raw=[p for p in row['pages'] if p.get('legacy')]
        self.assertEqual(len(raw),1)
        self.assertEqual([e['body'] for e in raw[0]['elements']],drawing['strokes'])
        self.assertEqual(raw[0]['width'],1300); self.assertEqual(raw[0]['bounds'],[98,8,942,62])
        self.assertFalse(row.get('older_device',False))

    def test_later_tied_legacy_drawing_remains_readable_beside_completed_leaf(self):
        from server import leaves
        roots=[f'00000000-0000-0000-0000-{i:012d}' for i in (1,2,3)]
        def drawing(xs): return dict(v=1,width=1300,height=700,paper='grid',strokes=[dict(tool='pen',color='ink',size=4,points=[[x,10,.5],[x+40,60,.6]]) for x in xs])
        def link(uid): return f'![Handwritten note](drawing:{uid})'
        a,b,c=roots
        sa=list(leaves._legacy_elements(drawing([100]),'n',a));sb=list(leaves._legacy_elements(drawing([100]),'n',b))
        live=[dict(id='N3',kind='stroke',body=drawing([500])['strokes'][0])]
        def piece(uid,page,values,step): return dict(id=leaves._uid(['leaf-piece','n',step,page,*sorted(e['id'] for e in values)]) if uid!='live' else uid,
            note_id='n',place_id='leaf',place_kind='leaf',space='drawing-1000',page_id=page,elements=values,
            page_geometry=dict(width=1300,height=700,paper='grid'),source_record_id='leaf-revision/'+step if uid!='live' else None,created_at='2026-01-01T00:00:01Z')
        data=dict(notes=[dict(id='n',revision='r3')],revisions=[dict(id='r1',note_id='n',body=link(a)+'\n\n'+link(b),created_at='2026-01-01T00:00:01Z'),
            dict(id='r2',note_id='n',parent='r1',body='Dropped',created_at='2026-01-01T00:00:02Z'),
            dict(id='r3',note_id='n',parent='r2',body='Reappended '+link(c),created_at='2026-01-01T00:00:03Z')],
            drawings=[dict(id=r,data=drawing([100,900] if r==c else [100])) for r in roots],
            writing_leaves=[dict(id='leaf',note_id='n',resource='NASB95',book='Example',chapter=1,after_verse=1)],
            writing_pieces=[piece('A',a,sa,'r1'),piece('B',b,sb,'r1'),piece('live',a,live,'r2')],
            writing_changes=[dict(id='drop-'+e['id'],place_id='leaf',action='remove',element_ids=[e['id']],source_record_id='leaf-revision/r2') for e in sa+sb])
        data['writing_pieces'].append(self.frozen_marker('n',data['revisions'][:2],data['writing_pieces'],{a:a,b:b},'leaf'))
        for reverse in (False,True):
            if reverse:
                for key in ('revisions','writing_pieces','writing_changes'): data[key].reverse()
            with self.subTest(reverse=reverse),tempfile.TemporaryDirectory() as folder:
                native.write_book_study(Path(folder),data)
                row=leaves.read(Path(folder))[0]
                self.assertFalse(row['held'])
                self.assertEqual([p['id'] for p in row['pages']],[a,c])
                self.assertEqual(row['pages'][0]['elements'],live)
                pending=row['pages'][1];self.assertTrue(pending['legacy'])
                self.assertEqual([e['body'] for e in pending['elements']],drawing([100,900])['strokes'])
                self.assertEqual(pending['bounds'],[98,8,942,62]);self.assertEqual(pending['width'],1300)
                self.assertTrue(all(e['body']['size']*650/pending['width']==2 for e in pending['elements']))

    def test_per_element_migration_archive_keeps_every_cutoff_picture_and_width(self):
        from server import history, leaves
        from tests.n3_leaf_fixture import histories, reference_rows
        total = 0
        for fixture in histories():
            rows, audit = reference_rows(fixture)
            removals = [c for c in rows['writing_changes'] if c['action']=='remove']
            self.assertEqual(len(removals),fixture['target'])
            self.assertTrue(all(len(c['element_ids'])==1 for c in removals))
            self.assertEqual((audit['duplicate_active'],audit['unknown'],audit['copy_excluded']),(0,0,0))
            total += len(removals)
            for revision,drawing in zip(fixture['revisions'],fixture['drawings']):
                cutoff=history.instant(revision['created_at'])+.5
                dated=history.leaf_data(rows,cutoff)
                page=leaves.project(dated)[0]['pages'][0]
                expected=list(leaves._legacy_elements(drawing['data'],fixture['note'],fixture['drawings'][0]['id']))
                self.assertEqual(sorted(page['elements'],key=lambda e:e['id']),sorted(expected,key=lambda e:e['id']))
                self.assertEqual(page['bounds'],leaves._bounds(expected)); self.assertEqual(page['width'],1300)
                self.assertTrue(all(e['body']['size']*650/page['width']==4 for e in expected))
            with tempfile.TemporaryDirectory() as folder:
                native.write_book_study(Path(folder),rows)
                self.assertEqual(leaves.read(Path(folder)),leaves.project(rows))
        self.assertEqual(total,6651)

    def test_per_element_changes_and_revisions_keep_every_two_device_arrival_prefix(self):
        from itertools import permutations
        from copy import deepcopy
        from server import leaves
        roots=[f'00000000-0000-0000-0000-{i:012d}' for i in (1,2,3)]
        def stroke(x): return dict(tool='pen',color='ink',size=4,points=[[x,40,.5],[x+50,60,.7]])
        drawings=[dict(v=1,width=1300,height=500,paper='grid',strokes=[stroke(x) for x in xs]) for xs in ([10,200],[700],[10,700])]
        elements=list(leaves._legacy_elements(drawings[0],'n',roots[0]));s_id,t_id=[e['id'] for e in elements]
        u=list(leaves._legacy_elements(drawings[1],'n',roots[0]))[0]
        def uid(parts): return leaves.hashlib.sha256(chr(1).join(parts).encode()).hexdigest()
        def piece(step,values): return dict(id='piece-'+str(step),place_id='leaf',place_kind='leaf',space='drawing-1000',page_id=roots[0],note_id='n',
            created_at=f'2026-01-01T00:00:0{step}Z',elements=values,page_geometry=dict(width=1300,height=500,paper='grid'))
        revisions=[dict(id='r'+str(i),note_id='n',parent='r'+str(i-1) if i>1 else None,body=f'![Handwritten note](drawing:{r})') for i,r in enumerate(roots,1)]
        drops=[dict(id=uid(['leaf-drop','n','r2',e]),place_id='leaf',action='remove',element_ids=[e],source_record_id='leaf-revision/r2') for e in (s_id,t_id)]
        returning=dict(id=uid(['leaf-return','n','r3',drops[0]['id']]),place_id='leaf',action='restore',undoes=drops[0]['id'],source_record_id='leaf-revision/r3')
        base=dict(notes=[dict(id='n',revision='r1')],revisions=[revisions[0]],drawings=[dict(id=r,data=d) for r,d in zip(roots,drawings)],
                  writing_leaves=[dict(id='leaf',note_id='n',resource='NASB95',book='Example',chapter=1,after_verse=2)],
                  writing_pieces=[piece(1,elements)],writing_changes=[])
        # Both devices receive the SAME accepted full snapshot before its delayed revisions.
        base['writing_pieces'].append(self.frozen_marker('n',revisions,base['writing_pieces']+[piece(2,[u])],dict.fromkeys(roots,roots[0]),'leaf'))
        left=deepcopy(base);left['revisions']=revisions;left['notes'][0]['revision']='r3';left['writing_pieces'].append(piece(2,[u]));left['writing_changes']=drops+[returning]
        for order in permutations(range(5)):
            right=deepcopy(base);received=set()
            for event in order:
                received.add(event)
                if event<3: right['writing_changes'].append((drops+[returning])[event])
                else:
                    right['revisions'].append(revisions[event-2]);right['notes'][0]['revision']='r'+str(max(e-1 for e in received if e>=3))
                    if event==3: right['writing_pieces'].append(piece(2,[u]))
                r2,r3=3 in received,4 in received
                # The first mover's delayed results carry these SAME per-element identities.
                for row in (drops if r2 else [])+([returning] if r2 and r3 else []):
                    if not any(c['id']==row['id'] for c in right['writing_changes']): right['writing_changes'].append(row)
                expected=([stroke(10)] if (0 not in received and not r2) or 2 in received or r2 and r3 else [])
                expected+=([stroke(200)] if 1 not in received and not r2 else [])+([stroke(700)] if r2 else [])
                row=leaves.project(right)[0];self.assertFalse(row['held'],(order,received))
                page=row['pages'][0];self.assertEqual([e['body'] for e in page['elements']],expected,(order,received))
                self.assertEqual(page['bounds'],leaves._bounds([dict(kind='stroke',body=s) for s in expected]));self.assertEqual(page['width'],1300)
                self.assertTrue(all(e['body']['size']*650/page['width']==2 for e in page['elements']))
                # Every intermediate back-sync leaves the fully informed device unchanged.
                for change in right['writing_changes']:
                    if not any(c['id']==change['id'] for c in left['writing_changes']): left['writing_changes'].append(change)
                self.assertEqual([e['body'] for e in leaves.project(left)[0]['pages'][0]['elements']],[stroke(10),stroke(700)])

    def test_completed_move_keeps_n3_ink_after_a_late_foreign_erase_and_missing_revisions(self):
        from server import leaves
        root, fresh = [f'00000000-0000-0000-0000-{i:012d}' for i in (1,2)]
        stroke = dict(tool='pen',color='ink',size=4,points=[[10,40,.5],[60,60,.7]])
        added = dict(stroke,points=[[1100,40,.5],[1150,60,.7]])
        drawing = dict(v=1,width=1300,height=500,paper='grid',strokes=[stroke])
        pieces = [dict(id=n,place_id=n+'-leaf',place_kind='leaf',space='drawing-1000',page_id=r,note_id=n,
                       elements=list(leaves._legacy_elements(drawing,n,r)),page_geometry=dict(width=1300,height=500,paper='grid'))
                  for n,r in [('a',root),('b',fresh)]]
        live = dict(id='live-c',place_id='b-leaf',place_kind='leaf',space='drawing-1000',page_id=fresh,note_id='b',
                    elements=[dict(id='C',kind='stroke',body=added)],page_geometry=dict(width=1300,height=500,paper='grid'))
        data = dict(notes=[dict(id=n,revision=n+'-r') for n in ('a','b')],
                    revisions=[dict(id=n+'-r',note_id=n,body=f'![Handwritten note](drawing:{r})') for n,r in [('a',root),('b',fresh)]],
                    drawings=[dict(id=r,data=drawing) for r in (root,fresh)],writing_pieces=pieces+[live],
                    writing_leaves=[dict(id=n+'-leaf',note_id=n,resource='NASB95',book='Example',chapter=1,after_verse=2) for n in ('a','b')],
                    writing_changes=[dict(id='erase-a',action='remove',element_ids=[pieces[0]['elements'][0]['id']])])
        # Empty, immutable completion rows carry the exact frozen first-move coverage.
        data['writing_pieces'] += [self.frozen_marker(n,data['revisions'],pieces,{r:r},n+'-leaf') for n,r in [('a',root),('b',fresh)]]
        for missing in (False,True):
            if missing: data['revisions']=[]
            with self.subTest(missing=missing), tempfile.TemporaryDirectory() as folder:
                native.write_book_study(Path(folder),data)
                rows={r['id']:r for r in leaves.read(Path(folder))}
                self.assertFalse(rows['b-leaf']['held'])
                page=rows['b-leaf']['pages'][0]
                self.assertEqual([e['body'] for e in page['elements']],[stroke,added])
                self.assertEqual(page['bounds'],[8,38,1152,62]); self.assertEqual(page['width'],1300)
                self.assertTrue(all(e['body']['size']*650/page['width']==2 for e in page['elements']))
                self.assertEqual(rows['a-leaf']['pages'][0]['elements'],[])
                self.assertIn(live,json.loads((Path(folder)/leaves.FILE).read_text())['writing_pieces'])

    def test_completed_copy_keeps_withheld_erase_ancestry_without_legacy_metadata(self):
        from server import leaves
        stroke=dict(tool='pen',color='ink',size=4,points=[[10,40,.5],[60,60,.7]])
        moved=dict(stroke,points=[[1100,40,.5],[1150,60,.7]])
        marker=self.frozen_marker('copy',[],[],{},'copy-leaf')
        seed=dict(id='seed-proof',note_id='copy',place_id='copy-leaf',place_kind='leaf',space='drawing-1000',
                  source_record_id='leaf-copy-seed/copy',elements=[dict(id='seed',kind='stroke',body=stroke)])
        live=dict(id='live',note_id='copy',place_id='copy-leaf',place_kind='leaf',space='drawing-1000',page_id='page',
                  page_geometry=dict(width=1300,height=500,paper='grid'),elements=[dict(id='descendant',kind='stroke',body=moved)],replaces={'descendant':['seed']})
        source=dict(id='source',note_id='source',place_id='source-leaf',place_kind='leaf',space='drawing-1000',page_id='source',elements=[dict(id='S',kind='stroke',body=stroke)])
        data=dict(notes=[dict(id='copy')],revisions=[],drawings=[],writing_leaves=[dict(id='copy-leaf',note_id='copy',resource='NASB95',book='Example',chapter=1,after_verse=2)],
                  writing_pieces=[source,seed,marker,live],writing_changes=[dict(id='erase',action='remove',element_ids=['S'])])
        self.assertEqual(leaves.project(data)[0]['pages'][0]['elements'],[])
        data['writing_changes'].append(dict(id='restore',action='restore',undoes='erase'))
        page=leaves.project(data)[0]['pages'][0]
        self.assertEqual(page['elements'],live['elements']);self.assertEqual(page['width'],1300)
        self.assertEqual(page['bounds'],[1098,38,1152,62]);self.assertEqual(page['elements'][0]['body']['size']*650/page['width'],2)

    def test_leaf_earlier_settings_survive_the_native_restore_family_filter(self):
        from server import history
        source = (Path(__file__).parent.parent/'native/WordsOfLife/Model/StudyRetainedContext.swift').read_text()
        self.assertIn('["place", "leaf", "link", "note", "ink", "attachment"].contains(state.family)', source)
        leaf = dict(id='leaf',resource='NASB95',book='Example',chapter=1,after_verse=2,title='Later',created_at='2026-01-01T00:00:01Z')
        events=[]
        for uid, second, title, height, parent in [('first',2,'Earlier','0',None),('last',3,'Later','400','first')]:
            events.append(dict(id=uid,item_id='leaf',kind='history-field',created_at=f'2026-01-01T00:00:{second:02d}Z',
                               detail=json.dumps(dict(family='leaf',values=dict(title=title,height=height,order='2',removed='false'),predecessor=parent))))
        data=dict(writing_leaves=[leaf],retained_study_context=dict(version=1,events=events),
                  writing_pieces=[],writing_changes=[],notes=[],revisions=[],drawings=[],book_study={})
        with tempfile.TemporaryDirectory() as folder:
            native.write_book_study(Path(folder),data)
            restored=json.loads((Path(folder)/history.FILE).read_text())
        for second,title,height in [(2.5,'Earlier',0),(4,'Later',400)]:
            dated=history.leaf_data(restored,history.instant('2026-01-01T00:00:00Z')+second)
            self.assertEqual((dated['writing_leaves'][0]['title'],dated['writing_leaves'][0]['min_height']),(title,height))


    def test_independent_identical_pages_survive_other_notes_erase_in_both_orders(self):
        from server import leaves
        roots = ['00000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000002']
        drawing = dict(v=1, width=1300, height=700, paper='grid',
                       strokes=[dict(tool='pen', color='red', size=8, points=[[100,100,.5],[170,120,.5]])],
                       texts=[dict(x=100, y=200, width=500, size=20, color='ink', text='Synthetic verse box')])
        for erase_first in (True, False):
            for reverse in (False, True):
                with self.subTest(erase_first=erase_first, reverse=reverse):
                    pieces = [dict(id=n, place_kind='leaf', place_id=n+'-leaf', space='drawing-1000', page_id=root,
                                   note_id=n, source_record_id='leaf-revision/'+n+'-head',
                                   page_geometry={key:drawing[key] for key in ('width','height','paper')},
                                   elements=list(leaves._legacy_elements(drawing, n, root))) for n, root in zip(('a','b'), roots)]
                    for p in pieces:
                        p['id'] = leaves._uid(['leaf-piece',p['note_id'],p['note_id']+'-head',p['page_id'],*sorted(e['id'] for e in p['elements'])])
                    data = dict(notes=[dict(id=n, revision=n+'-head') for n in ('a','b')],
                                revisions=[dict(id=n+'-head', note_id=n, body=f'![Handwritten note](drawing:{root})') for n, root in zip(('a','b'), roots)],
                                drawings=[dict(id=root, data=drawing) for root in roots],
                                writing_leaves=[dict(id=n+'-leaf', note_id=n, resource='NASB95', book='Example', chapter=1, after_verse=2) for n in ('a','b')],
                                writing_pieces=pieces[:1] if erase_first else pieces,
                                writing_changes=[])
                    if not erase_first:
                        data['writing_pieces'] += [self.frozen_marker(n,data['revisions'],pieces,{root:root},n+'-leaf') for n,root in zip(('a','b'),roots)]
                        both = leaves.project(data)
                        self.assertTrue(all(not r['held'] for r in both))
                        self.assertTrue(all([e['kind'] for e in r['pages'][0]['elements']] == ['stroke','text'] for r in both))
                    erased = next(e for e in pieces[0]['elements'] if e['kind']=='text')
                    data['writing_changes'].append(dict(id='erase-a', place_id='a-leaf', action='remove', element_ids=[erased['id']]))
                    if erase_first:
                        self.assertTrue(next(r for r in leaves.project(data) if r['id']=='b-leaf')['held'])
                        data['writing_pieces'].append(pieces[1])
                    if reverse:
                        for key in ('revisions','writing_pieces','writing_leaves'):
                            data[key] = list(reversed(data[key]))
                    rows = {r['id']:r for r in leaves.project(data)}
                    self.assertEqual(rows['b-leaf']['held'],erase_first)
                    if erase_first: self.assertEqual(rows['b-leaf']['pages'],[])
                    else: self.assertEqual(rows['b-leaf']['pages'][0]['elements'],pieces[1]['elements'])
                    self.assertEqual(data['drawings'][1]['data'], drawing)
                    self.assertTrue(all(p in data['writing_pieces'] for p in pieces))
                    self.assertEqual([e['kind'] for e in rows['a-leaf']['pages'][0]['elements']], ['stroke'])
                    data['writing_changes'].append(dict(id='restore-a', action='restore', undoes='erase-a'))
                    rows = {r['id']:r for r in leaves.project(data)}
                    self.assertTrue(all(not r['held'] for r in rows.values()))
                    page = rows['b-leaf']['pages'][0]
                    self.assertEqual(page['elements'], pieces[1]['elements'])
                    self.assertEqual((page['width'],page['height'],page['paper']), (1300,700,'grid'))
                    stroke = next(e for e in page['elements'] if e['kind']=='stroke')
                    self.assertEqual(leaves._bounds([stroke]), [96,96,174,124])
                    self.assertEqual(stroke['body']['size']*650/page['width'], 4)

    def test_copy_exclusion_is_limited_to_first_change_ids_and_their_descendants(self):
        from server import leaves
        root, changed, later = [f'00000000-0000-0000-0000-{i:012d}' for i in range(1,4)]
        s = dict(tool='pen',color='red',size=8,points=[[100,100,.5],[170,120,.5]])
        t = dict(s,color='blue',points=[[200,100,.5],[270,120,.5]])
        def drawing(strokes):
            return dict(v=1,width=1300,height=700,paper='grid',strokes=strokes)
        def link(uid):
            return f'![Handwritten note](drawing:{uid})'
        seeds = list(leaves._legacy_elements(drawing([s,t]),'copy',root))
        independent = list(leaves._legacy_elements(drawing([s]),'copy',later))
        def piece(uid, page, elements):
            return dict(id=uid,place_id='copy-leaf',place_kind='leaf',space='drawing-1000',page_id=page,
                        note_id='copy',source_record_id='leaf-revision/'+uid,elements=elements)
        data = dict(writing_leaves=[dict(id='copy-leaf',note_id='copy',resource='NASB95',book='Example',chapter=1,after_verse=2)],
                    notes=[dict(id='copy',revision='c3'),dict(id='source',revision='source')],
                    revisions=[dict(id='source',note_id='source',body=link(root)),
                               dict(id='c1',note_id='copy',body=link(root)),
                               dict(id='c2',note_id='copy',parent='c1',body=link(changed)),
                               dict(id='c3',note_id='copy',parent='c2',body=link(changed)+'\n\n'+link(later))],
                    drawings=[dict(id=root,data=drawing([s])),dict(id=changed,data=drawing([s,t])),dict(id=later,data=drawing([s]))],
                    writing_pieces=[dict(id='source',note_id='source',elements=[dict(id='S',kind='stroke',body=s)]),
                                    dict(id='unrelated',note_id='unrelated',elements=[dict(id='T',kind='stroke',body=t)]),
                                    piece('c1',root,[seeds[0]]),piece('c2',root,[seeds[1]]),piece('c3',later,independent)],
                    writing_changes=[dict(id='erase-S',action='remove',element_ids=['S']),dict(id='erase-T',action='remove',element_ids=['T'])])
        for reverse in (False,True):
            with self.subTest(reverse=reverse):
                row = leaves.project(data)[0]
                self.assertFalse(row['held'])
                self.assertEqual([[e['id'] for e in p['elements']] for p in row['pages']], [[seeds[1]['id']],[independent[0]['id']]])
                self.assertEqual([p['bounds'] for p in row['pages']], [[196,96,274,124],[96,96,174,124]])
                self.assertTrue(all(p['width']==1300 and p['elements'][0]['body']['size']*650/p['width']==4 for p in row['pages']))
                for key in ('revisions','writing_pieces','writing_changes'):
                    data[key] = list(reversed(data[key]))

    def test_real_0111_fresh_copy_holds_or_uses_retained_copy_provenance(self):
        from server import leaves
        root, fresh, blank = [f'00000000-0000-0000-0000-{i:012d}' for i in (1,2,3)]
        old = dict(tool='pen',color='ink',size=4,points=[[10,40,.5],[60,60,.7]])
        kept = dict(old,points=[[200,40,.5],[250,60,.7]])
        new = dict(old,points=[[700,40,.5],[750,60,.7]])
        def link(uid): return f'![Handwritten note](drawing:{uid})'
        for early in (False,True):
            for evidence in ('none','none-with-new-ink','work','shared'):
                proved, shared = evidence in ('work','shared'), evidence == 'shared'
                with self.subTest(early=early,evidence=evidence), tempfile.TemporaryDirectory() as folder:
                    def piece(uid,note,page,elements,**extra):
                        row = dict(id=uid,note_id=note,place_id=note+'-leaf',place_kind='leaf',space='drawing-1000',page_id=page,elements=elements,
                                   page_geometry=dict(width=1300,height=500,paper='grid'),**extra)
                        if note == 'copy' and uid in ('fresh','shared'):
                            row['id'] = leaves._uid(['leaf-piece',note,'copy-r1',page,*sorted(e['id'] for e in elements)])
                            row['source_record_id'] = 'leaf-revision/copy-r1'
                        return row
                    data = dict(v=1,width=1300,height=500,paper='grid',strokes=[old,kept])
                    canvas = dict(data,strokes=[new] if shared else [old,kept,new] if evidence == 'none-with-new-ink' else [old,kept])
                    copied = list(leaves._legacy_elements(data,'copy',root)) if shared else []
                    fresh_elements = list(leaves._legacy_elements(canvas,'copy',fresh))
                    study = dict(notes=[dict(id='source',revision='source-r1'),dict(id='copy',revision='copy-r1')],
                        revisions=[dict(id='source-r1',note_id='source',body='Words\n\n'+link(root)+('\n\n'+link(blank) if shared else '')),
                                   dict(id='copy-r1',note_id='copy',body='Words\n\n'+(link(root)+'\n\n' if shared else '')+link(fresh))],
                        drawings=[dict(id=root,data=data),dict(id=fresh,data=canvas),dict(id=blank,data=dict(data,strokes=[]))],
                        writing_leaves=[dict(id='copy-leaf',note_id='copy',resource='NASB95',book='Example',chapter=1,after_verse=2)],
                        writing_pieces=[piece('source','source',root,[dict(id='S',kind='stroke',body=old),dict(id='T',kind='stroke',body=kept)])],
                        writing_changes=[])
                    erase = dict(id='erase',action='remove',element_ids=['S'])
                    if early: study['writing_changes'].append(erase)
                    native.write_book_study(Path(folder),study)
                    delivered = fresh_elements[1:] if early and evidence == 'work' else fresh_elements
                    study['writing_pieces'] += [piece('fresh','copy',fresh,delivered)]
                    if shared: study['writing_pieces'].append(piece('shared','copy',root,copied))
                    if evidence == 'work':
                        # The native move recovers the old work's foreign base revision and
                        # retains actual cross-note IDs in an empty piece. Work isn't archived.
                        ancestry = {e['id']:[source] for e,source in zip(fresh_elements,('S','T'))}
                        study['writing_pieces'].append(piece('proof','copy',fresh,[],replaces=ancestry))
                    if not early:
                        study['writing_pieces'].append(self.frozen_marker('copy',study['revisions'],study['writing_pieces'],{r:r for r in ([root,fresh] if shared else [fresh])},'copy-leaf'))
                        native.write_book_study(Path(folder),study)
                        self.assertFalse(leaves.read(Path(folder))[0]['held'])
                        study['writing_changes'].append(erase)
                    study['writing_pieces'].reverse(); study['revisions'].reverse()
                    if not proved:
                        source_rows = [r for r in study['revisions'] if r['note_id'] == 'source']
                        study['revisions'] = [r for r in study['revisions'] if r['note_id'] != 'source']
                        native.write_book_study(Path(folder),study)
                        self.assertEqual(leaves.read(Path(folder))[0]['held'],early, 'only an uncompleted move can wait for source proof')
                        study['revisions'] += source_rows
                    native.write_book_study(Path(folder),study)
                    row = leaves.read(Path(folder))[0]
                    if proved:
                        self.assertFalse(row['held'])
                        self.assertEqual([[e['body'] for e in p['elements']] for p in row['pages']], [[kept],[new]] if shared else [[kept]])
                        self.assertEqual(row['pages'][0]['bounds'],[198,38,252,62])
                        self.assertTrue(all(p['width']==1300 for p in row['pages']))
                    elif not early:
                        self.assertFalse(row['held'])
                        self.assertEqual([e['body'] for e in row['pages'][0]['elements']],canvas['strokes'])
                    else:
                        self.assertTrue(row['held'], 'fresh Drawing UUID plus equal writing is ambiguity, never copy proof')
                        self.assertEqual(row['pages'],[])
                        self.assertEqual(study['drawings'][1]['data'],canvas, 'held writing stays intact for the old box')
                        study['drawings'][0]['data'] = {}
                        native.write_book_study(Path(folder),study)
                        self.assertTrue(leaves.read(Path(folder))[0]['held'], 'an unreadable possible source cannot authorize moving the copy')
                        study['drawings'][0]['data'] = data
                    study['writing_changes'].append(dict(id='restore',action='restore',undoes='erase'))
                    study['writing_pieces'].append(piece('arrived-fresh','copy',fresh,fresh_elements))
                    native.write_book_study(Path(folder),study)
                    row = leaves.read(Path(folder))[0]
                    self.assertFalse(row['held'])
                    self.assertEqual(sorted(row['pages'][-1]['elements'],key=lambda e:e['id']),sorted(fresh_elements,key=lambda e:e['id']))

    def test_raw_unreadable_geometry_withholds_the_whole_page_and_keeps_rows(self):
        from server import leaves
        stroke = dict(id='ink', kind='stroke', body=dict(tool='pen',color='red',size=8,points=[[100,100,.5],[170,120,.5]]))
        data = dict(writing_leaves=[dict(id='leaf',resource='NASB95',book='Example',chapter=1,after_verse=2)],
                    writing_pieces=[dict(id='bad',place_id='leaf',place_kind='leaf',space='drawing-1000',page_id='blocked',elements=[stroke],page_geometry_raw='broken'),
                                    dict(id='later',place_id='leaf',place_kind='leaf',space='drawing-1000',page_id='blocked',elements=[dict(stroke,id='later')]),
                                    dict(id='good',place_id='leaf',place_kind='leaf',space='drawing-1000',page_id='good',elements=[dict(stroke,id='good')],page_geometry=dict(width=1300,height=700,paper='grid'))])
        with tempfile.TemporaryDirectory() as folder:
            native.write_book_study(Path(folder),data)
            self.assertEqual(json.loads((Path(folder)/leaves.FILE).read_text())['writing_pieces'], data['writing_pieces'])
            pages = leaves.read(Path(folder))[0]['pages']
        self.assertEqual([p['id'] for p in pages], ['good'])
        self.assertEqual(pages[0]['bounds'], [96,96,174,124])
        self.assertEqual(pages[0]['elements'][0]['body']['size']*650/pages[0]['width'],4)

    def _history_leaf_selective_case(self, action, ids):
        from server import history
        def piece(uid, place='leaf', note=None, parents=()):
            return dict(id=uid, place_id=place, place_kind='leaf', space='drawing-1000', page_id='page', note_id=note,
                        resource='NASB95', book='Example', chapter=1, start=2, end=2, created_at='2026-01-01T00:00:01Z',
                        source_record_id='leaf-revision/'+uid,
                        page_geometry=dict(width=1300, height=700, paper='grid'), replaces={uid:list(parents)},
                        elements=[dict(id=uid, kind='stroke', body=dict(tool='pen', color='red', size=8, points=[[100,100,.5],[170,120,.5]]))])
        data = dict(writing_leaves=[dict(id='leaf', resource='NASB95', book='Example', chapter=1, after_verse=2),
                                    dict(id='copy', resource='NASB95', book='Example', chapter=1, after_verse=2)],
                    writing_pieces=[piece('A',note='n'),piece('B',note='n',parents=['A']),piece('C',note='n',parents=['B']),piece('copy-A','copy','other',['A'])],
                    writing_changes=[dict(id='change', place_id='leaf', action=action, element_ids=ids, created_at='2026-01-01T00:00:02Z')])
        return history, data

    def _assert_history_leaf_page(self, data, place, expected):
        from server import leaves
        page = next(r for r in leaves.project(data) if r['id'] == place)['pages'][0]
        self.assertEqual([e['id'] for e in page['elements']], expected)
        self.assertEqual((page['width'], page['height'], page['paper']), (1300, 700, 'grid'))
        self.assertEqual(page['bounds'], [96,96,174,124])
        self.assertTrue(all(e['body']['size'] * 650/page['width'] == 4 for e in page['elements']))

    def test_history_date_pages_keep_width_paper_origins_and_geometry_withholding(self):
        history, data = self._history_leaf_selective_case('history-remove', ['A'])
        data['writing_changes'] = []
        data['writing_pieces'] = data['writing_pieces'][:1]
        data['writing_leaves'] = data['writing_leaves'][:1]
        source = data['writing_pieces'][0]
        source['created_at']='2026-01-01T00:00:01Z'
        tail = dict(source, id='tail-piece', page_id='tail', created_at='2026-01-01T00:00:03Z',
                    page_geometry=dict(width=1300, height=700, paper='grid', continuationOf='page'),
                    elements=[dict(id='tail', kind='stroke', body=dict(tool='marker', color='gold', size=40, points=[[1200,0,.5],[1250,100,.5]]))])
        data['writing_pieces'].append(tail)
        reference = dict(book='Example', chapter=1, verse=2)
        old = history.page_state(data, history.instant('2026-01-01T00:00:02Z'), reference)['leaves'][0]
        self.assertEqual([p['id'] for p in old['pages']], ['page'])
        self.assertEqual(old['pages'][0]['width'], 1300)
        now = history.page_state(data, history.instant('2026-01-01T00:00:04Z'), reference)['leaves'][0]
        self.assertEqual([p['id'] for p in now['pages']], ['page','tail'])
        self.assertEqual(now['pages'][1]['continuation_of'], 'page')
        self.assertEqual(now['pages'][1]['bounds'], [1180,-20,1270,120])
        self.assertEqual(now['pages'][1]['elements'][0]['body']['size'] * 650/now['pages'][1]['width'], 20)
        data['writing_pieces'].append(dict(tail,id='future-geometry',created_at='2026-01-01T00:00:05Z',page_geometry=dict(width=1300,height=700,paper='future')))
        self.assertEqual([p['id'] for p in history.page_state(data,history.instant('2026-01-01T00:00:06Z'),reference)['leaves'][0]['pages']], ['page'])
        self.assertEqual(len(history.verse_story(data,reference)), 3)

    def test_history_remove_hides_exact_named_elements_on_leaf_page(self):
        history, data = self._history_leaf_selective_case('history-remove', ['B'])
        self.assertEqual([e['id'] for e in history.place_state(data, 'leaf')], ['A','C'])
        self._assert_history_leaf_page(data, 'leaf', ['A','C'])

    def test_history_remove_does_not_hide_leaf_replacements_or_their_descendants(self):
        history, data = self._history_leaf_selective_case('history-remove', ['A'])
        self.assertEqual([e['id'] for e in history.place_state(data, 'leaf')], ['B','C'])
        self._assert_history_leaf_page(data, 'leaf', ['B','C'])

    def test_history_remove_never_crosses_notes_but_standing_remove_does(self):
        history, data = self._history_leaf_selective_case('history-remove', ['A'])
        self.assertEqual([e['id'] for e in history.place_state(data, 'copy')], ['copy-A'])
        self._assert_history_leaf_page(data, 'copy', ['copy-A'])
        data['writing_changes'][0]['action']='remove'
        self.assertEqual(history.place_state(data, 'copy'), [])

    def test_sourced_bring_back_undo_keeps_moved_leaf_and_other_record_copy(self):
        from copy import deepcopy
        from server import leaves
        history, study = self._history_leaf_selective_case('history-remove', ['A'])
        study['writing_pieces'] = [p for p in study['writing_pieces'] if p['id'] != 'C']
        moved = study['writing_pieces'][1]
        moved['created_at'] = '2026-01-01T00:00:04Z'
        moved['elements'][0]['body']['points'] = [[420, 200, .5], [490, 220, .5]]
        provenance = 'leaf-revision/legacy-drop'
        study['writing_changes'] = [
            dict(id='drop', place_id='leaf', action='remove', element_ids=['A'], source_record_id=provenance, created_at='2026-01-01T00:00:02Z'),
            dict(id='bring-back', place_id='leaf', action='restore', undoes='drop', created_at='2026-01-01T00:00:03Z'),
            dict(id='lasso', place_id='leaf', action='remove', element_ids=['A'], by_piece='B', created_at='2026-01-01T00:00:04Z'),
            dict(id='undo', place_id='leaf', action='history-remove', element_ids=['A'], source_record_id=provenance, created_at='2026-01-01T00:00:05Z')]
        for reverse in (False, True):
            with self.subTest(reverse=reverse), tempfile.TemporaryDirectory() as folder:
                data = deepcopy(study)
                if reverse:
                    data['writing_pieces'].reverse()
                    data['writing_changes'].reverse()
                native.write_book_study(Path(folder), data)
                archived = history.read(Path(folder))
                for retained in (archived, json.loads((Path(folder) / leaves.FILE).read_text())):
                    self.assertEqual({c['id']: c.get('source_record_id') for c in retained['writing_changes'] if c['id'] in ('drop', 'undo')},
                                     dict(drop=provenance, undo=provenance))
                # The archive reader and the pure/date readers share the selective rule.
                rows = {row['id']: row['pages'][0] for row in leaves.read(Path(folder))}
                for place, ids, bounds in [('leaf', ['B'], [416, 196, 494, 224]), ('copy', ['copy-A'], [96, 96, 174, 124])]:
                    self.assertEqual([e['id'] for e in rows[place]['elements']], ids)
                    self.assertEqual(rows[place]['bounds'], bounds)
                    self.assertEqual((rows[place]['width'], rows[place]['height'], rows[place]['paper']), (1300, 700, 'grid'))
                    for cutoff in ('2026-01-01T00:00:04.5Z', '2026-01-01T00:00:06Z'):
                        self.assertEqual([e['id'] for e in history.place_state(archived, place, history.instant(cutoff))], ids)
                # Undo still hides its exact root, even when the move's own removal is restored.
                data['writing_changes'].append(dict(id='undo-lasso', action='restore', undoes='lasso', created_at='2026-01-01T00:00:06Z'))
                self.assertEqual([e['id'] for e in history.place_state(data, 'leaf')], ['B'])
                self.assertEqual([e['id'] for e in history.place_state(data, 'copy')], ['copy-A'])

    def test_history_removal_and_unknown_actions_keep_leaf_and_copy_ancestry_rules(self):
        from server import leaves
        original = dict(tool='pen', color='red', size=8, points=[[100, 100, .5], [170, 120, .5]])
        moved = dict(original, points=[[200, 150, .5], [270, 170, .5]])
        def piece(uid, note, elements, **extra):
            return dict(id=uid, place_id=note+'-leaf', place_kind='leaf', space='drawing-1000', page_id='page',
                        note_id=note, page_geometry=dict(width=1300, height=700, paper='grid'), elements=elements, **extra)
        for action, target, source_ids, copy_ids in [
                ('history-remove', 'A', ['B'], ['C']), ('history-remove', 'C', ['B'], []),
                ('remove', 'A', [], []), ('future-remove', 'B', ['B'], ['C'])]:
            for reverse in (False, True):
                with self.subTest(action=action, target=target, reverse=reverse), tempfile.TemporaryDirectory() as folder:
                    home = Path(folder)
                    changes = [dict(id='lasso', action='remove', element_ids=['A'], by_piece='move'),
                               dict(id='edit', action=action, element_ids=[target]),
                               dict(id='unknown', action='future-restore', element_ids=['B'], undoes='edit')]
                    study = dict(writing_leaves=[dict(id=n+'-leaf', note_id=n, resource='NASB95', book='Example', chapter=1, after_verse=2) for n in ('source','copy')],
                        notes=[dict(id=n, revision=n+'-head') for n in ('source','copy')],
                        revisions=[dict(id=n+'-head', note_id=n, body='Synthetic words') for n in ('source','copy')],
                        writing_pieces=[piece('source', 'source', [dict(id='A', kind='stroke', body=original)]),
                                        piece('move', 'source', [dict(id='B', kind='stroke', body=moved)], replaces={'B':['A']}),
                                        piece('copy', 'copy', [dict(id='C', kind='stroke', body=original)], source_record_id='leaf-revision/copy', replaces={'C':['A']})],
                        writing_changes=list(reversed(changes)) if reverse else changes)
                    native.write_book_study(home, study)
                    pages = {r['id']: r['pages'][0] for r in leaves.read(home)}
                    for note, ids, bounds in [('source', source_ids, [196,146,274,174]), ('copy', copy_ids, [96,96,174,124])]:
                        page = pages[note+'-leaf']
                        self.assertEqual([e['id'] for e in page['elements']], ids)
                        self.assertEqual(page['bounds'], bounds if ids else None)
                        self.assertEqual(page['width'], 1300)
                        if ids: self.assertEqual(page['elements'][0]['body']['size'] * 650 / page['width'], 4)

    def test_cross_note_erase_hides_moved_copy_and_withheld_migration_ancestry(self):
        import hashlib
        from server import leaves
        for withheld in (False, True):
            with self.subTest(withheld=withheld), tempfile.TemporaryDirectory() as folder:
                home = Path(folder)
                root = '00000000-0000-0000-0000-000000000001'
                old = dict(tool='pen', color='red', size=8, points=[[10, 100, .5], [60, 120, .5]])
                moved = dict(old, points=[[1200, 100, .5], [1250, 120, .5]])
                body = leaves._canonical(dict(kind='stroke', body=old))
                ancestor = 'L-' + hashlib.sha256(chr(1).join(['copy-note', root, '0', body]).encode()).hexdigest()
                self.assertEqual(ancestor, 'L-24cf7808094c055d189cd3fcd84ec96d3bcd863139fe3d728c434873c9c4926f',
                                 'matches the native Foundation canonical hash')
                def piece(uid, elements, **extra):
                    return dict(id=uid, place_id='leaf', place_kind='leaf', space='drawing-1000', page_id=root,
                                note_id='copy-note', elements=elements, **extra)
                study = dict(writing_leaves=[dict(id='leaf', resource='NASB95', book='Example', chapter=1, after_verse=2, note_id='copy-note')],
                             notes=[dict(id='copy-note', revision='revision'), dict(id='original-note', revision='original-revision')],
                             revisions=[dict(id='revision', note_id='copy-note', body=f'![Handwritten note](drawing:{root})'),
                                        dict(id='original-revision', note_id='original-note', body=f'![Handwritten note](drawing:{root})')],
                             drawings=[dict(id=root, data=dict(v=1, width=1300, height=700, paper='grid', strokes=[old]))],
                             writing_pieces=[dict(id='source', place_id='other', place_kind='leaf', page_id='source-page', space='drawing-1000',
                                                  note_id='original-note', elements=[dict(id='original', kind='stroke', body=old)]),
                                             piece('copy', [] if withheld else [dict(id=ancestor, kind='stroke', body=old)], source_record_id='leaf-revision/revision'),
                                             piece('move', [dict(id='moved', kind='stroke', body=moved)], replaces={'moved': [ancestor]})],
                             writing_changes=[dict(id='lasso', action='remove', element_ids=[ancestor], by_piece='move'),
                                              dict(id='erase', action='remove', element_ids=['original'])])
                native.write_book_study(home, study)
                row = leaves.read(home)[0]
                self.assertFalse(row['held'])
                self.assertEqual(row['pages'][0]['elements'], [], 'canonical exclusion follows the copied identity, even if migration withheld it')
                self.assertIsNone(row['pages'][0]['bounds'])
                study['writing_changes'].append(dict(id='bring-back', action='restore', undoes='erase'))
                if withheld:
                    # Continuous migration adds the original when its standing erase is taken back.
                    study['writing_pieces'][1]['elements'] = [dict(id=ancestor, kind='stroke', body=old)]
                native.write_book_study(home, study)
                page = leaves.read(home)[0]['pages'][0]
                self.assertEqual([e['id'] for e in page['elements']], ['moved'])
                self.assertEqual((page['width'], page['height']), (1300, 700))
                self.assertEqual(page['bounds'], [1196, 96, 1254, 124])
                self.assertEqual(page['elements'][0]['body']['size'] * 650 / page['width'], 4)

    def test_legacy_ids_match_swift_canonical_encoding_for_every_drawing_kind(self):
        from server import leaves
        stroke = dict(tool='pen', color='red', size=8, points=[[40, 40.1, .5], [52, 50.1, .5]])
        # Migration decodes stored bytes without running DrawingFormat.checked again. Preserve
        # these unrounded values, including pressure, exponents and signed zero, when hashing.
        unrounded = dict(tool='pen', color='red', size=8.123456789012345,
                         points=[[40.123456789012345, 1e-7, .29], [-0.0, .05, .01]])
        text = dict(x=40.1, y=.3, width=400.4, size=18.1, color='black', text='a/b " \\ \n \u2028 é 👩🏽‍💻',
                    font='classic', bold=False, spacing=1.1, borderWidth=0, padding=16, fill=None, photo=None)
        shape = dict(kind='line', color='blue', size=2.3, points=[[40.1, 1.2], [50.3, 60.4]], fill=None)
        tape = dict(color='red', size=40.1, pattern='', points=[[40.1, 1.2], [50.3, 60.4]])
        drawing = dict(strokes=[stroke, stroke, unrounded], texts=[text], shapes=[shape], tapes=[tape])
        elements = list(leaves._legacy_elements(drawing, 'n0', '00000001-0000-0000-0000-000000000001'))
        # Independent golden IDs from the production DrawingData Codable/WritingElement.make
        # declarations through macOS Foundation, not hashes computed by this reader.
        self.assertEqual([e['id'] for e in elements], [
            'L-ef5864afe1fc7db5615946ff419e55319f56252cc1fe01e3e13ddfccdb5fc6f0',
            'L-7d4743e477e4d12fd27a9aa7e443aa4e2760b3f9f726e6184dca9ab78d15c566',
            'L-a3ffac0a7ac3dc9c35681711a30a70ff10d43d760cf78f72650101c2c5c44a4c',
            'L-57b120c300219a2ca65cb940d6ac6eb8392ac28ce28a274dbcea9acdfb699e2f',
            'L-c203d589e58641bba1787912ccfe242755786c6630d806c13b39384df20299f5',
            'L-c80f5377b404658eebed6ac0739900d753ee285ef465e9411c6a416313e5d87f'])
        self.assertEqual([e['body'] for e in elements], [stroke, stroke, unrounded, text, shape, tape])

    def test_fractional_legacy_copy_erase_follows_the_saved_swift_id(self):
        from server import leaves
        root = '00000001-0000-0000-0000-000000000001'
        # WritingElement.make/normal + LeafMigration.elements, measured with Foundation.
        ancestor = 'L-ef5864afe1fc7db5615946ff419e55319f56252cc1fe01e3e13ddfccdb5fc6f0'
        old = dict(tool='pen', color='red', size=8, points=[[40, 40.1, .5], [52, 50.1, .5]])
        moved = dict(old, points=[[500, 100, .5], [512, 110, .5]])
        for early in (False, True):
            for reverse in (False, True):
                with self.subTest(early=early, reverse=reverse), tempfile.TemporaryDirectory() as folder:
                    home = Path(folder)
                    def piece(uid, elements, **extra):
                        return dict(id=uid, note_id='n0', place_id='leaf', place_kind='leaf',
                                    space='drawing-1000', page_id=root, elements=elements, **extra)
                    study = dict(
                        notes=[dict(id='n0', revision='copy-head'), dict(id='source', revision='source-head')],
                        revisions=[dict(id='copy-head', note_id='n0', body=f'![Handwritten note](drawing:{root})'),
                                   dict(id='source-head', note_id='source', body=f'![Handwritten note](drawing:{root})')],
                        drawings=[dict(id=root, data=dict(v=1, width=1300, height=700, paper='grid', strokes=[old]))],
                        writing_leaves=[dict(id='leaf', note_id='n0', resource='NASB95', book='Example', chapter=1, after_verse=2)],
                        writing_pieces=[dict(id='source', note_id='source', elements=[dict(id='original', kind='stroke', body=old)])],
                        writing_changes=[])
                    erase = dict(id='erase', action='remove', element_ids=['original'])
                    if early:
                        study['writing_changes'].append(erase)
                    native.write_book_study(home, study)
                    # An early erase withholds the seed. Either way its moved descendant refers
                    # to the actual Swift seed ID, including Foundation's fractional spelling.
                    study['writing_pieces'] += [piece('copy', [] if early else [dict(id=ancestor, kind='stroke', body=old)]),
                                               piece('move', [dict(id='descendant', kind='stroke', body=moved)],
                                                                         replaces={'descendant': [ancestor]})]
                    study['writing_changes'].append(dict(id='move-removal', action='remove', element_ids=[ancestor], by_piece='move'))
                    if not early:
                        native.write_book_study(home, study)
                        self.assertEqual(leaves.read(home)[0]['pages'][0]['elements'][0]['id'], 'descendant')
                        study['writing_changes'].append(erase)
                    if reverse:
                        for key in ('revisions', 'writing_pieces', 'writing_changes'):
                            study[key].reverse()
                    native.write_book_study(home, study)
                    row = leaves.read(home)[0]
                    self.assertFalse(row['held'])
                    self.assertEqual(row['pages'][0]['elements'], [], 'a standing erase must reach a fractional copied ancestor')
                    self.assertIsNone(row['pages'][0]['bounds'])
                    study['writing_changes'].append(dict(id='restore', action='restore', undoes='erase'))
                    study['writing_pieces'].append(piece('arrived-seed', [dict(id=ancestor, kind='stroke', body=old)]))
                    native.write_book_study(home, study)
                    page = leaves.read(home)[0]['pages'][0]
                    self.assertEqual(page['elements'], [dict(id='descendant', kind='stroke', body=moved)])
                    self.assertEqual(page['bounds'], [496, 96, 516, 114])
                    self.assertEqual((page['width'], page['height'], page['paper']), (1300, 700, 'grid'))
                    self.assertEqual(page['elements'][0]['body']['size'] * 650 / page['width'], 4)

    def test_copy_ancestry_keeps_source_erases_before_and_after_archive_arrival(self):
        from server import leaves
        for early in (False, True):
            with self.subTest(early=early), tempfile.TemporaryDirectory() as folder:
                home = Path(folder)
                original = dict(tool='pen', color='red', size=8, points=[[100, 100, .5], [170, 120, .5]])
                moved = dict(original, points=[[200, 150, .5], [270, 170, .5]])
                def piece(uid, note, elements, **kw):
                    return dict(id=uid, place_id=note+'-leaf', place_kind='leaf', space='drawing-1000', page_id='page',
                                note_id=note, page_geometry=dict(width=1300, height=700, paper='grid'), elements=elements, **kw)
                study = dict(writing_leaves=[dict(id=n+'-leaf', note_id=n, resource='NASB95', book='Example', chapter=1, after_verse=2) for n in ('source', 'copy')],
                    notes=[dict(id=n, revision=n+'-head') for n in ('source', 'copy')],
                    revisions=[dict(id=n+'-head', note_id=n, body='Synthetic leaf words') for n in ('source', 'copy')],
                    writing_pieces=[piece('s', 'source', [dict(id='S', kind='stroke', body=original)]),
                                    piece('t', 'source', [dict(id='T', kind='stroke', body=moved)], replaces={'T':['S']})],
                    writing_changes=[dict(id='move', action='remove', element_ids=['S'], by_piece='t')])
                erase = dict(id='erase', action='remove', element_ids=['S'])
                if early: study['writing_changes'].append(erase)
                native.write_book_study(home, study)
                study['writing_pieces'].append(piece('copy', 'copy', [dict(id='copy-T', kind='stroke', body=moved)],
                    replaces={'copy-T':['S','T']}, source_record_id='leaf-revision/copy-head'))
                if not early:
                    native.write_book_study(home, study)
                    page = next(r for r in leaves.read(home) if r['id']=='copy-leaf')['pages'][0]
                    self.assertEqual(page['bounds'], [196, 146, 274, 174])
                    self.assertEqual(page['width'], 1300)
                    self.assertEqual(page['elements'][0]['body']['size'] * 650/page['width'], 4)
                    study['writing_changes'].append(erase)
                native.write_book_study(home, study)
                rows = leaves.read(home)
                self.assertTrue(all(not p['elements'] for r in rows for p in r['pages']))
                study['writing_changes'].append(dict(id='restore', action='restore', undoes='erase'))
                native.write_book_study(home, study)
                page = next(r for r in leaves.read(home) if r['id']=='copy-leaf')['pages'][0]
                self.assertEqual(page['elements'][0]['body'], moved)
                self.assertEqual(page['bounds'], [196, 146, 274, 174])
                self.assertEqual((page['width'], page['height'], page['paper']), (1300, 700, 'grid'))
                self.assertEqual(page['elements'][0]['body']['size'] * 650/page['width'], 4)

    def test_continuation_pages_keep_source_geometry_and_precede_later_pages(self):
        from server import leaves
        with tempfile.TemporaryDirectory() as folder:
            home = Path(folder)
            def piece(uid, width, paper, parent=None):
                geometry = dict(width=width, height=6000 if uid == 'source' else 700, paper=paper)
                if parent: geometry['continuationOf'] = parent
                return dict(id=uid, place_id='leaf', place_kind='leaf', space='drawing-1000', page_id=uid,
                            created_at={'source':'1','later':'2','tail':'3'}[uid], page_geometry=geometry,
                            elements=[dict(id=uid, kind='stroke', body=dict(tool='marker', color='gold', size=40,
                                points=[[1200, 100, .5], [1250, 120, .5]]))])
            study = dict(writing_leaves=[dict(id='leaf', resource='NASB95', book='Example', chapter=1, after_verse=2)],
                         writing_pieces=[piece('source', 1300, 'grid'), piece('later', 2600, 'lined'), piece('tail', 1300, 'grid', 'source')])
            native.write_book_study(home, study)
            pages = leaves.read(home)[0]['pages']
            self.assertEqual([p['id'] for p in pages], ['source', 'tail', 'later'])
            self.assertEqual(pages[1]['continuation_of'], 'source')
            self.assertEqual((pages[1]['width'], pages[1]['paper']), (1300, 'grid'))
            self.assertEqual(pages[1]['bounds'], [1180, 80, 1270, 140])
            self.assertEqual(pages[1]['elements'][0]['body']['size'] * 650 / pages[1]['width'], 20)
            study['writing_pieces'] = study['writing_pieces'][1:]
            native.write_book_study(home, study)
            self.assertEqual([p['id'] for p in leaves.read(home)[0]['pages']], ['later'],
                             'a continuation whose source has not arrived is kept but never guessed onto a different origin')

    def test_legacy_source_drops_never_hide_copies_in_either_arrival_order(self):
        from server import leaves
        for early in (False, True):
            with self.subTest(early=early), tempfile.TemporaryDirectory() as folder:
                home = Path(folder)
                ink = dict(tool='pen', color='red', size=8, points=[[200, 150, .5], [270, 170, .5]])
                def piece(uid, note, **extra):
                    return dict(id=uid, place_id=note+'-leaf', place_kind='leaf', space='drawing-1000', page_id='page', note_id=note,
                                page_geometry=dict(width=1300, height=700, paper='grid'), elements=[dict(id=uid, kind='stroke', body=ink)], **extra)
                study = dict(writing_leaves=[dict(id=n+'-leaf', note_id=n, resource='NASB95', book='Example', chapter=1, after_verse=2) for n in ('source', 'copy')],
                    notes=[dict(id=n, revision=n+'-head') for n in ('source', 'copy')],
                    revisions=[dict(id=n+'-head', note_id=n, body='Synthetic words') for n in ('source', 'copy')],
                    writing_pieces=[piece('S', 'source')], writing_changes=[])
                drop = dict(id='drop', action='remove', element_ids=['S'], source_record_id='leaf-revision/old-drop')
                if early: study['writing_changes'].append(drop)
                native.write_book_study(home, study)
                study['writing_pieces'].append(piece('C', 'copy', replaces={'C':['S']}, source_record_id='leaf-revision/copy-head'))
                if not early:
                    native.write_book_study(home, study)
                    study['writing_changes'].append(drop)
                native.write_book_study(home, study)
                page = next(r for r in leaves.read(home) if r['id']=='copy-leaf')['pages'][0]
                self.assertEqual([e['id'] for e in page['elements']], ['C'])
                self.assertEqual(page['elements'][0]['body'], ink)
                self.assertEqual(page['bounds'], [196, 146, 274, 174])
                self.assertEqual(page['width'], 1300)
                self.assertEqual(page['elements'][0]['body']['size'] * 650/page['width'], 4)

    def test_bottom_ink_keeps_bounded_page_geometry_and_rendered_width(self):
        from server import leaves
        with tempfile.TemporaryDirectory() as folder:
            home = Path(folder)
            ink = dict(tool='pen', color='red', size=8, points=[[1200, 5940, .5], [1250, 5980, .5]])
            study = dict(writing_leaves=[dict(id='leaf', resource='NASB95', book='Example', chapter=1, after_verse=2)],
                         writing_pieces=[dict(id='bottom', place_id='leaf', place_kind='leaf', space='drawing-1000', page_id='page',
                                              page_geometry=dict(width=1300, height=6000, paper='grid'), elements=[dict(id='ink', kind='stroke', body=ink)])])
            native.write_book_study(home, study)
            page = leaves.read(home)[0]['pages'][0]
            self.assertEqual((page['width'], page['height']), (1300, 6000))
            self.assertEqual(page['bounds'], [1196, 5936, 1254, 5984])
            self.assertEqual(page['elements'][0]['body'], ink)
            self.assertEqual(page['elements'][0]['body']['size'] * 650 / page['width'], 4)

    def test_page_height_stays_at_the_old_limit_unless_the_page_is_tall(self):
        # The native app's lane tall-pages (WritingLeaves.readHeight): the tallest page is 24000, yet a
        # page that never grew past 6000 still reads at most 6000 from its ink's outline (a stroke
        # split at the join ends at y 6000 and is drawn half its width lower); a tall page (stored
        # past 6000, or an element's own coordinate past it) reads its elements' own coordinates,
        # never the outline.
        from server import leaves
        def page(height, *elements):
            with tempfile.TemporaryDirectory() as folder:
                home = Path(folder)
                study = dict(writing_leaves=[dict(id='leaf', resource='NASB95', book='Example', chapter=1, after_verse=2)],
                             writing_pieces=[dict(id='piece', place_id='leaf', place_kind='leaf', space='drawing-1000', page_id='page',
                                                  page_geometry=dict(width=1300, height=height, paper='grid'),
                                                  elements=[dict(id=f'e{i}', kind=kind, body=body) for i, (kind, body) in enumerate(elements)])])
                native.write_book_study(home, study)
                found = leaves.read(home)[0]['pages']
                return found[0] if found else None
        def stroke(y0, y1, size=8):
            return 'stroke', dict(tool='marker', color='gold', size=size, points=[[300, y0, .5], [320, y1, .5]])
        def text(y, height=None):
            body = dict(x=100, y=y, width=700, size=20, color='ink', text='One line')
            if height: body['height'] = height
            return 'text', body
        full = page(6000, stroke(5900, 6000, size=20))
        self.assertEqual((full['height'], full['bounds'][3]), (6000, 6010), 'a full page whose outline is past its foot still reads 6000')
        self.assertEqual(page(6000, text(5990))['height'], 6000, 'a typed line straddling the join')
        self.assertEqual(page(6000, text(5000, height=3000))['height'], 6000, 'a tall box whose origin is inside the old page')
        self.assertEqual(page(700, stroke(5900, 5990))['height'], 5994, 'below the old limit a page reads its outline, as before')
        self.assertEqual(page(12000, stroke(7990, 8000))['height'], 12000, 'a grown page keeps its stored height')
        self.assertEqual(page(6300, stroke(6200, 6300))['height'], 6300, 'never its outline (6304): the join would creep')
        self.assertEqual(page(6000, stroke(6050, 6100))['height'], 6100, "tall by an element's own coordinate")
        self.assertEqual(page(6000, text(8000))['height'], 8000, "or a text box's origin")
        self.assertEqual(page(24000, stroke(23900, 24000))['height'], 24000)
        self.assertEqual(page(23800, stroke(23900, 24000))['height'], 24000)
        self.assertIsNone(page(24001, stroke(100, 200)), 'past the tallest page: withheld, as an unreadable space is')

    def test_unsupported_geometry_withholds_later_ink_on_the_whole_page(self):
        from server import leaves
        with tempfile.TemporaryDirectory() as folder:
            home = Path(folder)
            ink = dict(tool='pen', color='red', size=8, points=[[200, 100, .5], [300, 120, .5]])
            def piece(uid, page, geometry=None):
                value = dict(id=uid, place_id='leaf', place_kind='leaf', space='drawing-1000', page_id=page,
                             elements=[dict(id=uid, kind='stroke', body=ink)])
                if geometry is not None:
                    value['page_geometry'] = geometry
                return value
            study = dict(writing_leaves=[dict(id='leaf', resource='NASB95', book='Example', chapter=1, after_verse=2)],
                         writing_pieces=[piece('unknown', 'blocked', dict(width=7000, height=700, paper='future')),
                                         piece('later', 'blocked'), piece('other', 'supported', dict(width=1300, height=700, paper='grid'))])
            native.write_book_study(home, study)
            pages = leaves.read(home)[0]['pages']
            self.assertEqual([p['id'] for p in pages], ['supported'])
            self.assertEqual(pages[0]['bounds'], [196, 96, 304, 124])
            self.assertEqual(ink['size'] * 650 / pages[0]['width'], 4)
            self.assertEqual(len(json.loads((home / 'writing_leaves.json').read_text())['writing_pieces']), 3)

    def test_copy_page_geometry_survives_without_any_frozen_drawing_link(self):
        from server import leaves
        with tempfile.TemporaryDirectory() as folder:
            home = Path(folder)
            ink = dict(tool='pen', color='red', size=8, points=[[200, 100, .5], [300, 120, .5]])
            study = dict(writing_leaves=[dict(id='leaf', resource='NASB95', book='Example', chapter=1, after_verse=2)],
                         writing_pieces=[dict(id='copy', place_id='leaf', place_kind='leaf', space='drawing-1000', page_id='page',
                                              page_geometry=dict(width=1300, height=700, paper='grid'), elements=[dict(id='a', kind='stroke', body=ink)])])
            native.write_book_study(home, study)
            page = leaves.read(home)[0]['pages'][0]
            self.assertEqual((page['width'], page['height']), (1300, 700))
            self.assertEqual(page['paper'], 'grid')
            self.assertEqual(page['bounds'], [196, 96, 304, 124])
            self.assertEqual(page['elements'][0]['body']['size'] * 650 / page['width'], 4)
            study['writing_pieces'][0]['page_geometry']['paper'] = 'future-paper'
            native.write_book_study(home, study)
            self.assertEqual(leaves.read(home)[0]['pages'], [], 'future geometry stays cached but is not rendered with guessed dimensions')
            self.assertEqual(json.loads((home / 'writing_leaves.json').read_text())['writing_pieces'][0]['page_geometry']['paper'], 'future-paper')

    def test_dropped_lineage_with_conflicting_last_spaces_is_held(self):
        from server import leaves
        a, b, c = [f'00000000-0000-0000-0000-{i:012d}' for i in (1, 2, 3)]
        def page(width):
            return dict(v=1, width=width, height=500, paper='plain', strokes=[dict(tool='pen', color='red', size=4, points=[[10, 20, .5], [60, 30, .5]])])
        rows = [dict(id='root', note_id='note', body=f'![Handwritten note](drawing:{a})'),
                dict(id='left', note_id='note', parent='root', body=f'![Handwritten note](drawing:{b})'),
                dict(id='right', note_id='note', parent='root', body=f'![Handwritten note](drawing:{c})'),
                dict(id='drop', note_id='note', parent='left', merges=['right'], body='Words')]
        self.assertIsNone(leaves._history(dict(id='note', revision='drop'), rows, {a: page(1000), b: page(1300), c: page(1000)}))

    def test_deleted_page_keeps_latest_lineage_dimensions_despite_clock_skew(self):
        from server import leaves
        with tempfile.TemporaryDirectory() as folder:
            home = Path(folder)
            root, wide = [f'00000000-0000-0000-0000-{i:012d}' for i in (1, 2)]
            old = dict(tool='pen', color='red', size=4, points=[[10, 20, .5], [60, 30, .5]])
            new = dict(tool='pen', color='blue', size=8, points=[[200, 200, .5], [250, 220, .5]])
            study = dict(writing_leaves=[dict(id='leaf', resource='NASB95', book='Example', chapter=1, after_verse=2, note_id='note')],
                         notes=[dict(id='note', revision='drop')],
                         revisions=[dict(id='first', note_id='note', body=f'![Handwritten note](drawing:{root})', created_at='9'),
                                    dict(id='wide', note_id='note', parent='first', body=f'![Handwritten note](drawing:{wide})', created_at='1'),
                                    dict(id='drop', note_id='note', parent='wide', body='Words', created_at='2')],
                         drawings=[dict(id=root, data=dict(v=1, width=1000, height=500, paper='plain', strokes=[old])),
                                   dict(id=wide, data=dict(v=1, width=1300, height=700, paper='grid', strokes=[old]))],
                         writing_pieces=[dict(id='legacy', place_id='leaf', place_kind='leaf', space='drawing-1000', page_id=root,
                                              note_id='note', source_record_id='leaf-revision/first', elements=[dict(id='a', kind='stroke', body=old)]),
                                         dict(id='new', place_id='leaf', place_kind='leaf', space='drawing-1000', page_id=root,
                                              note_id='note', elements=[dict(id='b', kind='stroke', body=new)])],
                         writing_changes=[dict(id='drop-old', action='remove', element_ids=['a'], source_record_id='leaf-revision/drop')])
            for rows in (study['revisions'][:], list(reversed(study['revisions']))):
                study['revisions'] = rows
                native.write_book_study(home, study)
                row = leaves.read(home)[0]
                self.assertFalse(row['held'])
                page = row['pages'][0]
                self.assertEqual((page['width'], page['height']), (1300, 700))
                self.assertEqual(page['bounds'], [196, 196, 254, 224])
                self.assertEqual(page['elements'][0]['body'], new)
                self.assertEqual(page['elements'][0]['body']['size'] * 650 / page['width'], 4)

    def test_legacy_page_delete_keeps_new_leaf_ink_and_original_width(self):
        from server import leaves
        with tempfile.TemporaryDirectory() as folder:
            home = Path(folder)
            root = '00000000-0000-0000-0000-000000000001'
            old = dict(tool='pen', color='red', size=4, points=[[10, 20, .5], [60, 30, .5]])
            new = dict(tool='pen', color='blue', size=8, points=[[1200, 200, .5], [1250, 220, .5]])
            def piece(uid, element, source=None):
                return dict(id=uid, place_id='leaf', place_kind='leaf', space='drawing-1000', page_id=root,
                            note_id='note', source_record_id=source, elements=[element])
            study = dict(writing_leaves=[dict(id='leaf', resource='NASB95', book='Example', chapter=1, after_verse=2, note_id='note')],
                         notes=[dict(id='note', revision='drop')],
                         revisions=[dict(id='first', note_id='note', body=f'![Handwritten note](drawing:{root})'),
                                    dict(id='drop', note_id='note', parent='first', body='Typed words stay')],
                         drawings=[dict(id=root, data=dict(v=1, width=1300, height=500, paper='grid', strokes=[old]))],
                         writing_pieces=[piece('legacy', dict(id='a', kind='stroke', body=old), 'leaf-revision/first'),
                                         piece('new', dict(id='b', kind='stroke', body=new))],
                         writing_changes=[dict(id='drop-old', action='remove', element_ids=['a'], source_record_id='leaf-revision/drop')])
            native.write_book_study(home, study)
            row = leaves.read(home)[0]
            self.assertFalse(row['held'])
            self.assertEqual([p['id'] for p in row['pages']], [root])
            page = row['pages'][0]
            self.assertEqual(page['width'], 1300)
            self.assertEqual(page['bounds'], [1196, 196, 1254, 224])
            self.assertEqual(page['elements'][0]['body'], new)
            self.assertEqual(page['elements'][0]['body']['size'], 8)
            study['writing_changes'].append(dict(id='erase-new', action='remove', element_ids=['b']))
            native.write_book_study(home, study)
            self.assertEqual(leaves.read(home)[0]['pages'], [], 'a deleted page without surviving ink stays absent')

    def test_native_cache_keeps_leaves_pieces_changes_and_legacy_history(self):
        with tempfile.TemporaryDirectory() as folder:
            home = Path(folder)
            study = {'writing_leaves': [{'id': 'leaf'}], 'writing_pieces': [{'id': 'piece'}],
                     'writing_changes': [{'id': 'erase'}], 'notes': [{'id': 'note'}],
                     'revisions': [{'id': 'revision'}], 'drawings': [{'id': 'drawing'}]}
            native.write_book_study(home, study)
            kept = json.loads((home / 'writing_leaves.json').read_text())
            for key, rows in study.items():
                self.assertEqual(kept[key], rows)

    def test_read_resolves_replacements_erases_and_resource_filter(self):
        from server import leaves
        with tempfile.TemporaryDirectory() as folder:
            home = Path(folder)
            leaf = dict(id='leaf', resource='NASB95', book='Example', chapter=1, after_verse=2, title='Thoughts')
            def piece(uid, elements, replaces=None):
                return dict(id=uid, place_id='leaf', place_kind='leaf', space='drawing-1000', page_id='page',
                            elements=elements, replaces=replaces or {}, created_at='2026-01-01', note_id=None)
            def element(uid, x):
                return dict(id=uid, kind='stroke', body=dict(tool='pen', color='red', size=4, points=[[x, 10], [x+10, 20]]))
            study = dict(writing_leaves=[leaf, dict(leaf, id='book-leaf', resource='book:invented')],
                         writing_pieces=[piece('a', [element('a', 10)]), piece('b', [element('b', 1240)], {'b': ['a']})],
                         writing_changes=[dict(id='moved', action='remove', element_ids=['a'], by_piece='b')])
            native.write_book_study(home, study)
            rows = leaves.read(home)
            self.assertEqual([x['id'] for x in rows], ['leaf'])
            self.assertEqual(rows[0]['pages'][0]['width'], 1252)
            self.assertEqual([x['id'] for x in rows[0]['pages'][0]['elements']], ['b'])
            study['writing_changes'].append(dict(id='erased', action='remove', element_ids=['a']))
            native.write_book_study(home, study)
            self.assertEqual(leaves.read(home)[0]['pages'][0]['elements'], [])

    def test_trash_and_removed_leaf_are_separate_filters(self):
        from server import leaves
        with tempfile.TemporaryDirectory() as folder:
            home = Path(folder)
            study = dict(writing_leaves=[dict(id='removed', resource='NASB95', book='Example', chapter=1, after_verse=2, removed_at='today'),
                                         dict(id='trashed', resource='NASB95', book='Example', chapter=1, after_verse=2, note_id='note')],
                         notes=[dict(id='note', deleted_at='today')])
            native.write_book_study(home, study)
            self.assertEqual(leaves.read(home), [])
            self.assertEqual([x['id'] for x in leaves.read(home, removed=True)], ['removed'])

    def test_cli_and_mcp_expose_the_same_read(self):
        from server import cli, mcp
        args = cli.parser().parse_args(['leaves', '--removed'])
        self.assertTrue(args.removed)
        self.assertIn('leaves', mcp.TOOLS)

    def test_last_content_follows_ancestry_with_clock_skew_and_holds_divergent_branches(self):
        from server import leaves
        a, b, c, d = [f'00000000-0000-0000-0000-{i:012d}' for i in range(1, 5)]
        def link(uid):
            return f'![Handwritten note](drawing:{uid})'
        def revision(uid, parents, body, date):
            return dict(id=uid, note_id='note', parent=parents[0] if parents else None, merges=parents[1:], body=body, created_at=date)
        def page(xs):
            return dict(v=1, width=1000, height=500, paper='plain', strokes=[dict(tool='pen', color='red', size=4, points=[[x, 10, .5], [x+20, 20, .5]]) for x in xs])
        rows = [revision('r1', [], link(a), '9'), revision('r2', ['r1'], link(b), '1'),
                revision('r3', ['r2'], '', '2'), revision('r4', ['r3'], link(c), '3')]
        history = leaves._history(dict(id='note', revision='r4'), rows, {a: page([10]), b: page([200]), c: page([200])})
        self.assertEqual(history[0], [(a, c)], 'a descendant is the last content even when its clock is behind')
        rows = [revision('r1', [], link(a), '1'), revision('left', ['r1'], link(b), '2'),
                revision('right', ['r1'], link(c), '3'), revision('drop', ['left', 'right'], '', '4'),
                revision('append', ['drop'], link(d), '5')]
        self.assertIsNone(leaves._history(dict(id='note', revision='append'), rows,
                                         {a: page([10]), b: page([10, 100]), c: page([10, 200]), d: page([100])}))

    def test_read_holds_until_legacy_elements_have_arrived(self):
        from server import leaves
        with tempfile.TemporaryDirectory() as folder:
            home = Path(folder)
            uid = '00000000-0000-0000-0000-000000000001'
            body = dict(tool='pen', color='red', size=4, points=[[10, 20, .5], [60, 30, .5]])
            study = dict(writing_leaves=[dict(id='leaf', resource='NASB95', book='Example', chapter=1, after_verse=2, note_id='note')],
                         notes=[dict(id='note', revision='revision')], revisions=[dict(id='revision', note_id='note', body=f'![Handwritten note](drawing:{uid})')],
                         drawings=[dict(id=uid, data=dict(v=1, width=1300, height=500, paper='plain', strokes=[body]))])
            native.write_book_study(home, study)
            self.assertTrue(leaves.read(home)[0]['held'])
            study['writing_pieces'] = [dict(id='piece', place_id='leaf', place_kind='leaf', space='drawing-1000', page_id=uid,
                                           note_id='note', source_record_id='leaf-revision/revision', elements=[dict(id='element', kind='stroke', body=body)])]
            native.write_book_study(home, study)
            row = leaves.read(home)[0]
            self.assertFalse(row['held']); self.assertEqual(row['pages'][0]['width'], 1300)
            self.assertEqual(row['pages'][0]['bounds'], [8, 18, 62, 32])

    def test_read_bounds_include_text_padding_rotation_and_shape_outlines(self):
        from server import leaves
        text = dict(id='text', kind='text', body=dict(x=100, y=100, width=100, size=20, color='red', text='Example', height=30, angle=90))
        for got, expected in zip(leaves._bounds([text]), [119, 49, 181, 181]):
            self.assertAlmostEqual(got, expected)
        shape = dict(id='shape', kind='shape', body=dict(kind='rect', size=0, color='red', fill='red', points=[[1250, 10], [1260, 10], [1260, 30], [1250, 30]]))
        self.assertEqual(leaves._bounds([shape]), [1249.5, 9.5, 1260.5, 30.5])


class BoardZoneLeafTests(unittest.TestCase):
    def test_a_zone_reads_from_board_writing_in_its_own_size(self):
        # Lane study-board-zones: a zone's leaf and page come from the archive's board_writing, read by its
        # board, never with the Bible's leaves; its page keeps the zone's size with the ink past its edge.
        from server import leaves as zone_leaves
        stroke = {'tool': 'pen', 'color': 'ink', 'size': 4, 'points': [[-120, 50, 0.5], [455, 320.5, 0.5]]}
        study = {'board_writing': {
            'leaves': [{'id': 'z1', 'resource': 'board:b1', 'book': 'Matthew', 'chapter': 5, 'after_verse': 0, 'order': 0, 'kind': 'zone',
                        'title': 'Mount', 'board_id': 'b1', 'chapters': [5, 6, 7], 'note_id': None, 'session_id': None, 'removed_at': None,
                        'updated_at': '2026-11-30T00:00:00Z', 'created_at': '2026-11-30T00:00:00Z'}],
            'pieces': [{'id': 'p1', 'place_kind': 'leaf', 'place_id': 'z1', 'resource': 'board:b1', 'space': 'drawing-1000', 'page_id': 'pg1',
                        'created_at': '2026-11-30T00:00:00Z', 'elements': [{'id': 's1', 'kind': 'stroke', 'body': stroke}],
                        'page_geometry': {'width': 400, 'height': 300, 'paper': 'zone'}, 'note_id': None, 'session_id': None}],
            'piece_changes': []}}
        found = zone_leaves.project(study, book='board:b1')
        self.assertEqual([(r['id'], r['chapters']) for r in found], [('z1', [5, 6, 7])])
        page = found[0]['pages'][0]
        self.assertEqual((page['width'], page['height'], page['paper']), (400, 300, 'zone'))
        self.assertEqual(page['elements'][0]['body']['points'][0], [-120, 50, 0.5])
        self.assertEqual(zone_leaves.project(study), [], 'never among the Bible\'s leaves')
