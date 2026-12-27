// Unit tests for apex_retarget.js on a small synthetic native component export.
// node tools/apex-retarget/test_apex_retarget.js   (no database, no network)
'use strict';
const assert = require('assert');
const R = require('./apex_retarget.js');

const EXPORT = `prompt --application/set_environment
set define off verify off feedback off
begin
wwv_flow_imp.import_begin (
 p_version_yyyy_mm_dd=>'2026.04.07'
,p_release=>'26.2.0'
,p_default_workspace_id=>1000
,p_default_application_id=>165858
,p_default_id_offset=>0
,p_default_owner=>'WKSP_REF'
);
end;
/
prompt APPLICATION 165858 - Test
--   Application:     165858
--   Export Type:     Component Export
--   Manifest
--     PAGE: 2
--     PAGE: 30000
--     LIST: 500
--   Manifest End
begin
  wwv_flow_imp.g_mode := 'REPLACE';
end;
/
prompt --application/shared_components/navigation/lists/navigation_menu
begin
wwv_flow_imp_shared.create_list(
 p_id=>wwv_flow_imp.id(500)
,p_name=>'Navigation Menu'
,p_static_id=>'navigation-menu'
);
wwv_flow_imp_shared.create_list_item(
 p_id=>wwv_flow_imp.id(501)
,p_list_item_display_sequence=>10
,p_list_item_link_text=>'Home'
,p_static_id=>'home'
,p_list_item_link_target=>'f?p=&APP_ID.:1:&SESSION.::&DEBUG.'
);
wwv_flow_imp_shared.create_list_item(
 p_id=>wwv_flow_imp.id(502)
,p_list_item_display_sequence=>20
,p_list_item_link_text=>'Purchase'
,p_static_id=>'purchase'
,p_list_item_link_target=>'f?p=&APP_ID.:30000:&SESSION.::&DEBUG.'
,p_parent_list_item_id=>wwv_flow_imp.id(501)
);
end;
/
prompt --application/pages/page_00002
begin
wwv_flow_imp_page.create_page(
 p_id=>2
,p_name=>'Modules'
,p_step_template=>4075783602716660119
,p_group_id=>wwv_flow_imp.id(600)
);
wwv_flow_imp_page.create_page_plug(
 p_id=>wwv_flow_imp.id(701)
,p_plug_name=>'Header'
,p_plug_template=>4075786578761660127
);
end;
/
prompt --application/pages/page_30000
begin
wwv_flow_imp_page.create_page(
 p_id=>30000
,p_name=>'Purchase'
,p_step_template=>4075783602716660119
,p_group_id=>wwv_flow_imp.id(600)
);
wwv_flow_imp_page.create_page_plug(
 p_id=>wwv_flow_imp.id(702)
,p_plug_name=>'Orders'
,p_plug_template=>4075786578761660127
,p_download_auth_scheme=>wwv_flow_imp.id(800)
);
end;
/
prompt --application/end_environment
begin
wwv_flow_imp.import_end(p_auto_install_sup_obj => nvl(wwv_flow_application_install.get_auto_install_sup_obj, false));
commit;
end;
/
`;

function a07(o) {
  const l = ['AFTARGET|1', `APP|WORKSPACE_ID|${o.ws}`, `APP|WORKSPACE|${o.wsName}`, `APP|APPLICATION_ID|${o.app}`,
    `APP|OWNER|${o.owner}`, `APP|APEX_VERSION|${o.ver || '26.2.2'}`,
    `LIST|${o.list}|navigation-menu|Navigation Menu`, `PAGEGROUP|${o.group}|workspace|Workspace`,
    `AUTHZ|${o.auth}|page-export|page-export`,
    `TEMPLATE|${o.tplPage || '4075783602716660119'}|standard|Page`, `TEMPLATE|${o.tplRegion || '4075786578761660127'}|standard|Region`,
    ...(o.entries || []), ...(o.pages || []), ...(o.detail || []), 'DETAIL|:2:'];
  return 'some tool output\n' + l.join('\n') + `\nEND|${l.length + 1}\nmore tool output`;
}
const SRC = a07({ ws: 1000, wsName: 'REF', app: 165858, owner: 'WKSP_REF', ver: '26.2.0', list: 500, group: 600, auth: 800, pages: ['PAGE|2|Modules', 'PAGE|30000|Purchase'] });
const tgtBase = { ws: '77777777777777777', wsName: 'LABAIK', app: 165858, owner: 'WKSP_LABAIK', list: '15000000000000001', group: '15000000000000002', auth: '15000000000000003',
  entries: ['LISTENTRY|15000000000000001|15000000000000010||10|home|f?p=&APP_ID.:1:&SESSION.::&DEBUG.|Home'],
  pages: ['PAGE|1|Home', 'PAGE|2|Modules'], detail: ['REGION|2|Header'] };
const OPTS = { owned: [30000, 30999], idOffset: '100000000000' };
let n = 0;
function test(name, fn) { fn(); n++; console.log('PASS ' + name); }

test('template export is recognised', () => {
  const t = R.parseTemplate(EXPORT);
  assert.deepStrictEqual(t.errors, []);
  assert.strictEqual(t.ws, '1000'); assert.strictEqual(t.app, '165858');
  assert.deepStrictEqual(Object.keys(t.pages).sort(), ['2', '30000']);
});

test('header, references and created ids are rewritten', () => {
  const r = R.retarget(EXPORT, SRC, a07(tgtBase), OPTS);
  assert.ok(r.ok, r.errors.join('; '));
  assert.match(r.sql, /p_default_workspace_id=>77777777777777777\n/);
  assert.match(r.sql, /p_default_owner=>'WKSP_LABAIK'/);
  assert.match(r.sql, /create_list\(\n p_id=>wwv_flow_imp\.id\(15000000000000001\)/);
  assert.match(r.sql, /--     LIST: 15000000000000001/);
  assert.strictEqual((r.sql.match(/p_group_id=>wwv_flow_imp\.id\(15000000000000002\)/g) || []).length, 2);
  assert.match(r.sql, /p_download_auth_scheme=>wwv_flow_imp\.id\(15000000000000003\)/);
  assert.match(r.sql, /p_id=>wwv_flow_imp\.id\(100000000501\)/);              // created ids moved by the offset
  assert.match(r.sql, /p_parent_list_item_id=>wwv_flow_imp\.id\(100000000501\)/);
  assert.match(r.sql, /p_step_template=>4075783602716660119/);                // theme template constant kept
  assert.doesNotMatch(r.sql, /wwv_flow_imp\.id\((500|600|800)\)/);
  assert.strictEqual(R.parseTemplate(r.sql).errors.length, 0);
});

test('random offset is in [10^11, 10^12)', () => {
  const r = R.retarget(EXPORT, SRC, a07(tgtBase), { owned: OPTS.owned });
  const id = BigInt(/create_list_item\(\n p_id=>wwv_flow_imp\.id\((\d+)\)/.exec(r.sql)[1]) - 501n;
  assert.ok(id >= 100000000000n && id < 1000000000000n);
});

test('APEXlang-generated file is refused', () => {
  const bad = EXPORT.replace("p_default_workspace_id=>1000", 'p_default_workspace_id=>wwv_flow_application_install.get_workspace_id').replace('begin\n  wwv', 'begin\n  wwv_imp_util.x;\n  wwv');
  const r = R.retarget(bad, SRC, a07(tgtBase), OPTS);
  assert.ok(!r.ok); assert.ok(r.errors.some(e => /literal p_default_workspace_id/.test(e)));
});

test('missing shared component in the target is refused', () => {
  const t = a07(tgtBase).replace(/AUTHZ\|[^\n]*\n/, '').replace(/END\|(\d+)/, (_, x) => 'END|' + (x - 1));
  const r = R.retarget(EXPORT, SRC, t, OPTS);
  assert.ok(!r.ok); assert.ok(r.errors.some(e => /page-export/.test(e)));
});

test('navigation entry that would be lost is refused', () => {
  const t = a07({ ...tgtBase, entries: [...tgtBase.entries, 'LISTENTRY|15000000000000001|15000000000000011||90|my-report|f?p=&APP_ID.:5000:&SESSION.|My report'] });
  const r = R.retarget(EXPORT, SRC, t, OPTS);
  assert.ok(!r.ok); assert.ok(r.errors.some(e => /My report/.test(e)));
});

test('page 2 region added in the target is refused', () => {
  const r = R.retarget(EXPORT, SRC, a07({ ...tgtBase, detail: ['REGION|2|Header', 'REGION|2|My notes'] }), OPTS);
  assert.ok(!r.ok); assert.ok(r.errors.some(e => /My notes/.test(e)));
});

test('existing page outside the module range without detail is refused', () => {
  const r = R.retarget(EXPORT, SRC, a07(tgtBase).replace('DETAIL|:2:', 'DETAIL|::'), OPTS);
  assert.ok(!r.ok); assert.ok(r.errors.some(e => /page 2 .* outside the module range/.test(e)));
});

test('detail page list printed over several DETAIL lines is joined', () => {
  const t = a07(tgtBase).replace('DETAIL|:2:', 'DETAIL|:1:\nDETAIL|:2:');
  const o = R.parseA07(t.replace(/END\|(\d+)/, (_, k) => 'END|' + (Number(k) + 1)), 'target');
  assert.deepStrictEqual(o.detailPages, ['1', '2']);
  assert.ok(R.retarget(EXPORT, SRC, t.replace(/END\|(\d+)/, (_, k) => 'END|' + (Number(k) + 1)), OPTS).ok);
});

test('theme template with another id is matched by name; unknown one is refused', () => {
  const src = SRC.replace('TEMPLATE|4075786578761660127|standard|Region', 'TEMPLATE|4075786578761660127|standard|Region');
  const r = R.retarget(EXPORT, src, a07({ ...tgtBase, tplRegion: '999' }), OPTS);
  assert.ok(r.ok, r.errors.join('; ')); assert.match(r.sql, /p_plug_template=>999\n/);
  const r2 = R.retarget(EXPORT, src.replace(/TEMPLATE\|4075786578761660127[^\n]*\n/, 'TEMPLATE|1|other|Region\n'), a07({ ...tgtBase, tplRegion: '999' }), OPTS);
  assert.ok(!r2.ok); assert.ok(r2.errors.some(e => /theme template 4075786578761660127/.test(e)));
});

test('truncated A07 paste is refused', () => {
  const r = R.retarget(EXPORT, SRC, a07(tgtBase).replace(/\nREGION[^\n]*/, ''), OPTS);
  assert.ok(!r.ok); assert.ok(r.errors.some(e => /incomplete/.test(e)));
});

test('older target APEX release is refused', () => {
  const r = R.retarget(EXPORT, SRC, a07({ ...tgtBase, ver: '24.2.0' }), OPTS);
  assert.ok(!r.ok); assert.ok(r.errors.some(e => /needs APEX 26.2/.test(e)));
});

console.log(`SUMMARY: ${n} passed, 0 failed`);
